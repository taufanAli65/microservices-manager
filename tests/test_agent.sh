#!/usr/bin/env bash
# Suite 3: Multi-Agent Integration, Convention Folder Discovery (apollo-convention), & Antigravity SessionStart Hook

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/test_helper.sh
source "$SCRIPT_DIR/test_helper.sh"

CURRENT_SUITE="Agent Integration Suite"
echo "=== Running ${CURRENT_SUITE} ==="

setup_isolated_env
trap teardown_isolated_env EXIT

# Create mock MARS workspace with apollo-convention folder
WS="$TEST_TMP_BASE/workspaces/apollo"
mkdir -p "$WS"
create_git_repo_with_origin "$WS" "wallet-service" "master"
create_git_repo_with_origin "$WS" "auth-service" "main"
create_git_repo_with_origin "$WS" "apollo-convention" "main"

# Populate apollo-convention with mixed formats: AGENTS.md, rules/*.md, skills/*/SKILL.md, docs/*.md
cat > "$WS/apollo-convention/AGENTS.md" <<'EOF'
# apollo Engineering Conventions
Always use structured error codes and idempotency keys.
EOF

mkdir -p "$WS/apollo-convention/rules" "$WS/apollo-convention/skills/api-design" "$WS/apollo-convention/docs"
cat > "$WS/apollo-convention/rules/java-style.md" <<'EOF'
# Java Style Rule
Use constructor injection.
EOF

cat > "$WS/apollo-convention/skills/api-design/SKILL.md" <<'EOF'
---
name: apollo-api-design
description: >-
  Standard REST API contract, error envelope, and idempotency header conventions
  for apollo microservices.
---
# API Design Skill
Use /api/v1 prefix.
EOF

# Make wallet-service a Java repo and add noise/archive/cross-stack files in apollo-convention
echo '<project><artifactId>wallet-service</artifactId></project>' > "$WS/wallet-service/pom.xml"

cat > "$WS/apollo-convention/docs/error-codes.md" <<'EOF'
# Error Codes
AP-4001: Insufficient balance.
EOF

echo "# Code of Conduct" > "$WS/apollo-convention/CODE_OF_CONDUCT.md"
echo "# TS Naming" > "$WS/apollo-convention/docs/ts-naming.instructions.md"
mkdir -p "$WS/apollo-convention/.sisyphus/archive"
echo "# Old Todo" > "$WS/apollo-convention/.sisyphus/archive/TODO.md"

# Register project & add one graph link
(cd "$WS" && "$MARS_BIN" init -y --name apollo >/dev/null 2>&1)
(cd "$WS" && "$MARS_BIN" graph init --no-codegraph >/dev/null 2>&1)
(cd "$WS" && "$MARS_BIN" graph link wallet-service auth-service -t http_call -d "POST /api/v1/tokens/verify" >/dev/null 2>&1)

# ---------------------------------------------------------
# 1. mars agent detect (inside vs outside MARS)
# ---------------------------------------------------------
det_in=$("$MARS_BIN" agent detect --dir "$WS/wallet-service" 2>&1)
assert_exit_zero $? "mars agent detect exits 0 inside wallet-service"
assert_contains "$det_in" "PROJECT=apollo" "detect outputs PROJECT=apollo"
assert_contains "$det_in" "REPO=wallet-service" "detect outputs REPO=wallet-service"
assert_contains "$det_in" "CONVENTION_DIR=apollo-convention" "detect outputs CONVENTION_DIR=apollo-convention"

"$MARS_BIN" agent detect --dir "$TEST_TMP_BASE" >/dev/null 2>&1
assert_exit_nonzero $? "mars agent detect exits non-zero outside MARS projects"

