#!/usr/bin/env bash
# MARS Command: review (MARS-Scoped PR & Local Diff Fetcher for /review Skill)
# Pure Bash 3.2 compatible; uses optional `gh` CLI with automatic fallback to `git diff`.

run_review_help() {
    echo -e "${BLUE}Usage: mars review [post] [pr-ref | pr-url | <service> <pr-ref>] [options]${NC}"
    echo ""
    echo "Fetch PR metadata, changed files, valid diff line ranges, and filtered unified diff"
    echo "for a service registered in the active MARS project (gh CLI -> local git diff fallback),"
    echo "or post an atomic inline PR review (event: COMMENT / REQUEST_CHANGES; never APPROVE)."
    echo ""
    echo "Examples:"
    echo "  mars review                                              Review active branch PR / local diff"
    echo "  mars review 42 --json                                    Fetch PR #42 metadata, diff & line ranges"
    echo "  mars review payment-service#42                           Review PR #42 in sibling service"
    echo "  mars review https://github.com/org/payment-service/pull/42"
    echo "  mars review post 42 --payload review.json [--dry-run]    Post inline + summary PR review via gh api"
    echo ""
    echo "Options:"
    echo "  -i, --project <project>     Target MARS project (default: auto-detect from CWD)"
    echo "  -r, --repo <service>        Target service repo inside the active MARS project"
    echo "  --base <branch>             Override base branch for local git diff fallback"
    echo "  --local, --working-tree     Diff uncommitted working-tree changes against HEAD directly"
    echo "  -f, --format <text|json>    Output format (default: text; --json is an alias)"
    echo "  --max-diff-lines <N>        Truncate unified diff after N lines (default: 1500, 0=unlimited)"
    echo "  --payload <json-file>       (post) JSON file with {body, event?, comments:[{path,line,side?,body}]}"
    echo "  --dry-run                   (post) Validate diff line mapping & print final payload without posting"
}

