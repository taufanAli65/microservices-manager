#!/usr/bin/env bash
# Suite 4: Nested workspaces (domain/repo), config persistence, domain filters, safe sync & scoped switch

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/test_helper.sh
source "$SCRIPT_DIR/test_helper.sh"

CURRENT_SUITE="Nested Workspace & Safe Sync Suite"
echo "=== Running ${CURRENT_SUITE} ==="

setup_isolated_env
trap teardown_isolated_env EXIT

push_upstream_commit() {
    local repo="$1" branch="$2" file="$3"
    local tmp="$TEST_TMP_BASE/push_${repo}_${file}"
    git clone -q "$TEST_TMP_BASE/remotes/${repo}.git" "$tmp" >/dev/null 2>&1
    git -C "$tmp" config user.email "ci@mars.local"
    git -C "$tmp" config user.name "CI"
    git -C "$tmp" checkout -q "$branch" >/dev/null 2>&1
    echo "$file" > "$tmp/$file"
    git -C "$tmp" add "$file" && git -C "$tmp" commit -q -m "upstream $file" >/dev/null 2>&1
    git -C "$tmp" push -q origin "$branch" >/dev/null 2>&1
}

# ---------------------------------------------------------
# 1. Nested discovery: domain/repo, flat repo, worktree, nested repo inside a repo
# ---------------------------------------------------------
WS="$TEST_TMP_BASE/workspaces/nested"
mkdir -p "$WS/domA" "$WS/domB/docs"
create_git_repo_with_origin "$WS/domA" "svc-1" "main"
create_git_repo_with_origin "$WS/domA" "web-1" "main"
echo '{}' > "$WS/domA/web-1/angular.json"
create_git_repo_with_origin "$WS/domB" "svc-2" "master"
echo '<project/>' > "$WS/domB/svc-2/pom.xml"
create_git_repo_with_origin "$WS/domB" "svc-4" "main"
create_git_repo_with_origin "$WS" "svc-3" "main"
git init -q "$WS/svc-3/vendor-lib" >/dev/null 2>&1
git -C "$WS/domA/svc-1" branch feature-wt >/dev/null 2>&1
mkdir -p "$WS/domA/svc-1-wt"
git -C "$WS/domA/svc-1" worktree add -q "$WS/domA/svc-1-wt/feature" feature-wt >/dev/null 2>&1
git -C "$WS/domA/svc-1" commit -q --allow-empty -m "keep tree clean" >/dev/null 2>&1
git -C "$WS/domA/svc-1" push -q origin main >/dev/null 2>&1

out=$(cd "$WS" && "$MARS_BIN" init -y --name Nested 2>&1)
assert_exit_zero $? "init on nested workspace exits 0"
CFG="$MARS_HOME/config.json"
assert_eq "5" "$(jq '.projects.Nested.repos | length' "$CFG")" "init registers 5 repos (no worktree, no nested repo)"
assert_eq "domA/svc-1" "$(jq -r '.projects.Nested.repos["svc-1"].path' "$CFG")" "svc-1 path is domain-relative"
assert_eq "domA" "$(jq -r '.projects.Nested.repos["svc-1"].domain' "$CFG")" "svc-1 domain = domA"
assert_eq "" "$(jq -r '.projects.Nested.repos["svc-3"].domain' "$CFG")" "flat svc-3 has empty domain"
assert_eq "svc-3" "$(jq -r '.projects.Nested.repos["svc-3"].path' "$CFG")" "flat svc-3 path = name"
assert_eq "angular" "$(jq -r '.projects.Nested.repos["web-1"].stack' "$CFG")" "web-1 stack detected as angular"
assert_eq "maven" "$(jq -r '.projects.Nested.repos["svc-2"].stack' "$CFG")" "svc-2 stack detected as maven"

