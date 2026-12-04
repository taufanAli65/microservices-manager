#!/usr/bin/env bash
# MARS Multi-Agent Global Installer (Antigravity, Claude Code, Cursor, Gemini CLI, Codex CLI)

MARS_MARKER_START="<!-- MARS_START -->"
MARS_MARKER_END="<!-- MARS_END -->"

# Render template replacing __MARS_BIN__ (and legacy __MARS_ENTRYPOINT__) with resolved manager.sh path
_render_agent_template() {
    local tpl_file="$1"
    local entry_path="$MARS_ROOT/manager.sh"
    local escaped_entry
    escaped_entry=$(printf '%s' "$entry_path" | sed 's/[&|]/\\&/g')
    sed -e "s|__MARS_BIN__|${escaped_entry}|g" \
        -e "s|__MARS_ENTRYPOINT__|${escaped_entry}|g" "$tpl_file"
}

# Idempotently insert or replace <!-- MARS_START -->...<!-- MARS_END --> in target markdown file
_upsert_marker_block() {
    local target_file="$1"
    local block_tpl="$2"

    mkdir -p "$(dirname "$target_file")"
    local rendered_block
    rendered_block=$(_render_agent_template "$block_tpl")

    if ! printf '%s\n' "$rendered_block" | grep -Fq "$MARS_MARKER_START"; then
        rendered_block="${MARS_MARKER_START}"$'\n'"${rendered_block}"$'\n'"${MARS_MARKER_END}"
    fi

    if [ ! -f "$target_file" ]; then
        printf '%s\n' "$rendered_block" > "$target_file"
        return 0
    fi

    local tmp_file="${target_file}.mars.tmp.$$"
    if grep -Fq "$MARS_MARKER_START" "$target_file" 2>/dev/null; then
        awk -v start="$MARS_MARKER_START" -v end="$MARS_MARKER_END" '
            $0 == start { skip = 1; next }
            $0 == end { skip = 0; next }
            !skip { print }
        ' "$target_file" > "$tmp_file"
        printf '%s\n' "$rendered_block" >> "$tmp_file"
        mv "$tmp_file" "$target_file"
    else
        cp "$target_file" "$tmp_file"
        printf '\n%s\n' "$rendered_block" >> "$tmp_file"
        mv "$tmp_file" "$target_file"
    fi
}

# Remove <!-- MARS_START -->...<!-- MARS_END --> from target markdown file without disturbing other content
_remove_marker_block() {
    local target_file="$1"
    [ -f "$target_file" ] || return 0

    if ! grep -Fq "$MARS_MARKER_START" "$target_file" 2>/dev/null; then
        return 0
    fi

    local tmp_file="${target_file}.mars.tmp.$$"
    awk -v start="$MARS_MARKER_START" -v end="$MARS_MARKER_END" '
        $0 == start { skip = 1; next }
        $0 == end { skip = 0; next }
        !skip { print }
    ' "$target_file" > "$tmp_file"
    mv "$tmp_file" "$target_file"
}

# --- Target Installers ---

_install_bundled_skill() {
    local skill_name="$1"
    local target_dir="$2"
    local src_dir="$MARS_ROOT/templates/agent/skills/$skill_name"
    mkdir -p "$target_dir"
    _render_agent_template "$src_dir/SKILL.md" > "$target_dir/SKILL.md"
    if [ -d "$src_dir/references" ]; then
        mkdir -p "$target_dir/references"
        cp -R "$src_dir/references/." "$target_dir/references/"
    fi
}

