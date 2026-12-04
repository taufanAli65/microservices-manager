#!/usr/bin/env bash
# Suite 4: MARS PR Review CLI (`mars review`) & GitHub MCP Setup (`mars agent setup-github-mcp`)

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/test_helper.sh
source "$SCRIPT_DIR/test_helper.sh"

CURRENT_SUITE="PR Review & GitHub MCP Suite"
echo "=== Running ${CURRENT_SUITE} ==="

setup_isolated_env
trap teardown_isolated_env EXIT

WS="$TEST_TMP_BASE/workspaces/fintech"
mkdir -p "$WS"

create_git_repo_with_origin "$WS" "payment-service" "master"
create_git_repo_with_origin "$WS" "api-gateway" "main"
create_git_repo_with_origin "$WS" "apollo-convention" "main"

# Register workspace with MARS
(cd "$WS" && "$MARS_BIN" init -y --name Fintech >/dev/null 2>&1)

# ---------------------------------------------------------
# 1. Local git diff fallback (branch diff + lockfile stripping)
# ---------------------------------------------------------
git -C "$WS/payment-service" checkout -b feat/idempotency >/dev/null 2>&1
cat > "$WS/payment-service/handler.go" <<'EOF'
package main

func Charge() string {
    return "ok"
}
EOF
cat > "$WS/payment-service/package-lock.json" <<'EOF'
{"name": "noise-lockfile", "lockfileVersion": 3}
EOF
git -C "$WS/payment-service" add handler.go package-lock.json
git -C "$WS/payment-service" commit -m "add charge handler" >/dev/null 2>&1

# Ensure PATH without gh triggers local git_branch fallback cleanly
NO_GH_BIN="$TEST_TMP_BASE/bin_no_gh"
mkdir -p "$NO_GH_BIN"
for cmd in bash sh git jq awk sed tr grep head wc cp mv rm mkdir cat date uname dirname basename readlink mktemp chmod; do
    p=$(command -v "$cmd" 2>/dev/null || true)
    [ -n "$p" ] && ln -sf "$p" "$NO_GH_BIN/$cmd"
done

rev_local=$(cd "$WS/payment-service" && PATH="$NO_GH_BIN" "$MARS_BIN" review --json 2>&1)
assert_exit_zero $? "mars review --json exits 0 on local branch fallback (no gh)"
assert_eq "git_branch" "$(printf '%s' "$rev_local" | jq -r '.source')" "local review uses git_branch fallback"
assert_eq "payment-service" "$(printf '%s' "$rev_local" | jq -r '.service')" "local review detects active service payment-service"
assert_eq "master" "$(printf '%s' "$rev_local" | jq -r '.pr.base_branch')" "local review respects configured target branch master"
assert_contains "$rev_local" "handler.go" "local review diff includes changed code file"
assert_not_contains "$rev_local" "noise-lockfile" "local review strips noisy package-lock.json hunks from diff"

# Working tree fallback on api-gateway (no branch commits yet, only working tree change)
echo "# modified" >> "$WS/api-gateway/README.md"
rev_wt=$(cd "$WS/api-gateway" && PATH="$NO_GH_BIN" "$MARS_BIN" review --json 2>&1)
assert_exit_zero $? "mars review --json exits 0 on working tree fallback"
assert_eq "git_working_tree" "$(printf '%s' "$rev_wt" | jq -r '.source')" "falls back to git_working_tree when branch matches base"
assert_contains "$rev_wt" "# modified" "working tree diff captures uncommitted edits"

# --local forces working-tree diff against HEAD even when branch has commits ahead of base
echo "// uncommitted edit" >> "$WS/payment-service/handler.go"
rev_local_flag=$(cd "$WS/payment-service" && PATH="$NO_GH_BIN" "$MARS_BIN" review --local --json 2>&1)
assert_exit_zero $? "mars review --local --json exits 0 on feature branch with uncommitted edits"
assert_eq "git_working_tree" "$(printf '%s' "$rev_local_flag" | jq -r '.source')" "--local selects git_working_tree even when branch is ahead of base"
assert_contains "$rev_local_flag" "uncommitted edit" "--local diff captures uncommitted edits on feature branch"
git -C "$WS/payment-service" checkout -- handler.go >/dev/null 2>&1

# ---------------------------------------------------------
# 2. Mock gh CLI: PR number, service#pr, GitHub URL & strict MARS scope
# ---------------------------------------------------------
MOCK_BIN="$TEST_TMP_BASE/mock_bin"
mkdir -p "$MOCK_BIN"
cat > "$MOCK_BIN/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "auth" ] && [ "$2" = "token" ]; then
    echo "ghp_mock_auth_token_12345"
    exit 0
