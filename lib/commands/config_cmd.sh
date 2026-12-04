#!/usr/bin/env bash
# MARS Command: config (branch, repo-branch, convention, rescan, lang, show)

change_lang() {
    local new_lang="${1:-}"
    if [ "$new_lang" != "en" ] && [ "$new_lang" != "id" ]; then
        printf "${RED}${TXT_LANG_INVALID}${NC}\n" "$new_lang" >&2
        exit 1
    fi
    CURRENT_LANG="$new_lang"
    save_lang
    set_language
    printf "${GREEN}${TXT_LANG_UPDATED}${NC}\n" "$CURRENT_LANG"
}

run_config_show() {
    local target_project="${1:-}"
    if ! resolve_project_or_context "$target_project"; then
        exit 1
    fi

    echo -e "${BLUE}=== MARS Config: ${ACTIVE_PROJECT_NAME} ===${NC}"
    echo -e "  Root           : ${WHITE}${ACTIVE_ROOT_DIR}${NC}"
    echo -e "  Branch Mode    : ${YELLOW}${ACTIVE_BRANCH_MODE}${NC}"
    echo -e "  Default Branch : ${YELLOW}${ACTIVE_DEFAULT_BRANCH}${NC}"
    echo -e "  Convention Dir : ${MAGENTA}${ACTIVE_CONVENTION_DIR:-none}${NC}"
    echo -e "  Config File    : ${DIM}${MARS_CONFIG_FILE}${NC}"
    local key val
    for key in $MARS_PROJECT_SETTABLE_KEYS; do
        val=$(jq -c --arg p "$ACTIVE_PROJECT_NAME" --arg k "$key" '.projects[$p][$k] // empty' "$MARS_CONFIG_FILE")
        [ -n "$val" ] && printf "  %-15s: ${DIM}%s${NC}\n" "$key" "$val"
    done
    echo ""
    echo -e "  ${BOLD}Repositories:${NC}"

    local r path detected override role effective extra
    while IFS="$MARS_FS" read -r r path detected override role; do
        [ -n "$r" ] || continue
        effective=$(active_repo_branch "$r")
        extra=""
        if [ -n "$override" ]; then
            extra=" ${MAGENTA}(override: $override)${NC}"
        fi
        if [ "$role" = "convention" ]; then
            extra="${extra} ${CYAN}[convention]${NC}"
        fi
        if [ "$path" != "$r" ]; then
            extra="${extra} ${DIM}[$path]${NC}"
        fi
        printf "    ${CYAN}%-26s${NC} effective: ${GREEN}%-12s${NC} ${DIM}(detected: %s)${NC}%b\n" \
            "$r" "$effective" "$detected" "$extra"
    done < <(jq -r --arg p "$ACTIVE_PROJECT_NAME" '
        (.projects[$p].repos // {}) | to_entries | sort_by(.key)[]
        | [.key, (.value.path // .key), (.value.branch // "main"), (.value.branch_override // ""), (.value.role // "service")]
        | join("\u001f")' "$MARS_CONFIG_FILE")
}

run_config_rescan() {
    local target_project="${1:-}"
    if ! resolve_project_or_context "$target_project"; then
        exit 1
    fi

    local conv_dir="$ACTIVE_CONVENTION_DIR"
    if [ -z "$conv_dir" ]; then
        conv_dir=$(detect_candidate_convention_dir "$ACTIVE_ROOT_DIR")
    fi

    local repos_json
    repos_json=$(scan_project_repos_json "$ACTIVE_ROOT_DIR" "$conv_dir" "$ACTIVE_PROJECT_NAME") || exit 1

    config_save_project \
        "$ACTIVE_PROJECT_NAME" \
        "$ACTIVE_ROOT_DIR" \
        "$ACTIVE_BRANCH_MODE" \
        "$ACTIVE_DEFAULT_BRANCH" \
        "$conv_dir" \
        "$repos_json"

    local count
    count=$(printf '%s' "$repos_json" | jq 'length')
    log_ok "Rescanned project '$ACTIVE_PROJECT_NAME' ($count repos, convention: ${conv_dir:-none})."
    warn_domain_mapping_mismatch "$(project_domain_source_path "$ACTIVE_PROJECT_NAME" "$ACTIVE_ROOT_DIR")" "$repos_json"
}

run_config_help() {
    echo -e "${BLUE}Usage: mars config <subcommand> [options]${NC}"
    echo ""
    echo "Subcommands:"
    echo "  show [-i <project>]                         Show active project configuration & resolved branches"
    echo "  branch <auto|main|master|<name>> [-i <p>]   Set project-wide branch strategy"
    echo "  repo-branch <repo> <branch|auto> [-i <p>]   Override default branch for one repo"
    echo "  convention <dir|none> [-i <project>]        Set or clear convention folder (e.g. apollo-convention)"
    echo "  rescan [-i <project>]                       Re-scan git repos & default branches"
    echo "  set <key> <json|null> [-i <project>]        Set project key: ignore, stack_conventions, url_rules, sync, domain_source"
    echo "  lang <en|id>                                Change CLI language"
}

run_config_cmd() {
    local subcmd="${1:-help}"
    shift || true

    local target_project=""
    local positional=()
    while [ $# -gt 0 ]; do
        case "$1" in
            -i|-I|-inventory|--project)
                target_project="$2"; shift 2 ;;
            *)
                positional+=("$1"); shift ;;
        esac
    done

    case "$subcmd" in
        show)
            run_config_show "${target_project:-${positional[0]:-}}"
            ;;
        branch)
            local branch_val="${positional[0]:-}"
            if [ -z "$branch_val" ]; then
                log_err "Usage: mars config branch <auto|main|master|<branch>> [-i <project>]"
                exit 1
            fi
            if ! resolve_project_or_context "$target_project"; then
                exit 1
            fi
            config_set_project_branch "$ACTIVE_PROJECT_NAME" "$branch_val"
            if [ "$branch_val" = "auto" ]; then
                log_ok "Project '$ACTIVE_PROJECT_NAME' branch mode set to 'auto' (uses each repo's detected default branch)."
            else
                log_ok "Project '$ACTIVE_PROJECT_NAME' branch mode set to fixed '$branch_val' (all repos sync from '$branch_val')."
            fi
            ;;
        repo-branch)
            local repo_name="${positional[0]:-}"
            local branch_val="${positional[1]:-}"
            if [ -z "$repo_name" ] || [ -z "$branch_val" ]; then
                log_err "Usage: mars config repo-branch <repo> <branch|auto> [-i <project>]"
                exit 1
            fi
            if ! resolve_project_or_context "$target_project"; then
                exit 1
            fi
            if ! config_set_repo_branch "$ACTIVE_PROJECT_NAME" "$repo_name" "$branch_val"; then
                printf "${RED}${TXT_OPEN_REPO_ERR}${NC}\n" "$repo_name" "$ACTIVE_PROJECT_NAME" >&2
                exit 1
            fi
            log_ok "Repo '$repo_name' in '$ACTIVE_PROJECT_NAME' branch set to '$branch_val'."
            ;;
        convention)
            local conv_val="${positional[0]:-}"
            if [ -z "$conv_val" ]; then
                log_err "Usage: mars config convention <dir|none> [-i <project>]"
                exit 1
            fi
            if ! resolve_project_or_context "$target_project"; then
                exit 1
            fi
            if [ "$conv_val" != "none" ] && [ ! -d "$(resolve_convention_path "$ACTIVE_ROOT_DIR" "$conv_val")" ]; then
                log_warn "Directory '$(resolve_convention_path "$ACTIVE_ROOT_DIR" "$conv_val")' does not exist yet; saving path anyway."
            fi
            config_set_convention_dir "$ACTIVE_PROJECT_NAME" "$conv_val"
            log_ok "Convention folder for '$ACTIVE_PROJECT_NAME' set to '${conv_val}'."
            ;;
        rescan)
            run_config_rescan "$target_project"
            ;;
        set)
            local set_key="${positional[0]:-}"
            local set_val="${positional[1]:-}"
            if [ -z "$set_key" ] || [ -z "$set_val" ]; then
                log_err "Usage: mars config set <key> <json|null> [-i <project>]  (keys: $MARS_PROJECT_SETTABLE_KEYS)"
                exit 1
            fi
            if ! resolve_project_or_context "$target_project"; then
                exit 1
            fi
            config_set_project_key "$ACTIVE_PROJECT_NAME" "$set_key" "$set_val"
            case $? in
                0) printf "${GREEN}${TXT_CONFIG_SET_OK}${NC}\n" "$set_key" "$ACTIVE_PROJECT_NAME" ;;
                2) printf "${RED}${TXT_CONFIG_SET_BAD_KEY}${NC}\n" "$set_key" "$MARS_PROJECT_SETTABLE_KEYS" >&2; exit 1 ;;
                *) printf "${RED}${TXT_CONFIG_SET_BAD_JSON}${NC}\n" "$set_key" >&2; exit 1 ;;
            esac
            ;;
        lang)
            change_lang "${positional[0]:-}"
            ;;
        help|-h|--help|*)
            run_config_help
            ;;
    esac
}