# ---------------------------------------------------------
# 2. mars agent context (prompt & json) discovers all convention assets + graph neighbors
# ---------------------------------------------------------
ctx_json=$("$MARS_BIN" agent context --dir "$WS/wallet-service" --format json 2>&1)
assert_eq "apollo" "$(printf '%s' "$ctx_json" | jq -r '.project')" "context json has project apollo"
assert_eq "wallet-service" "$(printf '%s' "$ctx_json" | jq -r '.current_repo')" "context json identifies current_repo"
assert_eq "false" "$(printf '%s' "$ctx_json" | jq -r '.graph.codegraph_indexed')" "context json reports codegraph_indexed=false when .codegraph missing"
assert_eq "apollo-api-design" "$(printf '%s' "$ctx_json" | jq -r '.convention.skills[0].name')" "convention skill frontmatter name parsed"
assert_contains "$(printf '%s' "$ctx_json" | jq -r '.convention.skills[0].description')" "Standard REST API contract" "convention skill folded YAML description parsed"
assert_contains "$(printf '%s' "$ctx_json" | jq -r '.convention.rules[0]')" "java-style.md" "convention rules/*.md discovered"
assert_contains "$(printf '%s' "$ctx_json" | jq -r '.convention.docs[]')" "docs/error-codes.md" "convention docs/*.md discovered"
assert_not_contains "$(printf '%s' "$ctx_json" | jq -r '.convention.docs[]')" "CODE_OF_CONDUCT.md" "boilerplate CODE_OF_CONDUCT.md filtered out"
assert_not_contains "$(printf '%s' "$ctx_json" | jq -r '.convention.docs[]')" "ts-naming.instructions.md" "cross-stack ts-* doc filtered out for Java repo"
assert_not_contains "$(printf '%s' "$ctx_json" | jq -r '.convention.docs[]')" ".sisyphus" "archive .sisyphus/ directory filtered out"

ctx_prompt=$("$MARS_BIN" agent context --dir "$WS/wallet-service" --format prompt 2>&1)
assert_contains "$ctx_prompt" "[MARS_CONTEXT]" "prompt context starts with marker"
assert_contains "$ctx_prompt" "Intra-Service CodeGraph: not indexed" "prompt reports CodeGraph not indexed when .codegraph missing"
assert_contains "$ctx_prompt" "apollo-convention/AGENTS.md" "prompt includes AGENTS.md path"
assert_contains "$ctx_prompt" "apollo-api-design" "prompt includes discovered skill"
assert_contains "$ctx_prompt" "wallet-service --[http_call (1)]--> auth-service: POST /api/v1/tokens/verify" "prompt includes cross-service graph neighbor"

# Simulate CodeGraph indexed in wallet-service
mkdir -p "$WS/wallet-service/.codegraph"
ctx_json_cg=$("$MARS_BIN" agent context --dir "$WS/wallet-service" --format json 2>&1)
assert_eq "true" "$(printf '%s' "$ctx_json_cg" | jq -r '.graph.codegraph_indexed')" "context json reports codegraph_indexed=true when .codegraph exists"
ctx_prompt_cg=$("$MARS_BIN" agent context --dir "$WS/wallet-service" --format prompt 2>&1)
assert_contains "$ctx_prompt_cg" "Intra-Service CodeGraph: indexed (.codegraph/ present" "prompt reports CodeGraph indexed when .codegraph exists"

# Verify compact [MARS_CONTEXT] caps detail list at 3 items + (+N more)
(cd "$WS" && "$MARS_BIN" graph link wallet-service auth-service -t http_call -d "POST /api/v1/tokens/x-refresh" >/dev/null 2>&1)
(cd "$WS" && "$MARS_BIN" graph link wallet-service auth-service -t http_call -d "POST /api/v1/tokens/y-revoke" >/dev/null 2>&1)
(cd "$WS" && "$MARS_BIN" graph link wallet-service auth-service -t http_call -d "POST /api/v1/tokens/z-keys" >/dev/null 2>&1)
ctx_prompt_capped=$("$MARS_BIN" agent context --dir "$WS/wallet-service" --format prompt 2>&1)
assert_contains "$ctx_prompt_capped" "wallet-service --[http_call (4)]--> auth-service:" "prompt groups all 4 edges between wallet-service and auth-service"
assert_contains "$ctx_prompt_capped" "(+1 more)" "prompt caps detail list at 3 examples and shows (+1 more)"

# ---------------------------------------------------------
# 3. Multi-agent install --all preserves existing user rules & is idempotent
# ---------------------------------------------------------
mkdir -p "$HOME/.claude" "$HOME/.gemini" "$HOME/.codex"
echo "# My Existing Claude Rules" > "$HOME/.claude/CLAUDE.md"
echo "# My Existing Gemini Rules" > "$HOME/.gemini/GEMINI.md"
echo "# My Existing Codex Rules" > "$HOME/.codex/AGENTS.md"

out=$("$MARS_BIN" agent install --all 2>&1)
assert_exit_zero $? "mars agent install --all exits 0"

# Re-run to verify idempotency (no duplicate blocks)
"$MARS_BIN" agent install --all >/dev/null 2>&1

