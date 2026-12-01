#!/usr/bin/env bash
# Suite 1: Legacy Config Migration, JSON Config CRUD, Auto-Detect Branches, Sync/Switch, & Legacy CLI Compatibility

set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/test_helper.sh
source "$SCRIPT_DIR/test_helper.sh"

CURRENT_SUITE="Config & Branch Suite"
echo "=== Running ${CURRENT_SUITE} ==="

setup_isolated_env
trap teardown_isolated_env EXIT

# ---------------------------------------------------------
# 1. Legacy v1 ~/.mars_config auto-migration
# ---------------------------------------------------------
LEGACY_WS="$TEST_TMP_BASE/workspaces/legacy_proj"
mkdir -p "$LEGACY_WS"
create_git_repo_with_origin "$LEGACY_WS" "svc-main" "main"
create_git_repo_with_origin "$LEGACY_WS" "svc-master" "master"

cat > "$MARS_LEGACY_CONFIG_FILE" <<EOF
LANG=id
PROJECT|LegacyProj|$LEGACY_WS|svc-main svc-master
EOF

out=$("$MARS_BIN" -i 2>&1)
assert_file_exists "$MARS_HOME/config.json" "migrated config.json created"
assert_file_exists "${MARS_LEGACY_CONFIG_FILE}.bak" "legacy backup created"
assert_eq "id" "$(jq -r '.lang' "$MARS_HOME/config.json")" "legacy LANG=id migrated"
assert_eq "main" "$(jq -r '.projects.LegacyProj.repos["svc-main"].branch' "$MARS_HOME/config.json")" "legacy svc-main detected branch=main"
assert_eq "master" "$(jq -r '.projects.LegacyProj.repos["svc-master"].branch' "$MARS_HOME/config.json")" "legacy svc-master detected branch=master"
assert_contains "$out" "LegacyProj" "mars -i displays migrated project"

# Test -lang switch back to en
out=$("$MARS_BIN" -lang en 2>&1)
assert_eq "en" "$(jq -r '.lang' "$MARS_HOME/config.json")" "mars -lang en updates config.json"

# ---------------------------------------------------------
# 2. mars init auto-detecting mixed branches & apollo-convention
# ---------------------------------------------------------
APOLLO_WS="$TEST_TMP_BASE/workspaces/apollo"
mkdir -p "$APOLLO_WS"
create_git_repo_with_origin "$APOLLO_WS" "api-gateway" "main"
create_git_repo_with_origin "$APOLLO_WS" "payment-service" "master"
create_git_repo_with_origin "$APOLLO_WS" "apollo-convention" "main"

out=$(cd "$APOLLO_WS" && "$MARS_BIN" init -y --name Apollo 2>&1)
assert_exit_zero $? "mars init -y exits 0"
assert_eq "auto" "$(jq -r '.projects.Apollo.branch_mode' "$MARS_HOME/config.json")" "Apollo branch_mode defaults to auto"
assert_eq "apollo-convention" "$(jq -r '.projects.Apollo.convention_dir' "$MARS_HOME/config.json")" "Apollo auto-detected apollo-convention"
assert_eq "main" "$(jq -r '.projects.Apollo.repos["api-gateway"].branch' "$MARS_HOME/config.json")" "api-gateway branch auto-detected as main"
assert_eq "master" "$(jq -r '.projects.Apollo.repos["payment-service"].branch' "$MARS_HOME/config.json")" "payment-service branch auto-detected as master"

# ---------------------------------------------------------
# 3. Symlink invocation + legacy -l flags
# ---------------------------------------------------------
SYMLINK_BIN="$TEST_TMP_BASE/mars"
ln -s "$MARS_BIN" "$SYMLINK_BIN"
out=$("$SYMLINK_BIN" -l -i Apollo -r payment-service 2>&1)
assert_exit_zero $? "symlinked mars -l -i Apollo -r payment-service exits 0"
assert_contains "$out" "payment-service" "list shows filtered repo"
assert_contains "$out" "sync: master" "list shows resolved sync branch master"
assert_not_contains "$out" "api-gateway" "list excludes unfiltered repo"

