#!/usr/bin/env bash
# MARS Command: Batch Git Operations (sync/-a & switch/-s)

run_batch_ops() {
    local op_type="$1"
    local filter_repo="${2:-}"
    local target_project="${3:-}"
    local branch_override="${4:-}"

    if ! resolve_project_or_context "$target_project"; then
        exit 1
    fi

    echo -e "${BLUE}Project: ${ACTIVE_PROJECT_NAME}${NC}"

    local repo repo_path resolved_branch matched=0 failed=0
    for repo in "${ACTIVE_REPOS[@]}"; do
        if [ -n "$filter_repo" ] && [ "$repo" != "$filter_repo" ]; then
            continue
        fi
        matched=$((matched + 1))

        repo_path="$ACTIVE_ROOT_DIR/$repo"
        if [ ! -d "$repo_path" ]; then
            log_warn "Skipping missing repo folder: $repo"
            continue
        fi

        resolved_branch=$(resolve_target_branch "$ACTIVE_PROJECT_NAME" "$repo" "$branch_override")
        echo -e "${BLUE}>> ${repo}${NC} ${DIM}(branch: ${resolved_branch})${NC}"

        case "$op_type" in
            update)
                if ! git_sync_repo "$repo_path" "$resolved_branch"; then
                    log_err "Failed syncing $repo from origin/$resolved_branch"
                    failed=$((failed + 1))
                fi
                ;;
            switch)
                if ! git_switch_repo "$repo_path" "$resolved_branch"; then
                    log_err "Failed switching $repo to $resolved_branch"
                    failed=$((failed + 1))
                fi
                ;;
        esac
    done

    if [ -n "$filter_repo" ] && [ "$matched" -eq 0 ]; then
        printf "${RED}${TXT_OPEN_REPO_ERR}${NC}\n" "$filter_repo" "$ACTIVE_PROJECT_NAME" >&2
        exit 1
    fi

    if [ "$failed" -gt 0 ]; then
        log_warn "Completed with $failed error(s)."
        return 1
    fi
    return 0
}
