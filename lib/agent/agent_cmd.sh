#!/usr/bin/env bash
# MARS Command: agent (Multi-Agent Integration & Convention Auto-Discovery Router)

# shellcheck source=lib/agent/convention.sh
source "$MARS_ROOT/lib/agent/convention.sh"
# shellcheck source=lib/agent/context_gen.sh
source "$MARS_ROOT/lib/agent/context_gen.sh"
# shellcheck source=lib/agent/installer.sh
source "$MARS_ROOT/lib/agent/installer.sh"

run_agent_help() {
    echo -e "${BLUE}Usage: mars agent <subcommand> [options]${NC}"
    echo ""
    echo "Subcommands:"
    echo "  install [targets]                   Install MARS agent integration globally."
    echo "                                      Targets: --all, --antigravity, --claude, --cursor, --gemini, --codex"
    echo "                                      (No flags: auto-detects installed agent directories)"
    echo "  uninstall [targets]                 Remove MARS integration from selected agents (or --all)"
    echo "  status                              Show installation status across all supported agents"
    echo "  detect [--dir <path>]               Exit 0 & print project/repo if directory is managed by MARS"
    echo "  context [--dir <path>] [--format prompt|json]"
    echo "                                      Emit MARS project + convention folder + cross-service graph context"
    echo "  setup-github-mcp [--mode remote|stdio] [--token <pat>] [--config <path>] [--dry-run]"
    echo "                                      Safely merge GitHub MCP config into ~/.gemini/config/mcp_config.json"
}

run_agent_cmd() {
    local subcmd="${1:-help}"
    shift || true

    case "$subcmd" in
        install)
            agent_run_install "$@"
            ;;
        uninstall)
            agent_run_uninstall "$@"
            ;;
        status)
            agent_status_all
            ;;
        setup-github-mcp)
            agent_setup_github_mcp "$@"
            ;;
        detect)
            local target_dir="$(pwd)"
            while [ $# -gt 0 ]; do
                case "$1" in
                    -d|--dir) target_dir="$2"; shift 2 ;;
                    *)        shift ;;
                esac
            done
            if detect_context "$target_dir"; then
                echo "PROJECT=${ACTIVE_PROJECT_NAME}"
                echo "ROOT=${ACTIVE_ROOT_DIR}"
                echo "REPO=${ACTIVE_CURRENT_REPO}"
                echo "CONVENTION_DIR=${ACTIVE_CONVENTION_DIR}"
                return 0
            else
                return 1
            fi
            ;;
        context)
            local target_dir="$(pwd)"
            local fmt="prompt"
            while [ $# -gt 0 ]; do
                case "$1" in
                    -d|--dir)    target_dir="$2"; shift 2 ;;
                    -f|--format) fmt="$2"; shift 2 ;;
                    --json)      fmt="json"; shift ;;
                    *)           shift ;;
                esac
            done
            case "$fmt" in
                json)   agent_generate_context_json "$target_dir" ;;
                prompt) agent_generate_context_prompt "$target_dir" ;;
                *)
                    log_err "Unsupported format '$fmt'. Use 'prompt' or 'json'."
                    exit 1
                    ;;
            esac
            ;;
        help|-h|--help|*)
            run_agent_help
            ;;
    esac
}