IOS_FIX="$TEST_TMP_BASE/ios-fixture"
mkdir -p "$IOS_FIX/app.xcworkspace" "$IOS_FIX/app.xcodeproj"
assert_eq "ios" "$(source "$TEST_ROOT_DIR/lib/commands/init.sh"; detect_repo_stack "$IOS_FIX")" "repo with xcodeproj but no Package.swift detected as ios"
assert_eq "master" "$(jq -r '.projects.Nested.repos["svc-2"].branch' "$CFG")" "svc-2 default branch master"
assert_eq "null" "$(jq -r '.projects.Nested.repos["vendor-lib"]' "$CFG")" "repo nested inside a repo is not registered"
assert_eq "null" "$(jq -r '.projects.Nested.repos["feature"]' "$CFG")" "linked worktree is not registered"
assert_contains "$out" "domA/svc-1-wt/feature" "init reports the skipped worktree"

# Duplicate repo names abort
DUP="$TEST_TMP_BASE/workspaces/dup"
mkdir -p "$DUP/a" "$DUP/b"
git init -q "$DUP/a/svc-x" >/dev/null 2>&1
git init -q "$DUP/b/svc-x" >/dev/null 2>&1
out=$(cd "$DUP" && "$MARS_BIN" init -y --name Dup 2>&1)
assert_exit_nonzero $? "init aborts on duplicate repo names"
assert_contains "$out" "svc-x" "duplicate error names the repo"
assert_eq "null" "$(jq -r '.projects.Dup' "$CFG")" "duplicate project is not saved"

# ---------------------------------------------------------
# 2. config set + persistence across rescan / re-init
# ---------------------------------------------------------
out=$(cd "$WS" && "$MARS_BIN" config set ignore '["*-test"]' 2>&1)
assert_exit_zero $? "config set ignore exits 0"
out=$(cd "$WS" && "$MARS_BIN" config set url_rules '{"internal_domain":"example.com"}' 2>&1)
out=$(cd "$WS" && "$MARS_BIN" config repo-branch svc-4 develop 2>&1)
out=$(cd "$WS" && "$MARS_BIN" config rescan 2>&1)
assert_exit_zero $? "config rescan exits 0"
assert_eq '["*-test"]' "$(jq -c '.projects.Nested.ignore' "$CFG")" "ignore survives rescan"
assert_eq "example.com" "$(jq -r '.projects.Nested.url_rules.internal_domain' "$CFG")" "url_rules survives rescan"
assert_eq "develop" "$(jq -r '.projects.Nested.repos["svc-4"].branch_override' "$CFG")" "branch_override survives rescan"
out=$(cd "$WS" && "$MARS_BIN" init -y --name Nested 2>&1)
assert_eq "example.com" "$(jq -r '.projects.Nested.url_rules.internal_domain' "$CFG")" "url_rules survives re-init"
assert_eq "develop" "$(jq -r '.projects.Nested.repos["svc-4"].branch_override' "$CFG")" "branch_override survives re-init"
out=$(cd "$WS" && "$MARS_BIN" config repo-branch svc-4 auto 2>&1)

out=$(cd "$WS" && "$MARS_BIN" config set bogus '1' 2>&1)
assert_exit_nonzero $? "config set rejects unknown key"
out=$(cd "$WS" && "$MARS_BIN" config set sync '{bad' 2>&1)
assert_exit_nonzero $? "config set rejects invalid JSON"
out=$(cd "$WS" && "$MARS_BIN" config show 2>&1)
assert_contains "$out" "url_rules" "config show prints project keys"
assert_contains "$out" "[domA/svc-1]" "config show prints nested repo path"

# Domain mapping mismatch warnings (only when domain_source is configured)
printf 'domA\tsvc-1\ndomB\tweb-1\ndomA\tghost\n' > "$WS/map.tsv"
out=$(cd "$WS" && "$MARS_BIN" config set domain_source '"map.tsv"' 2>&1)
out=$(cd "$WS" && "$MARS_BIN" config rescan 2>&1)
assert_contains "$out" "web-1" "mismatch warning for repo in a different domain"
assert_contains "$out" "ghost" "warning for mapped repo missing from workspace"
assert_contains "$out" "svc-2" "warning for repo missing from mapping"