fi
if [ "$1" = "pr" ] && [ "$2" = "view" ]; then
    cat <<'JSON'
{
  "number": 42,
  "title": "Add idempotency key to charge endpoint",
  "author": {"login": "alice"},
  "state": "OPEN",
  "url": "https://github.com/acme/payment-service/pull/42",
  "baseRefName": "master",
  "headRefName": "feat/idempotency",
  "headRefOid": "deadbeef1234567890",
  "files": [{"path": "handler.go"}]
}
JSON
    exit 0
fi
if [ "$1" = "pr" ] && [ "$2" = "diff" ]; then
    cat <<'DIFF'
diff --git a/handler.go b/handler.go
--- a/handler.go
+++ b/handler.go
@@ -1,3 +1,4 @@
 package main
+func IdempotentCharge() {}
DIFF
    exit 0
fi
if [ "$1" = "api" ]; then
    echo "https://github.com/acme/payment-service/pull/42#pullrequestreview-999"
    exit 0
fi
exit 1
EOF
chmod +x "$MOCK_BIN/gh"

rev_gh=$(cd "$WS/payment-service" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review 42 --json 2>&1)
assert_exit_zero $? "mars review 42 --json exits 0 with gh CLI"
assert_eq "gh" "$(printf '%s' "$rev_gh" | jq -r '.source')" "review uses gh source when gh CLI succeeds"
assert_eq "42" "$(printf '%s' "$rev_gh" | jq -r '.pr.number')" "review captures PR number 42"
assert_eq "deadbeef1234567890" "$(printf '%s' "$rev_gh" | jq -r '.pr.head_sha')" "review captures PR head_sha"
assert_eq "acme/payment-service" "$(printf '%s' "$rev_gh" | jq -r '.pr.repo_slug')" "review captures PR repo_slug"
assert_eq "[[1,4]]" "$(printf '%s' "$rev_gh" | jq -c '.diff_line_ranges["handler.go"]')" "review maps valid RIGHT-side diff line ranges"
assert_contains "$rev_gh" "IdempotentCharge" "review captures gh pr diff payload"

# Test mars review post (inline comment validation, out-of-diff fallback, anti-APPROVE guard)
POST_PAYLOAD="$TEST_TMP_BASE/review_payload.json"
cat > "$POST_PAYLOAD" <<'EOF'
{
  "event": "COMMENT",
  "body": "## PR Review Summary\nLooks close.",
  "comments": [
    {"path": "handler.go", "line": 2, "body": "**[Warning]** Missing error return"},
    {"path": "handler.go", "line": 99, "body": "Out of diff line note"},
    {"path": "handler.go", "line": "N/A", "body": "Non-numeric line note"}
  ]
}
EOF
post_dry=$(cd "$WS/payment-service" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review post 42 --payload "$POST_PAYLOAD" --dry-run 2>&1)
assert_exit_zero $? "mars review post --dry-run exits 0"
assert_eq "COMMENT" "$(printf '%s' "$post_dry" | jq -r '.event')" "post payload uses COMMENT event"
assert_eq "deadbeef1234567890" "$(printf '%s' "$post_dry" | jq -r '.commit_id')" "post payload includes head_sha commit_id"
assert_eq "1" "$(printf '%s' "$post_dry" | jq '.comments | length')" "post keeps only valid in-diff inline comments"
assert_eq "2" "$(printf '%s' "$post_dry" | jq '.comments[0].line')" "valid inline comment keeps exact line number 2"
assert_eq "RIGHT" "$(printf '%s' "$post_dry" | jq -r '.comments[0].side')" "valid inline comment defaults to RIGHT side"
assert_contains "$(printf '%s' "$post_dry" | jq -r '.body')" "Out of diff line note" "out-of-diff comment moved safely into summary body"
assert_contains "$(printf '%s' "$post_dry" | jq -r '.body')" "Non-numeric line note" "non-numeric line comment handled gracefully without jq crash"

post_live=$(cd "$WS/payment-service" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review post 42 --payload "$POST_PAYLOAD" 2>&1)
assert_exit_zero $? "mars review post submits atomic review via gh api"
assert_contains "$post_live" "pullrequestreview-999" "mars review post returns GitHub review URL"

APPROVE_PAYLOAD="$TEST_TMP_BASE/approve_payload.json"
cat > "$APPROVE_PAYLOAD" <<'EOF'
{"event": "APPROVE", "body": "LGTM"}
EOF
(cd "$WS/payment-service" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review post 42 --payload "$APPROVE_PAYLOAD" --dry-run >/dev/null 2>&1)
assert_exit_nonzero $? "mars review post strictly rejects APPROVE event"