# Normalize git remote URL into lowercase "owner/repo" slug
_review_remote_to_slug() {
    local url="$1"
    local slug
    slug=$(printf '%s' "$url" | sed -E '
        s#^git@[^:]+:##;
        s#^ssh://git@[^/]+/##;
        s#^https?://[^/]+/##;
        s#\.git$##;
        s#/+$##
    ')
    to_lower "$slug"
}

# Check whether $1 is registered in ACTIVE_REPOS (including repos that also serve as convention_dir)
_review_is_registered_service() {
    local candidate="$1"
    local r
    for r in "${ACTIVE_REPOS[@]}"; do
        if [ "$r" = "$candidate" ]; then
            return 0
        fi
    done
    return 1
}

# Match a GitHub owner/repo against ACTIVE_REPOS (origin remote URL first, then folder name)
_review_match_github_repo() {
    local gh_owner="$1"
    local gh_repo="$2"
    local target_slug
    target_slug=$(to_lower "${gh_owner}/${gh_repo}")
    local target_repo_low
    target_repo_low=$(to_lower "$gh_repo")

    local r repo_dir remote_url remote_slug
    for r in "${ACTIVE_REPOS[@]}"; do
        repo_dir="$ACTIVE_ROOT_DIR/$r"
        [ -d "$repo_dir" ] || continue
        remote_url=$(git -C "$repo_dir" remote get-url origin 2>/dev/null || true)
        if [ -n "$remote_url" ]; then
            remote_slug=$(_review_remote_to_slug "$remote_url")
            if [ "$remote_slug" = "$target_slug" ]; then
                printf '%s\n' "$r"
                return 0
            fi
        fi
    done

    for r in "${ACTIVE_REPOS[@]}"; do
        if [ "$(to_lower "$r")" = "$target_repo_low" ]; then
            printf '%s\n' "$r"
            return 0
        fi
    done

    return 1
}

# Strip noisy lockfile/minified hunks from a unified diff (Bash 3.2 awk)
_review_filter_diff_file() {
    local in_file="$1"
    local out_file="$2"
    awk '
        /^diff --git / {
            skip = 0
            if ($0 ~ /(package-lock\.json|yarn\.lock|pnpm-lock\.yaml|go\.sum|composer\.lock|Cargo\.lock|poetry\.lock|Gemfile\.lock|\.min\.js|\.min\.css)([[:space:]]|$)/) {
                skip = 1
            }
        }
        !skip { print }
    ' "$in_file" > "$out_file"
}

# Extract RIGHT-side (new file) commentable line ranges per file from a unified diff -> JSON object
# Example output: {"lib/foo.sh":[[10,24],[40,45]]}
_review_extract_diff_ranges_json() {
    local diff_file="$1"
    if [ ! -s "$diff_file" ]; then
        echo "{}"
        return 0
    fi
    awk '
        /^\+\+\+ b\// {
            cur = $0
            sub(/^\+\+\+ b\//, "", cur)
            next
        }
        /^\+\+\+ \/dev\/null/ {
            cur = ""
            next
        }
        /^@@ / && cur != "" {
            if (match($0, /\+[0-9]+(,[0-9]+)?/)) {
                spec = substr($0, RSTART + 1, RLENGTH - 1)
                n = split(spec, parts, ",")
                start = parts[1] + 0
                len = (n >= 2 ? parts[2] + 0 : 1)
                if (len > 0) {
                    printf "%s\t%d\t%d\n", cur, start, start + len - 1
                }
            }
        }
    ' "$diff_file" | jq -R -s '
        split("\n")
        | map(select(length > 0) | split("\t") | {file: .[0], range: [(.[1] | tonumber), (.[2] | tonumber)]})
        | reduce .[] as $item ({}; .[$item.file] = ((.[$item.file] // []) + [$item.range]))
    '
}

# Post an atomic GitHub PR review with inline line comments validated against diff hunks
_review_post_pr_review() {
    local payload_file=""
    local dry_run=0
    local forward_args=()

    while [ $# -gt 0 ]; do
        case "$1" in
            -h|--help|help)
                run_review_help
                return 0
                ;;
            --payload)
                if [ $# -lt 2 ]; then
                    log_err "Option '$1' requires a value."
                    exit 1
                fi
                payload_file="$2"
                shift 2
                ;;
            --dry-run)
                dry_run=1
                shift
                ;;
            *)
                forward_args+=("$1")
                shift
                ;;
        esac
    done

    if [ -z "$payload_file" ] || [ ! -f "$payload_file" ]; then
        log_err "Specify a valid JSON payload file: mars review post [target] --payload <file.json> [--dry-run]"
        exit 1
    fi

    if ! jq -e 'type == "object"' "$payload_file" >/dev/null 2>&1; then
        log_err "Payload file is not valid JSON object: $payload_file"
        exit 1
    fi

    local req_event
    req_event=$(jq -r '.event // "COMMENT"' "$payload_file")
    case "$req_event" in
        COMMENT|REQUEST_CHANGES) ;;
        *)
            log_err "Invalid review event '${req_event}'. MARS never auto-approves PRs; allowed events: COMMENT (default) or REQUEST_CHANGES."
            exit 1
            ;;
    esac

    # Fetch full PR metadata + diff line ranges using existing MARS-scoped review resolver
    local bundle_json=""
    if [ "${#forward_args[@]}" -gt 0 ]; then
        bundle_json=$(run_review_cmd "${forward_args[@]}" --format json --max-diff-lines 0) || exit 1
    else
        bundle_json=$(run_review_cmd --format json --max-diff-lines 0) || exit 1
    fi

    local src_mode repo_slug pr_num head_sha ranges_json
    src_mode=$(printf '%s' "$bundle_json" | jq -r '.source // ""')
    repo_slug=$(printf '%s' "$bundle_json" | jq -r '.pr.repo_slug // ""')
    pr_num=$(printf '%s' "$bundle_json" | jq -r '.pr.number // ""')
    head_sha=$(printf '%s' "$bundle_json" | jq -r '.pr.head_sha // ""')
    ranges_json=$(printf '%s' "$bundle_json" | jq -c '.diff_line_ranges // {}')

    if [ "$src_mode" != "gh" ] || [ -z "$pr_num" ] || [ -z "$repo_slug" ]; then
        log_err "Cannot post PR review: target did not resolve to a GitHub PR via gh CLI (source='${src_mode}')."
        exit 1
    fi

    # Validate each inline comment against diff hunks; move out-of-diff comments into summary body
    local api_payload_file
    api_payload_file=$(mktemp)
    trap 'rm -f "$api_payload_file"' INT TERM

    jq -n \
        --slurpfile raw "$payload_file" \
        --arg event "$req_event" \
        --arg commit_id "$head_sha" \
        --argjson ranges "$ranges_json" '
        ($raw[0]) as $in
        | ($in.comments // []) as $all
        | def in_diff($p; $l):
            (($ranges[$p] // []) | any(.[0] <= $l and $l <= .[1]));
        ($all | map(
            (.line | tonumber? // null) as $ln
            | select(.path != null and $ln != null and in_diff(.path; $ln))
            | {path: .path, line: $ln, side: (.side // "RIGHT"), body: (.body // "")}
        )) as $valid
        | ($all | map(
            (.line | tonumber? // null) as $ln
            | select(.path == null or $ln == null or (in_diff(.path; $ln) | not))
        )) as $oob
        | ($in.body // "") as $base_body
        | (if ($oob | length) > 0 then
            ($base_body
             + (if ($base_body | length) > 0 then "\n\n" else "" end)
             + "### Additional Notes (Lines Outside Diff)\n"
             + ($oob | map("- **`\(.path // "general"):\(.line // "-")`**: \(.body // "")") | join("\n")))
           else $base_body end) as $final_body
        | {event: $event, body: $final_body}
        | (if ($commit_id | length) > 0 then . + {commit_id: $commit_id} else . end)
        | (if ($valid | length) > 0 then . + {comments: $valid} else . end)
    ' > "$api_payload_file"

    if [ "$dry_run" -eq 1 ]; then
        cat "$api_payload_file"
        rm -f "$api_payload_file"
        trap - INT TERM
        return 0
    fi

    require_cmd "gh" "Install gh CLI to post PR reviews." || { rm -f "$api_payload_file"; trap - INT TERM; exit 1; }
    local review_url=""
    if review_url=$(gh api -X POST "repos/${repo_slug}/pulls/${pr_num}/reviews" --input "$api_payload_file" --jq '.html_url' 2>&1); then
        rm -f "$api_payload_file"
        trap - INT TERM
        printf '%s\n' "$review_url"
        return 0
    else
        rm -f "$api_payload_file"
        trap - INT TERM
        log_err "Failed to post PR review to ${repo_slug}#${pr_num}: ${review_url}"
        exit 1
    fi
}

run_review_cmd() {
    require_cmd "git" "Install git to use mars review." || exit 1

    if [ "${1:-}" = "post" ]; then
        shift
        _review_post_pr_review "$@"
        return $?
    fi

    local target_project=""
    local filter_repo=""
    local base_override=""
    local local_only=0
    local fmt="text"
    local max_diff_lines=1500
    local positional=()

    while [ $# -gt 0 ]; do
        case "$1" in
            -h|--help|help)
                run_review_help
                return 0
                ;;
            -i|-I|-inventory|--project) [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; exit 1; }; target_project="$2"; shift 2 ;;
            -r|-repo|--repo)            [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; exit 1; }; filter_repo="$2"; shift 2 ;;
            --base)                     [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; exit 1; }; base_override="$2"; shift 2 ;;
            --local|--working-tree)     local_only=1; shift ;;
            -f|--format)                [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; exit 1; }; fmt="$2"; shift 2 ;;
            --json)                     fmt="json"; shift ;;
            --max-diff-lines)           [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; exit 1; }; max_diff_lines="$2"; shift 2 ;;
            *)                          positional+=("$1"); shift ;;
        esac
    done

    if [ "$fmt" != "text" ] && [ "$fmt" != "json" ]; then
        log_err "Unsupported format '$fmt'. Use 'text' or 'json'."
        exit 1
    fi

    resolve_project_or_context "$target_project" || exit 1

    local pr_ref=""
    local gh_url_owner=""
    local gh_url_repo=""
    local arg1="${positional[0]:-}"
    local arg2="${positional[1]:-}"

    if [ -n "$arg1" ]; then
        case "$arg1" in
            https://github.com/*/pull/*|http://github.com/*/pull/*)
                # Parse https://github.com/<owner>/<repo>/pull/<num>[/...]
                local stripped
                stripped=$(printf '%s' "$arg1" | sed -E 's#^https?://github\.com/##')
                gh_url_owner=$(printf '%s' "$stripped" | awk -F'/' '{print $1}')
                gh_url_repo=$(printf '%s' "$stripped" | awk -F'/' '{print $2}')
                pr_ref=$(printf '%s' "$stripped" | awk -F'/' '{print $4}' | sed -E 's/[^0-9].*$//')
                if [ -z "$gh_url_owner" ] || [ -z "$gh_url_repo" ] || [ -z "$pr_ref" ]; then
                    log_err "Invalid GitHub PR URL: $arg1"
                    exit 1
                fi
                if [ -z "$filter_repo" ]; then
                    filter_repo=$(_review_match_github_repo "$gh_url_owner" "$gh_url_repo" || true)
                    if [ -z "$filter_repo" ]; then
                        log_err "Repository '${gh_url_owner}/${gh_url_repo}' is not registered in active MARS project '${ACTIVE_PROJECT_NAME}'."
                        exit 1
                    fi
                fi
                ;;
            *#*)
                # Format: <service>#<num> or #<num>
                local left_part right_part
                left_part="${arg1%%#*}"
                right_part="${arg1#*#}"
                if [ -n "$left_part" ] && [ -z "$filter_repo" ]; then
                    filter_repo="$left_part"
                fi
                pr_ref="$right_part"
                ;;
            *)
                if printf '%s' "$arg1" | grep -Eq '^[0-9]+$'; then
                    pr_ref="$arg1"
                elif _review_is_registered_service "$arg1"; then
                    [ -z "$filter_repo" ] && filter_repo="$arg1"
                    if [ -n "$arg2" ]; then
                        pr_ref="${arg2#\#}"
                    fi
                else
                    # If not a PR number and not a registered service, reject clearly
                    if [ -n "$arg2" ]; then
                        log_err "Service '${arg1}' is not registered in active MARS project '${ACTIVE_PROJECT_NAME}'."
                        exit 1
                    fi
                    pr_ref="${arg1#\#}"
                fi
                ;;
        esac
    fi

    local target_repo="${filter_repo:-$ACTIVE_CURRENT_REPO}"
    if [ -z "$target_repo" ]; then
        log_err "Specify a service repo (e.g. 'mars review -r <service> [pr]') or run inside a registered service directory."
        exit 1
    fi

    if ! _review_is_registered_service "$target_repo"; then
        log_err "Service '${target_repo}' is not registered in active MARS project '${ACTIVE_PROJECT_NAME}'."
        exit 1
    fi

    local repo_path="$ACTIVE_ROOT_DIR/$target_repo"
    if [ ! -d "$repo_path" ]; then
        log_err "Service directory not found: $repo_path"
        exit 1
    fi

    local repo_lang="unknown"
    if type detect_service_language >/dev/null 2>&1; then
        repo_lang=$(detect_service_language "$repo_path")
    fi

    local resolved_base
    if [ -n "$base_override" ]; then
        resolved_base="$base_override"
    else
        resolved_base=$(resolve_target_branch "$ACTIVE_PROJECT_NAME" "$target_repo")
    fi

    local raw_diff_file filtered_diff_file final_diff_file
    raw_diff_file=$(mktemp)
    filtered_diff_file=$(mktemp)
    final_diff_file=$(mktemp)
    trap 'rm -f "$raw_diff_file" "$filtered_diff_file" "$final_diff_file"' INT TERM

    local source_mode=""
    local pr_number="" pr_title="" pr_author="" pr_state="" pr_url="" pr_base="$resolved_base" pr_head="" pr_head_sha="" pr_repo_slug=""
    local changed_files_json="[]"

    # 1. Try gh CLI if installed (skipped when --local/--working-tree is requested)
    if [ "$local_only" -eq 0 ] && has_cmd "gh"; then
        local gh_view_json=""
        local gh_repo_slug=""
        if [ -n "$gh_url_owner" ] && [ -n "$gh_url_repo" ]; then
            gh_repo_slug="${gh_url_owner}/${gh_url_repo}"
        fi

        if [ -n "$pr_ref" ] && [ -n "$gh_repo_slug" ]; then
            gh_view_json=$(cd "$repo_path" && gh pr view "$pr_ref" -R "$gh_repo_slug" --json number,title,author,state,url,baseRefName,headRefName,headRefOid,files 2>/dev/null || true)
        elif [ -n "$pr_ref" ]; then
            gh_view_json=$(cd "$repo_path" && gh pr view "$pr_ref" --json number,title,author,state,url,baseRefName,headRefName,headRefOid,files 2>/dev/null || true)
        elif [ -n "$gh_repo_slug" ]; then
            gh_view_json=$(cd "$repo_path" && gh pr view -R "$gh_repo_slug" --json number,title,author,state,url,baseRefName,headRefName,headRefOid,files 2>/dev/null || true)
        else
            gh_view_json=$(cd "$repo_path" && gh pr view --json number,title,author,state,url,baseRefName,headRefName,headRefOid,files 2>/dev/null || true)
        fi

        if [ -n "$gh_view_json" ] && printf '%s' "$gh_view_json" | jq -e '.number != null' >/dev/null 2>&1; then
            source_mode="gh"
            pr_number=$(printf '%s' "$gh_view_json" | jq -r '.number // ""')
            pr_title=$(printf '%s' "$gh_view_json" | jq -r '.title // ""')
            pr_author=$(printf '%s' "$gh_view_json" | jq -r '.author.login // .author.name // ""')
            pr_state=$(printf '%s' "$gh_view_json" | jq -r '.state // ""')
            pr_url=$(printf '%s' "$gh_view_json" | jq -r '.url // ""')
            pr_base=$(printf '%s' "$gh_view_json" | jq -r '.baseRefName // ""')
            pr_head=$(printf '%s' "$gh_view_json" | jq -r '.headRefName // ""')
            pr_head_sha=$(printf '%s' "$gh_view_json" | jq -r '.headRefOid // ""')
            changed_files_json=$(printf '%s' "$gh_view_json" | jq -c '[.files[]?.path // empty]')

            if [ -n "$gh_repo_slug" ]; then
                pr_repo_slug="$gh_repo_slug"
            elif [ -n "$pr_url" ]; then
                pr_repo_slug=$(printf '%s' "$pr_url" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#')
            fi
            if [ -z "$pr_repo_slug" ] || [ "$pr_repo_slug" = "$pr_url" ]; then
                local origin_url
                origin_url=$(git -C "$repo_path" remote get-url origin 2>/dev/null || true)
                [ -n "$origin_url" ] && pr_repo_slug=$(_review_remote_to_slug "$origin_url")
            fi

            if [ -n "$pr_ref" ] && [ -n "$gh_repo_slug" ]; then
                (cd "$repo_path" && gh pr diff "$pr_ref" -R "$gh_repo_slug" 2>/dev/null > "$raw_diff_file") || true
            elif [ -n "$pr_ref" ]; then
                (cd "$repo_path" && gh pr diff "$pr_ref" 2>/dev/null > "$raw_diff_file") || true
            elif [ -n "$gh_repo_slug" ]; then
                (cd "$repo_path" && gh pr diff -R "$gh_repo_slug" 2>/dev/null > "$raw_diff_file") || true
            else
                (cd "$repo_path" && gh pr diff 2>/dev/null > "$raw_diff_file") || true
            fi
        elif [ -n "$pr_ref" ]; then
            # User explicitly requested a PR number/URL, but gh could not fetch it
            rm -f "$raw_diff_file" "$filtered_diff_file" "$final_diff_file"
            log_err "Could not fetch PR #${pr_ref} for '${target_repo}' via gh CLI. Ensure 'gh auth status' is authenticated or use GitHub MCP."
            exit 1
        fi
    elif [ -n "$pr_ref" ]; then
        rm -f "$raw_diff_file" "$filtered_diff_file" "$final_diff_file"
        log_err "Requested PR #${pr_ref}, but 'gh' CLI is not installed. Install gh CLI or connect GitHub MCP via 'mars agent setup-github-mcp'."
        exit 1
    fi

    # 2. Local git diff fallback (no explicit PR ref or no active PR on branch)
    if [ -z "$source_mode" ]; then
        pr_head=$(git_current_branch "$repo_path")
        pr_head_sha=$(git -C "$repo_path" rev-parse HEAD 2>/dev/null || true)
        local base_ref=""
        if git -C "$repo_path" show-ref --verify --quiet "refs/remotes/origin/$resolved_base"; then
            base_ref="origin/$resolved_base"
        elif git -C "$repo_path" show-ref --verify --quiet "refs/heads/$resolved_base"; then
            base_ref="$resolved_base"
        fi

        if [ "$local_only" -eq 0 ] && [ -n "$base_ref" ]; then
            git -C "$repo_path" diff "${base_ref}...HEAD" > "$raw_diff_file" 2>/dev/null || true
            if [ -s "$raw_diff_file" ]; then
                source_mode="git_branch"
                pr_base="$resolved_base"
                changed_files_json=$(git -C "$repo_path" diff --name-only "${base_ref}...HEAD" 2>/dev/null | jq -R -s 'split("\n") | map(select(length > 0))')
            fi
        fi

        if [ -z "$source_mode" ]; then
            # Fallback to staged + unstaged working tree changes against HEAD
            git -C "$repo_path" diff HEAD > "$raw_diff_file" 2>/dev/null || true
            source_mode="git_working_tree"
            pr_base="HEAD"
            changed_files_json=$(git -C "$repo_path" diff --name-only HEAD 2>/dev/null | jq -R -s 'split("\n") | map(select(length > 0))')
        fi
    fi

    _review_filter_diff_file "$raw_diff_file" "$filtered_diff_file"

    local total_lines diff_truncated="false"
    total_lines=$(wc -l < "$filtered_diff_file" | tr -d '[:space:]')
    total_lines="${total_lines:-0}"

    if [ "$max_diff_lines" -gt 0 ] 2>/dev/null && [ "$total_lines" -gt "$max_diff_lines" ]; then
        head -n "$max_diff_lines" "$filtered_diff_file" > "$final_diff_file"
        printf '\n[... diff truncated at %s of %s lines ...]\n' "$max_diff_lines" "$total_lines" >> "$final_diff_file"
        diff_truncated="true"
    else
        cp "$filtered_diff_file" "$final_diff_file"
    fi

    if [ "$fmt" = "json" ]; then
        local diff_ranges_json
        diff_ranges_json=$(_review_extract_diff_ranges_json "$filtered_diff_file")
        jq -n \
            --arg project "$ACTIVE_PROJECT_NAME" \
            --arg root "$ACTIVE_ROOT_DIR" \
            --arg service "$target_repo" \
            --arg service_path "$repo_path" \
            --arg language "$repo_lang" \
            --arg convention_dir "$ACTIVE_CONVENTION_DIR" \
            --arg source "$source_mode" \
            --arg pr_number "$pr_number" \
            --arg pr_title "$pr_title" \
            --arg pr_author "$pr_author" \
            --arg pr_state "$pr_state" \
            --arg pr_url "$pr_url" \
            --arg pr_repo_slug "$pr_repo_slug" \
            --arg pr_base "$pr_base" \
            --arg pr_head "$pr_head" \
            --arg pr_head_sha "$pr_head_sha" \
            --argjson changed_files "$changed_files_json" \
            --argjson diff_line_ranges "$diff_ranges_json" \
            --argjson diff_lines "$total_lines" \
            --argjson diff_truncated "$diff_truncated" \
            --rawfile diff "$final_diff_file" \
            '{
                project: $project,
                root: $root,
                service: $service,
                service_path: $service_path,
                language: $language,
                convention_dir: $convention_dir,
                source: $source,
                pr: {
                    number: $pr_number,
                    title: $pr_title,
                    author: $pr_author,
                    state: $pr_state,
                    url: $pr_url,
                    repo_slug: $pr_repo_slug,
                    base_branch: $pr_base,
                    head_branch: $pr_head,
                    head_sha: $pr_head_sha
                },
                changed_files: $changed_files,
                diff_line_ranges: $diff_line_ranges,
                diff_lines: $diff_lines,
                diff_truncated: $diff_truncated,
                diff: $diff
            }'
    else
        echo -e "${BLUE}=== MARS PR Review Bundle: ${target_repo} (${ACTIVE_PROJECT_NAME}) ===${NC}"
        echo -e "  Source     : ${CYAN}${source_mode}${NC}"
        echo -e "  Language   : ${WHITE}${repo_lang}${NC}"
        echo -e "  Convention : ${WHITE}${ACTIVE_CONVENTION_DIR:-none}${NC}"
        if [ -n "$pr_number" ]; then
            echo -e "  PR         : ${YELLOW}#${pr_number}${NC} ${pr_title}"
            [ -n "$pr_author" ] && echo -e "  Author     : ${pr_author}"
            [ -n "$pr_url" ] && echo -e "  URL        : ${pr_url}"
        fi
        echo -e "  Branches   : ${CYAN}${pr_head}${NC} -> ${GREEN}${pr_base}${NC}"
        echo ""
        echo -e "${YELLOW}Changed Files:${NC}"
        local f_cnt=0 f_line
        while IFS= read -r f_line; do
            [ -z "$f_line" ] && continue
            f_cnt=$((f_cnt + 1))
            echo "  - $f_line"
        done < <(printf '%s' "$changed_files_json" | jq -r '.[]')
        [ "$f_cnt" -eq 0 ] && echo -e "  ${DIM}(no changes detected)${NC}"
        echo ""
        echo -e "${GREEN}Unified Diff (${total_lines} lines):${NC}"
        if [ -s "$final_diff_file" ]; then
            cat "$final_diff_file"
        else
            echo -e "  ${DIM}(empty diff)${NC}"
        fi
    fi

    rm -f "$raw_diff_file" "$filtered_diff_file" "$final_diff_file"
    trap - INT TERM
    return 0
}