_install_antigravity() {
    local plugin_dir="$HOME/.gemini/config/plugins/mars"
    mkdir -p "$plugin_dir/hooks" "$plugin_dir/rules" "$plugin_dir/skills/mars"

    cp "$MARS_ROOT/templates/agent/antigravity/plugin.json" "$plugin_dir/plugin.json"
    cp "$MARS_ROOT/templates/agent/antigravity/hooks.json" "$plugin_dir/hooks.json"
    sed "s|__PLUGIN_DIR__|${plugin_dir}|g" "$MARS_ROOT/templates/agent/antigravity/mcp_config.json" > "$plugin_dir/mcp_config.json"
    _render_agent_template "$MARS_ROOT/templates/agent/antigravity/mcp_server.sh" > "$plugin_dir/mcp_server.sh"
    chmod +x "$plugin_dir/mcp_server.sh"
    _render_agent_template "$MARS_ROOT/templates/agent/antigravity/session_start.sh" > "$plugin_dir/hooks/session_start.sh"
    chmod +x "$plugin_dir/hooks/session_start.sh"
    _render_agent_template "$MARS_ROOT/templates/agent/antigravity/AGENTS.md" > "$plugin_dir/rules/AGENTS.md"
    _render_agent_template "$MARS_ROOT/templates/agent/antigravity/SKILL.md" > "$plugin_dir/skills/mars/SKILL.md"
    _install_bundled_skill "solutioning" "$plugin_dir/skills/solutioning"
    _install_bundled_skill "make-cards" "$plugin_dir/skills/make-cards"
    _install_bundled_skill "review" "$plugin_dir/skills/review"

    log_ok "Installed Antigravity global plugin -> $plugin_dir"
}

_uninstall_antigravity() {
    local plugin_dir="$HOME/.gemini/config/plugins/mars"
    if [ -d "$plugin_dir" ]; then
        rm -rf "$plugin_dir"
        log_ok "Removed Antigravity global plugin ($plugin_dir)"
    else
        log_info "Antigravity plugin not installed."
    fi
}

_install_claude() {
    _upsert_marker_block "$HOME/.claude/CLAUDE.md" "$MARS_ROOT/templates/agent/claude_block.md"
    mkdir -p "$HOME/.claude/skills/mars"
    _render_agent_template "$MARS_ROOT/templates/agent/antigravity/SKILL.md" > "$HOME/.claude/skills/mars/SKILL.md"
    _install_bundled_skill "solutioning" "$HOME/.claude/skills/solutioning"
    _install_bundled_skill "make-cards" "$HOME/.claude/skills/make-cards"
    _install_bundled_skill "review" "$HOME/.claude/skills/review"
    log_ok "Installed Claude Code integration -> $HOME/.claude/CLAUDE.md & skills/{mars,solutioning,make-cards,review}/SKILL.md"
}

_uninstall_claude() {
    _remove_marker_block "$HOME/.claude/CLAUDE.md"
    rm -rf "$HOME/.claude/skills/mars" "$HOME/.claude/skills/solutioning" "$HOME/.claude/skills/make-cards" "$HOME/.claude/skills/review"
    log_ok "Removed Claude Code integration."
}

_install_cursor() {
    mkdir -p "$HOME/.cursor/rules"
    _render_agent_template "$MARS_ROOT/templates/agent/cursor_rule.mdc" > "$HOME/.cursor/rules/mars.mdc"
    log_ok "Installed Cursor global rule -> $HOME/.cursor/rules/mars.mdc"
}

_uninstall_cursor() {
    rm -f "$HOME/.cursor/rules/mars.mdc"
    log_ok "Removed Cursor global rule."
}

_install_gemini() {
    _upsert_marker_block "$HOME/.gemini/GEMINI.md" "$MARS_ROOT/templates/agent/gemini_block.md"
    mkdir -p "$HOME/.gemini/skills/mars"
    _render_agent_template "$MARS_ROOT/templates/agent/antigravity/SKILL.md" > "$HOME/.gemini/skills/mars/SKILL.md"
    _install_bundled_skill "solutioning" "$HOME/.gemini/skills/solutioning"
    _install_bundled_skill "make-cards" "$HOME/.gemini/skills/make-cards"
    _install_bundled_skill "review" "$HOME/.gemini/skills/review"
    log_ok "Installed Gemini CLI integration -> $HOME/.gemini/GEMINI.md & skills/{mars,solutioning,make-cards,review}/SKILL.md"
}