assert_file_exists "$HOME/.gemini/config/plugins/mars/plugin.json" "Antigravity plugin.json installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/hooks.json" "Antigravity hooks.json installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/mcp_config.json" "Antigravity mcp_config.json installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/mcp_server.sh" "Antigravity mcp_server.sh installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/hooks/session_start.sh" "Antigravity session_start.sh installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/rules/AGENTS.md" "Antigravity plugin rule installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/skills/mars/SKILL.md" "Antigravity plugin skill installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/skills/solutioning/SKILL.md" "Antigravity solutioning skill installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/skills/solutioning/references/template.md" "Antigravity solutioning template installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/skills/make-cards/SKILL.md" "Antigravity make-cards skill installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/skills/make-cards/references/template.md" "Antigravity make-cards template installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/skills/review/SKILL.md" "Antigravity review skill installed"
assert_file_exists "$HOME/.gemini/config/plugins/mars/skills/review/references/template.md" "Antigravity review template installed"
assert_file_exists "$HOME/.cursor/rules/mars.mdc" "Cursor rule installed"
assert_file_exists "$HOME/.claude/skills/mars/SKILL.md" "Claude skill installed"
assert_file_exists "$HOME/.claude/skills/solutioning/SKILL.md" "Claude solutioning skill installed"
assert_file_exists "$HOME/.claude/skills/solutioning/references/template.md" "Claude solutioning template installed"
assert_file_exists "$HOME/.claude/skills/make-cards/SKILL.md" "Claude make-cards skill installed"
assert_file_exists "$HOME/.claude/skills/make-cards/references/template.md" "Claude make-cards template installed"
assert_file_exists "$HOME/.claude/skills/review/SKILL.md" "Claude review skill installed"
assert_file_exists "$HOME/.claude/skills/review/references/template.md" "Claude review template installed"
assert_file_exists "$HOME/.gemini/skills/mars/SKILL.md" "Gemini CLI skill installed"
assert_file_exists "$HOME/.gemini/skills/solutioning/SKILL.md" "Gemini CLI solutioning skill installed"
assert_file_exists "$HOME/.gemini/skills/solutioning/references/template.md" "Gemini CLI solutioning template installed"
assert_file_exists "$HOME/.gemini/skills/make-cards/SKILL.md" "Gemini CLI make-cards skill installed"
assert_file_exists "$HOME/.gemini/skills/make-cards/references/template.md" "Gemini CLI make-cards template installed"
assert_file_exists "$HOME/.gemini/skills/review/SKILL.md" "Gemini CLI review skill installed"
assert_file_exists "$HOME/.gemini/skills/review/references/template.md" "Gemini CLI review template installed"

assert_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/solutioning/SKILL.md")" "name: solutioning" "solutioning skill frontmatter name present"
assert_not_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/solutioning/SKILL.md")" "__MARS_BIN__" "solutioning skill renders __MARS_BIN__ placeholder"
assert_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/make-cards/SKILL.md")" "name: make-cards" "make-cards skill frontmatter name present"
assert_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/review/SKILL.md")" "name: review" "review skill frontmatter name present"
assert_not_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/review/SKILL.md")" "__MARS_BIN__" "review skill renders __MARS_BIN__ placeholder"
assert_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/review/references/template.md")" "GitHub PR Comment Template" "review template includes GitHub PR Comment Template"
assert_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/review/references/template.md")" "Inline Code Comment Template" "review template includes Inline Code Comment Template"
assert_not_contains "$(cat "$HOME/.gemini/config/plugins/mars/skills/review/references/template.md")" "Generated by MARS" "review template has no MARS watermark"

assert_contains "$(cat "$HOME/.claude/CLAUDE.md")" "# My Existing Claude Rules" "existing Claude rules preserved"
assert_eq "1" "$(grep -c '<!-- MARS_START -->' "$HOME/.claude/CLAUDE.md")" "idempotent install produces exactly 1 MARS block in CLAUDE.md"

# ---------------------------------------------------------
# 4. Antigravity SessionStart hook JSON contract verification
# ---------------------------------------------------------
HOOK_SCRIPT="$HOME/.gemini/config/plugins/mars/hooks/session_start.sh"