# ---------------------------------------------------------
# 4. Batch sync (-a) respects auto-detected main & master branches
# ---------------------------------------------------------
# Push new commits to remote origin for both repos (main & master)
TMP_PUSH_MAIN="$TEST_TMP_BASE/push_main"
git clone "$TEST_TMP_BASE/remotes/api-gateway.git" "$TMP_PUSH_MAIN" >/dev/null 2>&1
git -C "$TMP_PUSH_MAIN" config user.email "ci@mars.local"
git -C "$TMP_PUSH_MAIN" config user.name "CI"
echo "v2-main" > "$TMP_PUSH_MAIN/v2.txt"
git -C "$TMP_PUSH_MAIN" add v2.txt && git -C "$TMP_PUSH_MAIN" commit -m "upstream main" >/dev/null 2>&1
git -C "$TMP_PUSH_MAIN" push origin main >/dev/null 2>&1

TMP_PUSH_MASTER="$TEST_TMP_BASE/push_master"
git clone "$TEST_TMP_BASE/remotes/payment-service.git" "$TMP_PUSH_MASTER" >/dev/null 2>&1
git -C "$TMP_PUSH_MASTER" config user.email "ci@mars.local"
git -C "$TMP_PUSH_MASTER" config user.name "CI"
echo "v2-master" > "$TMP_PUSH_MASTER/v2.txt"
git -C "$TMP_PUSH_MASTER" add v2.txt && git -C "$TMP_PUSH_MASTER" commit -m "upstream master" >/dev/null 2>&1
git -C "$TMP_PUSH_MASTER" push origin master >/dev/null 2>&1

out=$(cd "$APOLLO_WS" && "$MARS_BIN" -a 2>&1)
assert_exit_zero $? "mars -a succeeds across mixed main & master repos"
assert_file_exists "$APOLLO_WS/api-gateway/v2.txt" "api-gateway pulled new commit from origin/main"
assert_file_exists "$APOLLO_WS/payment-service/v2.txt" "payment-service pulled new commit from origin/master"

# ---------------------------------------------------------
# 5. Project fixed branch config & per-repo branch override & switch (-s)
# ---------------------------------------------------------
# Create a 'develop' branch on api-gateway & payment-service
git -C "$APOLLO_WS/api-gateway" checkout -b develop >/dev/null 2>&1
git -C "$APOLLO_WS/payment-service" checkout -b develop >/dev/null 2>&1

out=$(cd "$APOLLO_WS" && "$MARS_BIN" config branch master 2>&1)
assert_eq "fixed" "$(jq -r '.projects.Apollo.branch_mode' "$MARS_HOME/config.json")" "mars config branch master sets fixed mode"
assert_eq "master" "$(jq -r '.projects.Apollo.default_branch' "$MARS_HOME/config.json")" "mars config branch master sets default_branch=master"

out=$(cd "$APOLLO_WS" && "$MARS_BIN" config repo-branch api-gateway main 2>&1)
assert_eq "main" "$(jq -r '.projects.Apollo.repos["api-gateway"].branch_override' "$MARS_HOME/config.json")" "repo-branch sets branch_override=main for api-gateway"

# mars -s without -b uses resolved default branch (main for api-gateway via override, master for payment-service via fixed)
out=$(cd "$APOLLO_WS" && "$MARS_BIN" -s -r api-gateway 2>&1)
assert_eq "main" "$(git -C "$APOLLO_WS/api-gateway" rev-parse --abbrev-ref HEAD)" "mars -s uses repo override main for api-gateway"

out=$(cd "$APOLLO_WS" && "$MARS_BIN" -s -r payment-service 2>&1)
assert_eq "master" "$(git -C "$APOLLO_WS/payment-service" rev-parse --abbrev-ref HEAD)" "mars -s uses fixed branch master for payment-service"

# Reset to auto
out=$(cd "$APOLLO_WS" && "$MARS_BIN" config branch auto 2>&1)
assert_eq "auto" "$(jq -r '.projects.Apollo.branch_mode' "$MARS_HOME/config.json")" "mars config branch auto restores auto mode"

# Delete project
out=$("$MARS_BIN" -d LegacyProj -y 2>&1)
assert_exit_zero $? "mars -d LegacyProj -y exits 0"
assert_eq "null" "$(jq -r '.projects.LegacyProj' "$MARS_HOME/config.json")" "LegacyProj removed from config.json"

finish_suite