_uninstall_gemini() {
    _remove_marker_block "$HOME/.gemini/GEMINI.md"
    rm -rf "$HOME/.gemini/skills/mars" "$HOME/.gemini/skills/solutioning" "$HOME/.gemini/skills/make-cards" "$HOME/.gemini/skills/review"
    log_ok "Removed Gemini CLI integration."
}

_install_codex() {
    _upsert_marker_block "$HOME/.codex/AGENTS.md" "$MARS_ROOT/templates/agent/codex_block.md"
    log_ok "Installed Codex CLI integration -> $HOME/.codex/AGENTS.md"
}

_uninstall_codex() {
    _remove_marker_block "$HOME/.codex/AGENTS.md"
    log_ok "Removed Codex CLI integration."
}

agent_install_antigravity() { _install_antigravity "$@"; }
agent_uninstall_antigravity() { _uninstall_antigravity "$@"; }
agent_install_claude() { _install_claude "$@"; }
agent_uninstall_claude() { _uninstall_claude "$@"; }
agent_install_cursor() { _install_cursor "$@"; }
agent_uninstall_cursor() { _uninstall_cursor "$@"; }
agent_install_gemini() { _install_gemini "$@"; }
agent_uninstall_gemini() { _uninstall_gemini "$@"; }
agent_install_codex() { _install_codex "$@"; }
agent_uninstall_codex() { _uninstall_codex "$@"; }
agent_show_status() { agent_status_all "$@"; }

agent_status_all() {
    echo -e "${BLUE}=== MARS Multi-Agent Installation Status ===${NC}"

    if [ -f "$HOME/.gemini/config/plugins/mars/plugin.json" ]; then
        echo -e "  Antigravity : ${GREEN}[installed]${NC} ($HOME/.gemini/config/plugins/mars)"
    else
        echo -e "  Antigravity : ${DIM}[not installed]${NC}"
    fi

    if [ -f "$HOME/.claude/CLAUDE.md" ] && grep -Fq "$MARS_MARKER_START" "$HOME/.claude/CLAUDE.md" 2>/dev/null; then
        echo -e "  Claude Code : ${GREEN}[installed]${NC} ($HOME/.claude/CLAUDE.md)"
    else
        echo -e "  Claude Code : ${DIM}[not installed]${NC}"
    fi

    if [ -f "$HOME/.cursor/rules/mars.mdc" ]; then
        echo -e "  Cursor      : ${GREEN}[installed]${NC} ($HOME/.cursor/rules/mars.mdc)"
    else
        echo -e "  Cursor      : ${DIM}[not installed]${NC}"
    fi

    if [ -f "$HOME/.gemini/GEMINI.md" ] && grep -Fq "$MARS_MARKER_START" "$HOME/.gemini/GEMINI.md" 2>/dev/null; then
        echo -e "  Gemini CLI  : ${GREEN}[installed]${NC} ($HOME/.gemini/GEMINI.md)"
    else
        echo -e "  Gemini CLI  : ${DIM}[not installed]${NC}"
    fi

    if [ -f "$HOME/.codex/AGENTS.md" ] && grep -Fq "$MARS_MARKER_START" "$HOME/.codex/AGENTS.md" 2>/dev/null; then
        echo -e "  Codex CLI   : ${GREEN}[installed]${NC} ($HOME/.codex/AGENTS.md)"
    else
        echo -e "  Codex CLI   : ${DIM}[not installed]${NC}"
    fi

    local gh_mcp_cfg="$HOME/.gemini/config/mcp_config.json"
    if [ -f "$gh_mcp_cfg" ] && jq -e '.mcpServers.github != null' "$gh_mcp_cfg" >/dev/null 2>&1; then
        local gh_mode="stdio"
        if jq -e '.mcpServers.github.url != null' "$gh_mcp_cfg" >/dev/null 2>&1; then
            gh_mode="remote"
        fi
        echo -e "  GitHub MCP  : ${GREEN}[configured: ${gh_mode}]${NC} ($gh_mcp_cfg)"
    else
        echo -e "  GitHub MCP  : ${DIM}[not configured]${NC} (run 'mars agent setup-github-mcp')"
    fi
}