rev_sibling=$(cd "$WS" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review "payment-service#42" --json 2>&1)
assert_exit_zero $? "mars review payment-service#42 works from project root"
assert_eq "payment-service" "$(printf '%s' "$rev_sibling" | jq -r '.service')" "service#pr syntax resolves sibling service"

rev_url=$(cd "$WS" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review "https://github.com/acme/payment-service/pull/42" --json 2>&1)
assert_exit_zero $? "mars review <github-pr-url> works for registered MARS service"
assert_eq "payment-service" "$(printf '%s' "$rev_url" | jq -r '.service')" "PR URL maps to registered payment-service"

rev_conv_url=$(cd "$WS" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review "https://github.com/acme/apollo-convention/pull/42" --json 2>&1)
assert_exit_zero $? "mars review <github-pr-url> also works when repo doubles as convention_dir"
assert_eq "apollo-convention" "$(printf '%s' "$rev_conv_url" | jq -r '.service')" "PR URL maps to registered convention_dir repo"

# Strict MARS scope: reject unregistered repo URL & unregistered service name
(cd "$WS" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review "https://github.com/acme/unrelated-repo/pull/99" --json >/dev/null 2>&1)
assert_exit_nonzero $? "mars review rejects PR URL for repo not registered in active MARS project"

(cd "$WS" && PATH="$MOCK_BIN:$PATH" "$MARS_BIN" review "unknown-service#99" --json >/dev/null 2>&1)
assert_exit_nonzero $? "mars review rejects unregistered service name"

# ---------------------------------------------------------
# 3. mars agent setup-github-mcp (atomic merge, redaction, chmod 600)
# ---------------------------------------------------------
MCP_CFG="$HOME/.gemini/config/mcp_config.json"
mkdir -p "$(dirname "$MCP_CFG")"
cat > "$MCP_CFG" <<'EOF'
{
  "mcpServers": {
    "existing-server": {
      "url": "https://example.local/mcp"
    }
  }
}
EOF

dry_out=$("$MARS_BIN" agent setup-github-mcp --token "ghp_super_secret_999" --config "$MCP_CFG" --dry-run 2>&1)
assert_exit_zero $? "setup-github-mcp --dry-run exits 0"
assert_not_contains "$dry_out" "ghp_super_secret_999" "setup-github-mcp --dry-run redacts token"
assert_contains "$dry_out" "https://api.githubcopilot.com/mcp/" "setup-github-mcp defaults to remote Streamable HTTP URL"
assert_contains "$dry_out" "existing-server" "setup-github-mcp --dry-run preserves existing servers"

setup_out=$("$MARS_BIN" agent setup-github-mcp --mode remote --token "ghp_real_token_abc" --config "$MCP_CFG" 2>&1)
assert_exit_zero $? "setup-github-mcp --mode remote exits 0"
assert_not_contains "$setup_out" "ghp_real_token_abc" "setup-github-mcp never echoes raw token to stdout"
assert_eq "https://example.local/mcp" "$(jq -r '.mcpServers["existing-server"].url' "$MCP_CFG")" "existing MCP server preserved after merge"
assert_eq "https://api.githubcopilot.com/mcp/" "$(jq -r '.mcpServers.github.url' "$MCP_CFG")" "GitHub MCP remote URL written cleanly"
assert_eq "Bearer ghp_real_token_abc" "$(jq -r '.mcpServers.github.headers.Authorization' "$MCP_CFG")" "GitHub MCP Bearer header configured"

perm=$(stat -f "%Lp" "$MCP_CFG" 2>/dev/null || stat -c "%a" "$MCP_CFG" 2>/dev/null || echo "")
assert_eq "600" "$perm" "mcp_config.json file permissions hardened to 600"

setup_stdio=$("$MARS_BIN" agent setup-github-mcp --mode stdio --token "ghp_stdio_token_xyz" --config "$MCP_CFG" 2>&1)
assert_exit_zero $? "setup-github-mcp --mode stdio exits 0"
assert_eq "github-mcp-server" "$(jq -r '.mcpServers.github.command' "$MCP_CFG")" "stdio mode sets github-mcp-server command"
assert_eq "stdio" "$(jq -r '.mcpServers.github.args[0]' "$MCP_CFG")" "stdio mode sets stdio arg"
assert_eq "https://example.local/mcp" "$(jq -r '.mcpServers["existing-server"].url' "$MCP_CFG")" "existing MCP server still preserved after stdio update"

finish_suite
