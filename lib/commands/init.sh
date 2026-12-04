#!/usr/bin/env bash
# MARS Command: init (register project, auto-detect branches & convention folder)

detect_candidate_convention_dir() {
    local root_dir="$1"
    local d name lower_name

    # Priority 1: folder name matching convention/standard/guideline
    for d in "$root_dir"/*/; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        lower_name=$(to_lower "$name")
        case "$lower_name" in
            *convention*|*standard*|*guideline*|*playbook*)
                echo "$name"
                return 0
                ;;
        esac
    done

    # Priority 2: non-service folder containing AGENTS.md, GEMINI.md, skills/, or .agents/
    for d in "$root_dir"/*/; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        if [ -d "$d/skills" ] || [ -d "$d/.agents" ] || [ -f "$d/AGENTS.md" ] || [ -f "$d/GEMINI.md" ]; then
            if [ ! -f "$d/package.json" ] && [ ! -f "$d/go.mod" ] && [ ! -f "$d/pom.xml" ] && [ ! -f "$d/pyproject.toml" ]; then
                echo "$name"
                return 0
            fi
        fi
    done

    echo ""
}

# Prints "<kind>\t<rel_path>" for every git repo at depth <= 3 under root (kind: repo|worktree).
# Never descends into a found repo, so submodules/nested repos inside a repo are not registered.
discover_repo_dirs() {
    local root_dir="$1"
    local d rel
    while IFS= read -r d; do
        rel="${d#"$root_dir"/}"
        if [ -f "$d/.git" ] && grep -q '/worktrees/' "$d/.git" 2>/dev/null; then
            printf 'worktree\t%s\n' "$rel"
        else
            printf 'repo\t%s\n' "$rel"
        fi
    done < <(find "$root_dir" -mindepth 1 -maxdepth 3 \
                \( -name .git -o -name node_modules -o -name .idea \) -prune \
                -o -type d -exec test -e '{}/.git' \; -print -prune 2>/dev/null | sort)
}

# Build stack label used for convention mapping (independent of detect_service_language).
_any_path_exists() {
    local f
    for f in "$@"; do [ -e "$f" ] && return 0; done
    return 1
}

detect_repo_stack() {
    local d="$1"
    if [ -f "$d/pom.xml" ]; then echo "maven"
    elif [ -f "$d/angular.json" ]; then echo "angular"
    elif [ -f "$d/pubspec.yaml" ]; then echo "flutter"
    elif ls "$d"/build.gradle* >/dev/null 2>&1 || ls "$d"/settings.gradle* >/dev/null 2>&1; then
        if [ -d "$d/app/src/main" ] || ls "$d"/app/build.gradle* >/dev/null 2>&1; then
            echo "android"
        else
            echo "gradle"
        fi
    elif _any_path_exists "$d"/*.xcodeproj "$d"/*.xcworkspace "$d"/Package.swift "$d"/*.podspec "$d"/Podfile; then
        echo "ios"
    elif [ -f "$d/package.json" ]; then echo "node"
    else echo "other"
    fi
}

# Warn (never fail) when a domain mapping file disagrees with the folder layout.
# Mapping file format: "<domain>\t<repo>" per line.
warn_domain_mapping_mismatch() {
    local map_file="$1" repos_json="$2"
    [ -f "$map_file" ] || return 0
    local line
    while IFS= read -r line; do
        [ -n "$line" ] && log_warn "$line"
    done < <(printf '%s' "$repos_json" | jq -r 'to_entries[] | "\(.key)\t\(.value.domain // "")"' \
        | awk -F'\t' -v miss="$TXT_DOMAIN_MAP_MISSING" -v diff="$TXT_DOMAIN_MAP_DIFF" -v extra="$TXT_DOMAIN_MAP_EXTRA" '
            NR == FNR { if ($2 != "") map[$2] = $1; next }
            { seen[$1] = 1
              if (!($1 in map)) printf(extra "\n", $1)
              else if (map[$1] != $2) printf(diff "\n", $1, $2, map[$1]) }
            END { for (r in map) if (!(r in seen)) printf(miss "\n", r) }
        ' "$map_file" -)
}

# Scan root_dir for git repos and return JSON map:
# { "<repo>": { "branch", "role", "path", "domain", "stack"[, "branch_override"] } }
# Fails (return 1) on duplicate repo names; reports skipped linked worktrees on stderr.
scan_project_repos_json() {
    local root_dir="$1"
    local conv_dir="${2:-}"
    local existing_project="${3:-}"

    local found
    found=$(discover_repo_dirs "$root_dir")

    local wt
    while IFS=$'\t' read -r _ wt; do
        [ -n "$wt" ] && printf "${YELLOW}${TXT_INIT_SKIP_WORKTREE}${NC}\n" "$wt" >&2
    done < <(printf '%s\n' "$found" | grep '^worktree' || true)

    local repo_paths dups
    repo_paths=$(printf '%s\n' "$found" | awk -F'\t' '$1 == "repo" { print $2 }')
    dups=$(printf '%s\n' "$repo_paths" | awk -F/ 'NF { print $NF }' | sort | uniq -d)
    if [ -n "$dups" ]; then
        local name
        while IFS= read -r name; do
            printf "${RED}${TXT_INIT_DUP_REPO}${NC}\n" "$name" \
                "$(printf '%s\n' "$repo_paths" | awk -F/ -v n="$name" '$NF == n' | tr '\n' ' ')" >&2
        done <<< "$dups"
        return 1
    fi

    local conv_abs=""
    conv_abs=$(resolve_convention_path "$root_dir" "$conv_dir")

    local existing_overrides="{}"
    if [ -n "$existing_project" ] && [ -f "$MARS_CONFIG_FILE" ]; then
        existing_overrides=$(jq -c --arg p "$existing_project" \
            '(.projects[$p].repos // {}) | with_entries(select(.value.branch_override != null) | .value = .value.branch_override)' \
            "$MARS_CONFIG_FILE" 2>/dev/null || echo "{}")
    fi

    local rel name domain branch role stack
    while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        name="${rel##*/}"
        domain=""
        case "$rel" in */*) domain="${rel%/*}"; domain="${domain##*/}" ;; esac
        branch=$(detect_repo_default_branch "$root_dir/$rel")
        stack=$(detect_repo_stack "$root_dir/$rel")
        role="service"
        if [ -n "$conv_abs" ] && [ "$root_dir/$rel" = "$conv_abs" ]; then
            role="convention"
        fi
        printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n' "$name" "$rel" "$domain" "$branch" "$role" "$stack"
    done <<< "$repo_paths" | jq -R -s --argjson ov "$existing_overrides" '
        split("\n") | map(select(length > 0) | split("\u001f"))
        | map({ key: .[0],
                value: ({ branch: .[3], role: .[4], path: .[1], domain: .[2], stack: .[5] }
                        + (if $ov[.[0]] then { branch_override: $ov[.[0]] } else {} end)) })
        | from_entries'
}

