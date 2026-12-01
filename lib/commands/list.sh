#!/usr/bin/env bash
# MARS Command: list (-l)

run_list_services() {
    local target_project="${1:-}"
    local filter_repo="${2:-}"

    if [ -n "$target_project" ]; then
        if ! load_project_context "$target_project"; then
            printf "${RED}${TXT_OPEN_ERR}${NC}\n" "$target_project" >&2
            exit 1
        fi
        printf "${CYAN}${TXT_CTX_USE}${NC}\n" "$ACTIVE_PROJECT_NAME"
    else
        if ! detect_context; then
            echo -e "${RED}${TXT_CTX_ERR}${NC}" >&2
            exit 1
        fi
        printf "${CYAN}${TXT_CTX_DETECT}${NC}\n" "$ACTIVE_PROJECT_NAME"
    fi

    printf "${BLUE}${TXT_LIST_TITLE}${NC}\n" "$ACTIVE_PROJECT_NAME"
    printf "  ${DIM}Branch mode: %s | Convention: %s${NC}\n" \
        "$([ "$ACTIVE_BRANCH_MODE" = "fixed" ] && echo "fixed ($ACTIVE_DEFAULT_BRANCH)" || echo "auto")" \
        "${ACTIVE_CONVENTION_DIR:-none}"

    local repo branch target_branch status_txt role_tag
    for repo in "${ACTIVE_REPOS[@]}"; do
        if [ -n "$filter_repo" ] && [ "$repo" != "$filter_repo" ]; then
            continue
        fi

        if [ -d "$ACTIVE_ROOT_DIR/$repo" ]; then
            branch=$(git_current_branch "$ACTIVE_ROOT_DIR/$repo")
            target_branch=$(resolve_target_branch "$ACTIVE_PROJECT_NAME" "$repo")

            if git_is_dirty "$ACTIVE_ROOT_DIR/$repo"; then
                status_txt="${RED}[MODIFIED]${NC}"
            else
                status_txt="${GREEN}[CLEAN]${NC}"
            fi

            role_tag=""
            if [ -n "$ACTIVE_CONVENTION_DIR" ] && [ "$repo" = "$ACTIVE_CONVENTION_DIR" ]; then
                role_tag=" ${MAGENTA}[CONVENTION]${NC}"
            fi

            printf "  ${CYAN}%-26s${NC} : ${YELLOW}%-18s${NC} ${DIM}(sync: %-10s)${NC} %b%b\n" \
                "$repo" "$branch" "$target_branch" "$status_txt" "$role_tag"
        else
            printf "  ${CYAN}%-26s${NC} : ${RED}[MISSING DIR]${NC}\n" "$repo"
        fi
    done
}