# Safely configure GitHub MCP in ~/.gemini/config/mcp_config.json via atomic jq merge
agent_setup_github_mcp() {
    local mode="remote"
    local token=""
    local cfg_path="$HOME/.gemini/config/mcp_config.json"
    local dry_run=0

    while [ $# -gt 0 ]; do
        case "$1" in
            --mode)     [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; return 1; }; mode="$2"; shift 2 ;;
            --token)    [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; return 1; }; token="$2"; shift 2 ;;
            --config)   [ $# -lt 2 ] && { log_err "Option '$1' requires a value."; return 1; }; cfg_path="$2"; shift 2 ;;
            --dry-run)  dry_run=1; shift ;;
            -h|--help)
                echo -e "${BLUE}Usage: mars agent setup-github-mcp [options]${NC}"
                echo ""
                echo "Options:"
                echo "  --mode <remote|stdio>   Transport mode (default: remote Streamable HTTP)"
                echo "  --token <pat>           GitHub PAT (defaults to GITHUB_PERSONAL_ACCESS_TOKEN, GITHUB_TOKEN, gh auth token, or prompt)"
                echo "  --config <path>         Target mcp_config.json (default: ~/.gemini/config/mcp_config.json)"
                echo "  --dry-run               Print merged JSON preview (token redacted) without writing file"
                return 0
                ;;
            *)          shift ;;
        esac
    done

    if [ "$mode" != "remote" ] && [ "$mode" != "stdio" ]; then
        log_err "Unsupported mode '$mode'. Use 'remote' or 'stdio'."
        return 1
    fi

    if [ -z "$token" ] && [ -n "${GITHUB_PERSONAL_ACCESS_TOKEN:-}" ]; then
        token="$GITHUB_PERSONAL_ACCESS_TOKEN"
    fi
    if [ -z "$token" ] && [ -n "${GITHUB_TOKEN:-}" ]; then
        token="$GITHUB_TOKEN"
    fi
    if [ -z "$token" ] && has_cmd "gh"; then
        token=$(gh auth token 2>/dev/null || true)
    fi
    if [ -z "$token" ] && [ "$dry_run" -eq 0 ] && [ -t 0 ]; then
        printf "Enter GitHub Personal Access Token (recommended: read-only PR & Contents): " >&2
        read -r -s token
        echo "" >&2
    fi

    if [ -z "$token" ]; then
        if [ "$dry_run" -eq 1 ]; then
            token="<GITHUB_PERSONAL_ACCESS_TOKEN>"
        else
            log_err "GitHub token not provided. Pass --token <pat>, export GITHUB_PERSONAL_ACCESS_TOKEN, or run 'gh auth login'."
            return 1
        fi
    fi

    local entry_token="$token"
    if [ "$dry_run" -eq 1 ] && [ "$token" != "<GITHUB_PERSONAL_ACCESS_TOKEN>" ]; then
        entry_token="***REDACTED***"
    fi

    local entry_json
    if [ "$mode" = "remote" ]; then
        entry_json=$(jq -n --arg tok "$entry_token" \
            '{url: "https://api.githubcopilot.com/mcp/", headers: {Authorization: ("Bearer " + $tok)}}')
    else
        entry_json=$(jq -n --arg tok "$entry_token" \
            '{command: "github-mcp-server", args: ["stdio"], env: {GITHUB_PERSONAL_ACCESS_TOKEN: $tok}}')
    fi

    local base_json='{"mcpServers":{}}'
    if [ -f "$cfg_path" ]; then
        if jq -e 'type == "object"' "$cfg_path" >/dev/null 2>&1; then
            base_json=$(cat "$cfg_path")
        else
            log_err "Existing config is not valid JSON: $cfg_path"
            return 1
        fi
    fi

    local merged_json
    merged_json=$(printf '%s' "$base_json" | jq --argjson gh "$entry_json" '.mcpServers = ((.mcpServers // {}) + {github: $gh})')

    if [ "$dry_run" -eq 1 ]; then
        printf '%s\n' "$merged_json"
        return 0
    fi

    mkdir -p "$(dirname "$cfg_path")"
    local tmp_file="${cfg_path}.tmp.$$"
    (umask 077 && printf '%s\n' "$merged_json" > "$tmp_file")
    chmod 600 "$tmp_file"
    mv "$tmp_file" "$cfg_path"

    log_ok "Configured GitHub MCP (${mode}) in ${cfg_path} (permissions: 600)."
    if [ "$mode" = "stdio" ] && ! has_cmd "github-mcp-server"; then
        log_warn "'github-mcp-server' binary not found in PATH. Install it or switch to '--mode remote'."
    fi
    return 0
}