run_init() {
    local opt_name=""
    local opt_branch=""
    local opt_conv=""
    local conv_explicit=0
    local non_interactive=0

    while [ $# -gt 0 ]; do
        case "$1" in
            -n|--name)
                opt_name="$2"; shift 2 ;;
            -b|--branch)
                opt_branch="$2"; shift 2 ;;
            -c|--convention)
                opt_conv="$2"; conv_explicit=1; shift 2 ;;
            -y|--yes)
                non_interactive=1; shift ;;
            *)
                shift ;;
        esac
    done

    local current_dir default_name project_name
    current_dir=$(abs_dir "$(pwd)")
    default_name=$(basename "$current_dir")

    # Quick check for git repos first
    local repo_count
    repo_count=$(discover_repo_dirs "$current_dir" | grep -c '^repo' || true)

    if [ "$repo_count" -eq 0 ]; then
        printf "${RED}${TXT_INIT_NO_REPOS}${NC}\n" "$current_dir" >&2
        exit 1
    fi

    # 1. Project Name
    if [ -n "$opt_name" ]; then
        project_name="$opt_name"
    elif [ "$non_interactive" -eq 1 ]; then
        project_name="$default_name"
    else
        printf "$TXT_INIT_ASK_NAME" "$default_name"
        read -r input_name
        project_name="${input_name:-$default_name}"
    fi

    # 2. Branch strategy (auto | main | master | custom)
    local branch_input=""
    if [ -n "$opt_branch" ]; then
        branch_input="$opt_branch"
    elif [ "$non_interactive" -eq 1 ]; then
        branch_input="auto"
    else
        printf "$TXT_INIT_ASK_BRANCH" "auto"
        read -r branch_input
        branch_input="${branch_input:-auto}"
    fi

    local branch_mode="auto"
    local default_branch="main"
    if [ "$branch_input" != "auto" ]; then
        branch_mode="fixed"
        default_branch="$branch_input"
    fi

    # 3. Convention directory auto-detect
    local detected_conv conv_dir=""
    detected_conv=$(detect_candidate_convention_dir "$current_dir")

    if [ "$conv_explicit" -eq 1 ]; then
        conv_dir="$opt_conv"
    elif [ "$non_interactive" -eq 1 ]; then
        conv_dir="$detected_conv"
    else
        local conv_prompt_default="${detected_conv:-none}"
        printf "$TXT_INIT_ASK_CONV" "$conv_prompt_default"
        read -r input_conv
        conv_dir="${input_conv:-$conv_prompt_default}"
    fi

    if [ "$conv_dir" = "none" ]; then
        conv_dir=""
    fi

    # 4. Scan repos & detect each repo's default branch
    local repos_json
    repos_json=$(scan_project_repos_json "$current_dir" "$conv_dir" "$project_name") || exit 1
    repo_count=$(printf '%s' "$repos_json" | jq 'length')

    # If auto mode, infer most common default branch for display fallback
    if [ "$branch_mode" = "auto" ]; then
        local common_branch
        common_branch=$(printf '%s' "$repos_json" | jq -r '[.[].branch] | group_by(.) | max_by(length) | .[0] // "main"')
        default_branch="${common_branch:-main}"
    fi

    config_save_project "$project_name" "$current_dir" "$branch_mode" "$default_branch" "$conv_dir" "$repos_json"

    local mode_label="$branch_mode"
    if [ "$branch_mode" = "fixed" ]; then
        mode_label="fixed:$default_branch"
    fi

    printf "${GREEN}${TXT_INIT_SAVED}${NC}\n" "$project_name" "$repo_count" "$mode_label"
    if [ -n "$conv_dir" ]; then
        log_info "Convention folder: $conv_dir"
    fi

    # Show detected branches summary
    local r b
    while IFS=$'\t' read -r r b; do
        printf "  ${CYAN}%-26s${NC} default branch: ${YELLOW}%s${NC}\n" "$r" "$b"
    done < <(printf '%s' "$repos_json" | jq -r 'to_entries[] | "\(.value.path)\t\(.value.branch)"')

    warn_domain_mapping_mismatch "$(project_domain_source_path "$project_name" "$current_dir")" "$repos_json"
}