# ---------------------------------------------------------
# 3. Context detection & domain filter
# ---------------------------------------------------------
mkdir -p "$WS/domA/svc-1/src/deep"
out=$("$MARS_BIN" agent context --dir "$WS/domA/svc-1/src/deep" --format json 2>&1)
assert_eq "svc-1" "$(printf '%s' "$out" | jq -r '.current_repo')" "nested subdir resolves to svc-1"
out=$("$MARS_BIN" agent context --dir "$WS/domA/svc-1-wt/feature" --format json 2>&1)
assert_eq "" "$(printf '%s' "$out" | jq -r '.current_repo // ""')" "unregistered worktree does not match svc-1 by prefix"

out=$(cd "$WS" && "$MARS_BIN" list --domain domA 2>&1)
assert_contains "$out" "svc-1" "list --domain domA shows svc-1"
assert_contains "$out" "web-1" "list --domain domA shows web-1"
assert_not_contains "$out" "svc-2" "list --domain domA hides svc-2"
assert_contains "$out" "[domA]" "list groups by domain"

# ---------------------------------------------------------
# 4. Safe sync: ff-able, dirty, detached, diverged, no upstream, -b mismatch
# ---------------------------------------------------------
push_upstream_commit "svc-1" "main" "up1.txt"
git -C "$TEST_TMP_BASE/push_svc-1_up1.txt" checkout -q -b feature/new-thing >/dev/null 2>&1
git -C "$TEST_TMP_BASE/push_svc-1_up1.txt" push -q origin feature/new-thing >/dev/null 2>&1

push_upstream_commit "web-1" "main" "up2.txt"
echo "local edit" >> "$WS/domA/web-1/README.md"

push_upstream_commit "svc-2" "master" "up3.txt"
git -C "$WS/domB/svc-2" checkout -q --detach >/dev/null 2>&1

push_upstream_commit "svc-3" "main" "up4.txt"
echo "local" > "$WS/svc-3/local.txt"
git -C "$WS/svc-3" add local.txt && git -C "$WS/svc-3" commit -q -m "local diverge" >/dev/null 2>&1
SVC3_HEAD_BEFORE=$(git -C "$WS/svc-3" rev-parse HEAD)

git -C "$WS/domB/svc-4" checkout -q -b local-only >/dev/null 2>&1

out=$(cd "$WS" && "$MARS_BIN" config set sync "{\"jobs\":2,\"report_dir\":\".pull-reports\",\"insight_cmd\":\"cat > '$TEST_TMP_BASE/insight-input'; echo INSIGHT-OK\"}" 2>&1)
out=$(cd "$WS" && "$MARS_BIN" sync 2>&1)
assert_exit_zero $? "sync exits 0 when nothing errors"
assert_file_exists "$WS/domA/svc-1/up1.txt" "ff-able svc-1 fast-forwarded"
assert_file_not_exists "$WS/domA/web-1/up2.txt" "dirty web-1 not updated"
assert_contains "$(cat "$WS/domA/web-1/README.md")" "local edit" "dirty web-1 keeps local edit"
assert_file_not_exists "$WS/domB/svc-2/up3.txt" "detached svc-2 not updated"
assert_eq "$SVC3_HEAD_BEFORE" "$(git -C "$WS/svc-3" rev-parse HEAD)" "diverged svc-3 HEAD unchanged (no merge commit)"
assert_contains "$out" "updated" "summary lists updated"
assert_contains "$out" "detached HEAD" "summary explains detached skip"
assert_contains "$out" "cannot fast-forward" "summary explains diverged skip"
assert_contains "$out" "no upstream" "summary explains no-upstream skip"
assert_contains "$out" "dirty (main)" "summary explains dirty skip"