# Auto-detect installed agent directories when no explicit flags are passed
_detect_installed_agents() {
    local targets=()
    [ -d "$HOME/.gemini" ] && targets+=("antigravity" "gemini")
    [ -d "$HOME/.claude" ] && targets+=("claude")
    [ -d "$HOME/.cursor" ] && targets+=("cursor")
    [ -d "$HOME/.codex" ] && targets+=("codex")
    if [ "${#targets[@]}" -eq 0 ]; then
        targets+=("antigravity")
    fi
    printf '%s\n' "${targets[@]}"
}

agent_run_install() {
    local targets=()
    local all_flag=0

    while [ $# -gt 0 ]; do
        case "$1" in
            --all)         all_flag=1; shift ;;
            --antigravity) targets+=("antigravity"); shift ;;
            --claude)      targets+=("claude"); shift ;;
            --cursor)      targets+=("cursor"); shift ;;
            --gemini)      targets+=("gemini"); shift ;;
            --codex)       targets+=("codex"); shift ;;
            *)             shift ;;
        esac
    done

    if [ "$all_flag" -eq 1 ]; then
        targets=("antigravity" "claude" "cursor" "gemini" "codex")
    elif [ "${#targets[@]}" -eq 0 ]; then
        local t
        while IFS= read -r t; do
            [ -n "$t" ] && targets+=("$t")
        done < <(_detect_installed_agents)
    fi

    local target
    for target in "${targets[@]}"; do
        case "$target" in
            antigravity) _install_antigravity ;;
            claude)      _install_claude ;;
            cursor)      _install_cursor ;;
            gemini)      _install_gemini ;;
            codex)       _install_codex ;;
        esac
    done
}

agent_run_uninstall() {
    local targets=()
    local all_flag=0

    while [ $# -gt 0 ]; do
        case "$1" in
            --all)         all_flag=1; shift ;;
            --antigravity) targets+=("antigravity"); shift ;;
            --claude)      targets+=("claude"); shift ;;
            --cursor)      targets+=("cursor"); shift ;;
            --gemini)      targets+=("gemini"); shift ;;
            --codex)       targets+=("codex"); shift ;;
            *)             shift ;;
        esac
    done

    if [ "$all_flag" -eq 1 ] || [ "${#targets[@]}" -eq 0 ]; then
        targets=("antigravity" "claude" "cursor" "gemini" "codex")
    fi

    local target
    for target in "${targets[@]}"; do
        case "$target" in
            antigravity) _uninstall_antigravity ;;
            claude)      _uninstall_claude ;;
            cursor)      _uninstall_cursor ;;
            gemini)      _uninstall_gemini ;;
            codex)       _uninstall_codex ;;
        esac
    done
}
