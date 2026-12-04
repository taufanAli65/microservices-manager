#!/usr/bin/env bash
# MARS Command: list (-l)

run_list_services() {
    local target_project="${1:-}"
    local filter_repo="${2:-}"
    local filter_domain="${3:-}"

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

    local i repo repo_path domain last_domain="" branch target_branch status_txt role_tag
    i=0
    while [ "$i" -lt "${#ACTIVE_REPOS[@]}" ]; do
        repo="${ACTIVE_REPOS[$i]}"
        domain="${ACTIVE_REPO_DOMAINS[$i]}"
        repo_path="$ACTIVE_ROOT_DIR/${ACTIVE_REPO_PATHS[$i]}"
        target_branch="${ACTIVE_REPO_BRANCHES[$i]}"
        i=$((i + 1))
        repo_matches_filters "$repo" "$filter_repo" "$filter_domain" || continue
        echo "$domain${MARS_FS}$repo${MARS_FS}$repo_path${MARS_FS}$target_branch"
    done | sort -t "$MARS_FS" -k1,1 -k2,2 | while IFS="$MARS_FS" read -r domain repo repo_path target_branch; do
        if [ -n "$domain" ] && [ "$domain" != "$last_domain" ]; then
            printf "  ${BOLD}[%s]${NC}\n" "$domain"
            last_domain="$domain"
        fi

        if [ -d "$repo_path" ]; then
            branch=$(git_current_branch "$repo_path")

            if git_is_dirty "$repo_path"; then
                status_txt="${RED}[MODIFIED]${NC}"
            else
                status_txt="${GREEN}[CLEAN]${NC}"
            fi

            role_tag=""
            if [ -n "$ACTIVE_CONVENTION_ABS" ] && [ "$repo_path" = "$ACTIVE_CONVENTION_ABS" ]; then
                role_tag=" ${MAGENTA}[CONVENTION]${NC}"
            fi

            printf "  ${CYAN}%-26s${NC} : ${YELLOW}%-18s${NC} ${DIM}(sync: %-10s)${NC} %b%b\n" \
                "$repo" "$branch" "$target_branch" "$status_txt" "$role_tag"
        else
            printf "  ${CYAN}%-26s${NC} : ${RED}[MISSING DIR]${NC}\n" "$repo"
        fi
    done
}