REPORT=$(ls "$WS/.pull-reports"/*.md 2>/dev/null | head -1)
assert_file_exists "${REPORT:-$WS/.pull-reports/missing.md}" "report written to configured report_dir"
assert_contains "$(cat "${REPORT:-/dev/null}")" "feature/new-thing" "report lists new remote branch"
assert_contains "$(cat "${REPORT:-/dev/null}")" "INSIGHT-OK" "insight output appended when something is new"
assert_file_exists "$TEST_TMP_BASE/insight-input" "insight command received the report on stdin"

rm -f "$TEST_TMP_BASE/insight-input"
out=$(cd "$WS" && "$MARS_BIN" sync -r svc-1 2>&1)
assert_file_not_exists "$TEST_TMP_BASE/insight-input" "insight skipped when nothing is new"

out=$(cd "$WS" && "$MARS_BIN" sync -r svc-1 -b develop 2>&1)
assert_contains "$out" "on main, not develop" "-b mismatch skips with reason"

out=$(cd "$WS" && "$MARS_BIN" sync -r nope 2>&1)
assert_exit_nonzero $? "sync -r unknown repo exits non-zero"

out=$(cd "$WS" && "$MARS_BIN" sync insight 2>&1)
assert_exit_zero $? "sync insight reruns on latest report"

# ---------------------------------------------------------
# 5. Scoped switch: requires scope, never creates branches, skips dirty
# ---------------------------------------------------------
out=$(cd "$WS" && "$MARS_BIN" switch -b main 2>&1)
assert_exit_nonzero $? "switch without scope exits non-zero"

out=$(cd "$WS" && "$MARS_BIN" switch --domain domA -b does-not-exist 2>&1)
assert_contains "$out" "missing" "switch reports missing branch"
if git -C "$WS/domA/svc-1" show-ref --verify --quiet refs/heads/does-not-exist; then
    assert_eq "absent" "present" "switch never creates a branch"
else
    assert_eq "absent" "absent" "switch never creates a branch"
fi

git -C "$WS/domA/svc-1" checkout -q -b scratch >/dev/null 2>&1
out=$(cd "$WS" && "$MARS_BIN" switch --domain domA -b feature/new-thing 2>&1)
assert_eq "feature/new-thing" "$(git -C "$WS/domA/svc-1" branch --show-current)" "switch creates tracking branch from origin"
assert_eq "main" "$(git -C "$WS/domA/web-1" branch --show-current)" "dirty web-1 stays on its branch"
assert_contains "$out" "uncommitted changes" "switch explains dirty skip"

out=$(cd "$WS" && "$MARS_BIN" switch --all -b main 2>&1)
assert_exit_zero $? "switch --all is accepted as explicit scope"

# MCP isolation accepts workspaces opened at the project root or at a domain folder
"$MARS_BIN" agent install --antigravity >/dev/null 2>&1
MCP_SCRIPT="$HOME/.gemini/config/plugins/mars/mcp_server.sh"
for ws_dir in "$WS" "$WS/domA"; do
    mcp_out=$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"workspaceFolders":[{"uri":"file://%s"}]}}\n{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"mars_graph_deps","arguments":{"service":"svc-1","dir":"%s"}}}\n' "$ws_dir" "$WS/domA/svc-1" | "$MCP_SCRIPT")
    assert_contains "$mcp_out" '"id":2' "MCP answers tool call from workspace ${ws_dir#$WS}/"
    assert_not_contains "$mcp_out" 'Access denied' "MCP allows workspace ${ws_dir#$WS}/ (root/domain)"
done
mcp_out=$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"workspaceFolders":[{"uri":"file://%s"}]}}\n{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"mars_graph_deps","arguments":{"service":"svc-1","dir":"%s"}}}\n' "$TEST_TMP_BASE" "$WS/domA/svc-1" | "$MCP_SCRIPT")
assert_contains "$mcp_out" 'Access denied' "MCP still blocks a non-MARS workspace"

finish_suite
