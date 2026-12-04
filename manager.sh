#!/usr/bin/env bash

# ==========================================
# MARS - Microservices Automated Repo Sync
# Version: 2.0.0 (Modular Pure Bash)
# ==========================================

set -u

# Resolve MARS_ROOT safely even when invoked through symlinks (e.g. /usr/local/bin/mars)
_mars_resolve_root() {
    local source_path="${BASH_SOURCE[0]}"
    while [ -L "$source_path" ]; do
        local dir
        dir="$(cd -P "$(dirname "$source_path")" >/dev/null 2>&1 && pwd)"
        source_path="$(readlink "$source_path")"
        case "$source_path" in
            /*) ;;
            *) source_path="$dir/$source_path" ;;
        esac
    done
    cd -P "$(dirname "$source_path")" >/dev/null 2>&1 && pwd
}

MARS_ROOT="$(_mars_resolve_root)"
export MARS_ROOT

# Load Core Modules
# shellcheck source=lib/core/constants.sh
source "$MARS_ROOT/lib/core/constants.sh"
# shellcheck source=lib/core/utils.sh
source "$MARS_ROOT/lib/core/utils.sh"
# shellcheck source=lib/core/i18n.sh
source "$MARS_ROOT/lib/core/i18n.sh"
# shellcheck source=lib/core/git.sh
source "$MARS_ROOT/lib/core/git.sh"
# shellcheck source=lib/core/config.sh
source "$MARS_ROOT/lib/core/config.sh"
# shellcheck source=lib/core/context.sh
source "$MARS_ROOT/lib/core/context.sh"

# Load Command Modules
# shellcheck source=lib/commands/init.sh
source "$MARS_ROOT/lib/commands/init.sh"
# shellcheck source=lib/commands/inventory.sh
source "$MARS_ROOT/lib/commands/inventory.sh"
# shellcheck source=lib/commands/list.sh
source "$MARS_ROOT/lib/commands/list.sh"
# shellcheck source=lib/commands/open.sh
source "$MARS_ROOT/lib/commands/open.sh"
# shellcheck source=lib/commands/delete.sh
source "$MARS_ROOT/lib/commands/delete.sh"
# shellcheck source=lib/commands/batch.sh
source "$MARS_ROOT/lib/commands/batch.sh"
# shellcheck source=lib/commands/config_cmd.sh
source "$MARS_ROOT/lib/commands/config_cmd.sh"
# shellcheck source=lib/commands/help.sh
source "$MARS_ROOT/lib/commands/help.sh"

# Load Knowledge Graph Modules (if present)
if [ -f "$MARS_ROOT/lib/graph/graph_cmd.sh" ]; then
    # shellcheck source=lib/graph/graph_cmd.sh
    source "$MARS_ROOT/lib/graph/graph_cmd.sh"
fi

# Load Agent Integration Modules (if present)
if [ -f "$MARS_ROOT/lib/agent/agent_cmd.sh" ]; then
    # shellcheck source=lib/agent/agent_cmd.sh
    source "$MARS_ROOT/lib/agent/agent_cmd.sh"
fi

# ==========================================
# MAIN EXECUTION FLOW
# ==========================================
main() {
    # Raise soft file-descriptor limit when macOS defaults to 256
    local cur_nofile
    cur_nofile=$(ulimit -n 2>/dev/null || echo "256")
    if [ "$cur_nofile" != "unlimited" ] && [ "$cur_nofile" -lt 2048 ] 2>/dev/null; then
        ulimit -n 2048 2>/dev/null || true
    fi

    detect_os
    require_cmd "jq" "Install jq (e.g., 'brew install jq' on macOS or 'apt install jq' on Linux)." || exit 1
    load_config_lang
    set_language

    local cmd="${1:-}"
    shift || true

    case "$cmd" in
        init)
            require_cmd "git" || exit 1
            run_init "$@"
            ;;

        -i|-inventory|inventory)
            run_inventory
            ;;

        -d|-delete|delete)
            run_delete "$@"
            ;;

        -o|-open|open)
            if [ -z "${1:-}" ]; then
                log_err "Specify project name."
                exit 1
            fi
            local proj_arg="$1"
            shift
            local repo_arg=""
            while [ $# -gt 0 ]; do
                case "$1" in
                    -r|-repo|--repo) repo_arg="$2"; shift 2 ;;
                    *) shift ;;
                esac
            done
            run_open "$proj_arg" "$repo_arg"
            ;;

        -l|-list|list)
            require_cmd "git" || exit 1
            local target_proj=""
            local filter_repo=""
            local filter_domain=""
            while [ $# -gt 0 ]; do
                case "$1" in
                    -i|-I|-inventory|--project) target_proj="$2"; shift 2 ;;
                    -r|-repo|--repo) filter_repo="$2"; shift 2 ;;
                    -domain|--domain) filter_domain="$2"; shift 2 ;;
                    *) shift ;;
                esac
            done
            run_list_services "$target_proj" "$filter_repo" "$filter_domain"
            ;;

        __sync_one)
            run_sync_one "$@"
            ;;

        -a|-all|sync)
            require_cmd "git" || exit 1
            local target_proj=""
            local filter_repo=""
            local filter_domain=""
            local branch_override=""
            local insight_mode=0
            local insight_report=""
            if [ "${1:-}" = "insight" ]; then
                insight_mode=1
                shift
            fi
            while [ $# -gt 0 ]; do
                case "$1" in
                    -i|-I|-inventory|--project) target_proj="$2"; shift 2 ;;
                    -r|-repo|--repo) filter_repo="$2"; shift 2 ;;
                    -domain|--domain) filter_domain="$2"; shift 2 ;;
                    -b|-branch|--branch) branch_override="$2"; shift 2 ;;
                    *) [ "$insight_mode" -eq 1 ] && insight_report="$1"; shift ;;
                esac
            done
            if [ "$insight_mode" -eq 1 ]; then
                run_sync_insight "$target_proj" "$insight_report"
            else
                run_batch_ops "update" "$filter_repo" "$target_proj" "$branch_override" "$filter_domain"
            fi
            ;;

        -s|-switch|switch)
            require_cmd "git" || exit 1
            local target_branch=""
            local filter_repo=""
            local filter_domain=""
            local target_proj=""
            local all_flag=0
            while [ $# -gt 0 ]; do
                case "$1" in
                    -b|-branch|--branch) target_branch="$2"; shift 2 ;;
                    -r|-repo|--repo) filter_repo="$2"; shift 2 ;;
                    -domain|--domain) filter_domain="$2"; shift 2 ;;
                    --all) all_flag=1; shift ;;
                    -i|-I|-inventory|--project) target_proj="$2"; shift 2 ;;
                    *) shift ;;
                esac
            done
            run_batch_ops "switch" "$filter_repo" "$target_proj" "$target_branch" "$filter_domain" "$all_flag"
            ;;

        config)
            run_config_cmd "$@"
            ;;

        graph)
            if ! type run_graph_cmd >/dev/null 2>&1; then
                log_err "Knowledge Graph module is not loaded."
                exit 1
            fi
            run_graph_cmd "$@"
            ;;

        agent)
            if ! type run_agent_cmd >/dev/null 2>&1; then
                log_err "Agent integration module is not loaded."
                exit 1
            fi
            run_agent_cmd "$@"
            ;;

        -lang|--lang)
            change_lang "${1:-}"
            ;;

        -v|-version|--version)
            echo "${MARS_APP_NAME} v${MARS_VERSION}"
            ;;

        -h|-help|--help|help|"")
            show_help
            ;;

        *)
            log_err "Unknown command: $cmd"
            show_help
            exit 1
            ;;
    esac
}

main "$@"