# 4a. Inside wallet-service -> injects systemMessage with MARS context
hook_in=$(printf '{"conversationId":"test-1","cwd":"%s","workspacePaths":["%s"]}' "$WS/wallet-service" "$WS/wallet-service" | "$HOOK_SCRIPT")
injected_msg=$(printf '%s' "$hook_in" | jq -r '.injectSteps[0].systemMessage.systemMessage // empty')
assert_contains "$injected_msg" "apollo" "SessionStart hook injects apollo project context"
assert_contains "$injected_msg" "apollo-api-design" "SessionStart hook injects convention folder skill"
assert_contains "$injected_msg" "POST /api/v1/tokens/verify" "SessionStart hook injects cross-service graph edge"

# 4b. Outside any MARS directory -> outputs {}
hook_out=$(printf '{"conversationId":"test-2","cwd":"%s","workspacePaths":["%s"]}' "$TEST_TMP_BASE" "$TEST_TMP_BASE" | "$HOOK_SCRIPT")
assert_eq "{}" "$(printf '%s' "$hook_out" | jq -c '.')" "SessionStart hook outputs {} outside MARS workspaces"

# 4c. Pure Bash MCP Server JSON-RPC 2.0 contract & strict workspace isolation verification
MCP_SCRIPT="$HOME/.gemini/config/plugins/mars/mcp_server.sh"
mcp_out=$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"rootUri":"file://%s"}}\n{"jsonrpc":"2.0","method":"notifications/initialized"}\n{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"mars_graph_deps","arguments":{"service":"wallet-service","dir":"%s","filter":"tokens","type":"http_call"}}}\n{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"mars_graph_query","arguments":{"keyword":"tokens verify","dir":"%s","type":"http_call","json":true}}}\n' "$WS/wallet-service" "$WS/wallet-service" "$WS/wallet-service" | "$MCP_SCRIPT")
assert_contains "$mcp_out" '"serverInfo":{"name":"mars"' "MCP initialize returns serverInfo"
assert_contains "$mcp_out" '"name":"mars_graph_impact"' "MCP tools/list exposes mars_graph_impact"
assert_contains "$mcp_out" 'POST /api/v1/tokens/verify' "MCP tools/call mars_graph_deps with filter returns graph edge"
assert_contains "$mcp_out" '"id":4' "MCP tools/call mars_graph_query with multi-token & type succeeds"

# 4d. MCP Server blocks queries from a non-MARS workspace (even if pointing dir at a MARS repo)
mcp_blocked=$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"rootUri":"file://%s"}}\n{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"mars_graph_deps","arguments":{"service":"wallet-service","dir":"%s"}}}\n' "$TEST_TMP_BASE" "$WS/wallet-service" | "$MCP_SCRIPT")
assert_contains "$mcp_blocked" 'Access denied' "MCP blocks cross-project access from non-MARS workspace"

# ---------------------------------------------------------
# 5. Status & Uninstall preserve existing user rules
# ---------------------------------------------------------
status_out=$("$MARS_BIN" agent status 2>&1)
assert_contains "$status_out" "Antigravity" "agent status lists Antigravity"
assert_contains "$status_out" "[installed]" "agent status shows installed"

"$MARS_BIN" agent uninstall --all >/dev/null 2>&1
assert_file_not_exists "$HOME/.gemini/config/plugins/mars" "Antigravity plugin removed on uninstall"
assert_file_not_exists "$HOME/.claude/skills/solutioning" "Claude solutioning skill removed on uninstall"
assert_file_not_exists "$HOME/.claude/skills/make-cards" "Claude make-cards skill removed on uninstall"
assert_file_not_exists "$HOME/.claude/skills/review" "Claude review skill removed on uninstall"
assert_file_not_exists "$HOME/.gemini/skills/solutioning" "Gemini CLI solutioning skill removed on uninstall"
assert_file_not_exists "$HOME/.gemini/skills/make-cards" "Gemini CLI make-cards skill removed on uninstall"
assert_file_not_exists "$HOME/.gemini/skills/review" "Gemini CLI review skill removed on uninstall"
assert_file_not_exists "$HOME/.cursor/rules/mars.mdc" "Cursor rule removed on uninstall"
assert_contains "$(cat "$HOME/.claude/CLAUDE.md")" "# My Existing Claude Rules" "uninstall keeps user's original CLAUDE.md content"
assert_not_contains "$(cat "$HOME/.claude/CLAUDE.md")" "<!-- MARS_START -->" "uninstall strips MARS marker block from CLAUDE.md"

finish_suite
