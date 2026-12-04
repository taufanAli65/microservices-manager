#!/usr/bin/env bash
# MARS Command: open (-o)

run_open() {
    local project_target="${1:-}"
    local repo_target="${2:-}"

    if ! load_project_context "$project_target"; then
        printf "${RED}${TXT_OPEN_ERR}${NC}\n" "$project_target" >&2
        exit 1
    fi

    local target_path="$ACTIVE_ROOT_DIR"
    if [ -n "$repo_target" ]; then
        target_path=$(active_repo_path "$repo_target")
        if ! active_repo_index "$repo_target" >/dev/null || [ ! -d "$target_path" ]; then
            printf "${RED}${TXT_OPEN_REPO_ERR}${NC}\n" "$repo_target" "$project_target" >&2
            exit 1
        fi
    fi

    printf "${CYAN}${TXT_OPEN_MSG}${NC}\n" "$target_path"
    if [ "$OS_TYPE" = "macOS" ]; then
        open "$target_path"
    elif [ "$OS_TYPE" = "Windows" ]; then
        explorer "$target_path"
    else
        xdg-open "$target_path"
    fi
}
