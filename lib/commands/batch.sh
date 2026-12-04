#!/usr/bin/env bash
# MARS Command: Batch Git Operations (sync/-a & switch/-s)

# Child entrypoint for parallel sync: manager.sh __sync_one <tmpdir> <branch_filter> "<repo_path>${MARS_FS}<default_branch>"
run_sync_one() {
    local tmp_dir="$1" branch_filter="$2" record="$3"
    local repo_path="${record%%"$MARS_FS"*}"
    local default_branch="${record#*"$MARS_FS"}"
    local repo
    repo=$(basename "$repo_path")
    git_safe_sync_repo "$repo" "$repo_path" "$tmp_dir/$repo" "$branch_filter" "$default_branch"
}

_project_setting() {
    jq -r --arg p "$ACTIVE_PROJECT_NAME" "$1" "$MARS_CONFIG_FILE" 2>/dev/null
}

# Pipe a report into the configured sync.insight_cmd and append its output.
run_sync_insight_on_report() {
    local report="$1" insight_cmd text
    insight_cmd=$(_project_setting '.projects[$p].sync.insight_cmd // empty')
    [ -n "$insight_cmd" ] || return 0
    # Drop a previous insight section so reruns replace it.
    sed -i.bak '/^---$/,$d' "$report" && rm -f "$report.bak"
    if text=$(sh -c "$insight_cmd" < "$report"); then
        printf -- '---\n\n# Insight\n\n%s\n' "$text" >> "$report"
        printf '%s\n' "$text"
    else
        printf "${YELLOW}${TXT_SYNC_INSIGHT_FAILED}${NC}\n" "$report" >&2
    fi
}

