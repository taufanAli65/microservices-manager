#!/usr/bin/env bash
# MARS Command: delete (-d)

run_delete() {
    local project_target=""
    local force_yes=0

    while [ $# -gt 0 ]; do
        case "$1" in
            -y|--yes) force_yes=1; shift ;;
            *)
                if [ -z "$project_target" ]; then
                    project_target="$1"
                fi
                shift
                ;;
        esac
    done

    if [ -z "$project_target" ]; then
        log_err "Specify project name."
        exit 1
    fi

    if ! config_project_exists "$project_target"; then
        printf "${RED}${TXT_ERR_NOT_FOUND}${NC}\n" >&2
        exit 1
    fi

    local confirm="y"
    if [ "$force_yes" -eq 0 ]; then
        printf "$TXT_DEL_CONFIRM" "$project_target"
        read -r confirm
    fi

    if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
        config_remove_project "$project_target"
        local slug
        slug=$(slugify "$project_target")
        rm -f "$MARS_GRAPHS_DIR/${slug}.db" 2>/dev/null || true
        echo -e "${GREEN}${TXT_DEL_DONE}${NC}"
    else
        echo -e "${YELLOW}${TXT_DEL_CANCEL}${NC}"
    fi
}