# mars sync insight [report]: rerun insight on the latest (or given) report.
run_sync_insight() {
    local target_project="$1" report="${2:-}"
    resolve_project_or_context "$target_project" || exit 1
    local report_dir
    report_dir=$(_project_setting '.projects[$p].sync.report_dir // empty')
    if [ -z "$report" ] && [ -n "$report_dir" ]; then
        report=$(ls -t "$(resolve_convention_path "$ACTIVE_ROOT_DIR" "$report_dir")"/*.md 2>/dev/null | head -1)
    fi
    if [ -z "$report" ] || [ ! -f "$report" ]; then
        log_err "$TXT_SYNC_NO_REPORT"
        exit 1
    fi
    if ! grep -q '^### ' "$report"; then
        printf "$TXT_SYNC_NOTHING_NEW\n" "$report"
        return 0
    fi
    run_sync_insight_on_report "$report"
}

_batch_sync() {
    local filter_repo="$1" filter_domain="$2" branch_override="$3"

    if [ -n "$filter_repo" ] && ! active_repo_index "$filter_repo" >/dev/null; then
        printf "${RED}${TXT_OPEN_REPO_ERR}${NC}\n" "$filter_repo" "$ACTIVE_PROJECT_NAME" >&2
        exit 1
    fi

    local jobs report_dir
    jobs=$(_project_setting '.projects[$p].sync.jobs // 8')
    report_dir=$(_project_setting '.projects[$p].sync.report_dir // empty')

    local tmp_dir
    tmp_dir=$(mktemp -d)

    local i count=0
    i=0
    while [ "$i" -lt "${#ACTIVE_REPOS[@]}" ]; do
        if repo_matches_filters "${ACTIVE_REPOS[$i]}" "$filter_repo" "$filter_domain"; then
            if [ -d "$ACTIVE_ROOT_DIR/${ACTIVE_REPO_PATHS[$i]}" ]; then
                printf '%s%s%s\0' "$ACTIVE_ROOT_DIR/${ACTIVE_REPO_PATHS[$i]}" "$MARS_FS" "${ACTIVE_REPO_BRANCHES[$i]}" >> "$tmp_dir/jobs.list"
                count=$((count + 1))
            else
                log_warn "Skipping missing repo folder: ${ACTIVE_REPOS[$i]}"
            fi
        fi
        i=$((i + 1))
    done

    printf "${DIM}${TXT_SYNC_RUNNING}${NC}\n" "$count" "$jobs"
    if [ -s "$tmp_dir/jobs.list" ]; then
        xargs -0 -n 1 -P "$jobs" "$MARS_ROOT/manager.sh" __sync_one "$tmp_dir" "$branch_override" < "$tmp_dir/jobs.list"
    fi

    cat "$tmp_dir"/*.status 2>/dev/null | sort > "$tmp_dir/all.tsv"
    local updated uptodate skipped errors newcount movedcount
    updated=$(awk -F'\t' '$1=="updated"' "$tmp_dir/all.tsv" | wc -l | tr -d ' ')
    uptodate=$(awk -F'\t' '$1=="uptodate"' "$tmp_dir/all.tsv" | wc -l | tr -d ' ')
    skipped=$(awk -F'\t' '$1=="skipped"' "$tmp_dir/all.tsv" | wc -l | tr -d ' ')
    errors=$(awk -F'\t' '$1=="error"' "$tmp_dir/all.tsv" | wc -l | tr -d ' ')
    newcount=$(cat "$tmp_dir"/*.md 2>/dev/null | grep -c '^### `' || true)
    movedcount=$(cat "$tmp_dir"/*.md 2>/dev/null | grep -c '^### [^`]' || true)

    local summary
    summary=$(printf "$TXT_SYNC_SUMMARY" "$updated" "$uptodate" "$skipped" "$errors" "$newcount" "$movedcount")
    echo "$summary"
    awk -F'\t' '$1 != "uptodate" { printf "  %-8s %s — %s\n", $1, $2, $3 }' "$tmp_dir/all.tsv"

    if [ -n "$report_dir" ]; then
        local report_abs report
        report_abs=$(resolve_convention_path "$ACTIVE_ROOT_DIR" "$report_dir")
        mkdir -p "$report_abs"
        report="$report_abs/$(date +%Y-%m-%d-%H%M).md"
        {
            printf "# $TXT_SYNC_RPT_TITLE\n\n" "$(date '+%Y-%m-%d %H:%M')"
            printf '%s\n\n' "$summary"
            awk -F'\t' '$1 != "uptodate" { printf "- **%s** `%s` — %s\n", $1, $2, $3 }' "$tmp_dir/all.tsv"
            printf '\n'
            cat "$tmp_dir"/*.md 2>/dev/null
        } > "$report"
        if [ $((newcount + movedcount)) -gt 0 ]; then
            run_sync_insight_on_report "$report"
        fi
        printf "$TXT_SYNC_REPORT_SAVED\n" "$report"
    fi

    rm -rf "$tmp_dir"
    [ "$errors" -eq 0 ]
}

_batch_switch() {
    local filter_repo="$1" filter_domain="$2" branch_override="$3" all_flag="$4"

    if [ -z "$filter_repo" ] && [ -z "$filter_domain" ] && [ "$all_flag" -ne 1 ]; then
        log_err "$TXT_SWITCH_SCOPE_REQUIRED"
        exit 1
    fi
    if [ -n "$filter_repo" ] && ! active_repo_index "$filter_repo" >/dev/null; then
        printf "${RED}${TXT_OPEN_REPO_ERR}${NC}\n" "$filter_repo" "$ACTIVE_PROJECT_NAME" >&2
        exit 1
    fi

    local i repo repo_path target result switched=0 skipped=0 missing=0 failed=0
    i=0
    while [ "$i" -lt "${#ACTIVE_REPOS[@]}" ]; do
        repo="${ACTIVE_REPOS[$i]}"
        repo_path="$ACTIVE_ROOT_DIR/${ACTIVE_REPO_PATHS[$i]}"
        target="${branch_override:-${ACTIVE_REPO_BRANCHES[$i]}}"
        i=$((i + 1))
        repo_matches_filters "$repo" "$filter_repo" "$filter_domain" || continue
        [ -d "$repo_path" ] || { log_warn "Skipping missing repo folder: $repo"; continue; }

        result=$(git_safe_switch_repo "$repo_path" "$target")
        case "$result" in
            switched) switched=$((switched + 1)) ;;
            skipped) skipped=$((skipped + 1)); printf "  ${YELLOW}%-8s${NC} %s — %s\n" "skipped" "$repo" "$TXT_SWITCH_DIRTY" ;;
            missing) missing=$((missing + 1)); printf "  ${YELLOW}%-8s${NC} %s — %s\n" "missing" "$repo" "$target" ;;
            *) failed=$((failed + 1)); printf "  ${RED}%-8s${NC} %s — %s\n" "failed" "$repo" "$target" ;;
        esac
    done

    printf "$TXT_SWITCH_SUMMARY\n" "$switched" "$skipped" "$missing" "$failed"
    [ "$failed" -eq 0 ]
}

run_batch_ops() {
    local op_type="$1"
    local filter_repo="${2:-}"
    local target_project="${3:-}"
    local branch_override="${4:-}"
    local filter_domain="${5:-}"
    local all_flag="${6:-0}"

    if ! resolve_project_or_context "$target_project"; then
        exit 1
    fi

    echo -e "${BLUE}Project: ${ACTIVE_PROJECT_NAME}${NC}"

    case "$op_type" in
        update) _batch_sync "$filter_repo" "$filter_domain" "$branch_override" ;;
        switch) _batch_switch "$filter_repo" "$filter_domain" "$branch_override" "$all_flag" ;;
    esac
}
