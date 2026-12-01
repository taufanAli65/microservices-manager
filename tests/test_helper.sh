#!/usr/bin/env bash
# MARS Test Suite Helper (Pure Bash, isolated HOME & MARS_HOME)

set -u

TEST_ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MARS_BIN="$TEST_ROOT_DIR/manager.sh"

TESTS_PASSED=0
TESTS_FAILED=0
CURRENT_SUITE=""

setup_isolated_env() {
    TEST_TMP_BASE="$(mktemp -d "${TMPDIR:-/tmp}/mars-test.XXXXXX")"
    export HOME="$TEST_TMP_BASE/home"
    export MARS_HOME="$TEST_TMP_BASE/mars_home"
    export MARS_LEGACY_CONFIG_FILE="$HOME/.mars_config"
    export NO_COLOR=1
    mkdir -p "$HOME" "$MARS_HOME" "$TEST_TMP_BASE/workspaces"
}

teardown_isolated_env() {
    if [ -n "${TEST_TMP_BASE:-}" ] && [ -d "$TEST_TMP_BASE" ]; then
        rm -rf "$TEST_TMP_BASE"
    fi
}

assert_eq() {
    local expected="$1"
    local actual="$2"
    local msg="${3:-values should be equal}"
    if [ "$expected" = "$actual" ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo "  [PASS] $msg"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo "  [FAIL] $msg"
        echo "         expected: '$expected'"
        echo "         actual  : '$actual'"
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="${3:-output should contain substring}"
    if printf '%s' "$haystack" | grep -F -q "$needle"; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo "  [PASS] $msg"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo "  [FAIL] $msg"
        echo "         missing : '$needle'"
        echo "         in      : $(printf '%s' "$haystack" | head -n 10)"
    fi
}

assert_not_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="${3:-output should not contain substring}"
    if ! printf '%s' "$haystack" | grep -F -q "$needle"; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo "  [PASS] $msg"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo "  [FAIL] $msg"
        echo "         unexpected: '$needle'"
    fi
}

assert_file_exists() {
    local path="$1"
    local msg="${2:-file should exist: $path}"
    if [ -e "$path" ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo "  [PASS] $msg"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo "  [FAIL] $msg (not found: $path)"
    fi
}

assert_file_not_exists() {
    local path="$1"
    local msg="${2:-file should not exist: $path}"
    if [ ! -e "$path" ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo "  [PASS] $msg"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo "  [FAIL] $msg (still exists: $path)"
    fi
}

assert_exit_zero() {
    local code="$1"
    local msg="${2:-command should exit 0}"
    assert_eq "0" "$code" "$msg"
}

assert_exit_nonzero() {
    local code="$1"
    local msg="${2:-command should exit non-zero}"
    if [ "$code" -ne 0 ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo "  [PASS] $msg (exit=$code)"
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo "  [FAIL] $msg (expected non-zero, got 0)"
    fi
}

# Create a local bare remote + cloned repo on a specified default branch (no network needed)
create_git_repo_with_origin() {
    local workspace_dir="$1"
    local repo_name="$2"
    local default_branch="$3"
    local remotes_dir="$TEST_TMP_BASE/remotes"
    mkdir -p "$remotes_dir"

    local bare_dir="$remotes_dir/${repo_name}.git"
    local clone_dir="$workspace_dir/$repo_name"

    git init --bare "$bare_dir" >/dev/null 2>&1
    git --git-dir="$bare_dir" symbolic-ref HEAD "refs/heads/${default_branch}"

    git init "$clone_dir" >/dev/null 2>&1
    git -C "$clone_dir" config user.email "test@mars.local"
    git -C "$clone_dir" config user.name "MARS Test"
    git -C "$clone_dir" checkout -b "$default_branch" >/dev/null 2>&1
    echo "# ${repo_name}" > "$clone_dir/README.md"
    git -C "$clone_dir" add README.md
    git -C "$clone_dir" commit -m "init ${repo_name}" >/dev/null 2>&1
    git -C "$clone_dir" remote add origin "$bare_dir"
    git -C "$clone_dir" push -u origin "$default_branch" >/dev/null 2>&1
    git -C "$clone_dir" remote set-head origin "$default_branch" >/dev/null 2>&1
}

finish_suite() {
    echo "=== ${CURRENT_SUITE}: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed ==="
    if [ "$TESTS_FAILED" -gt 0 ]; then
        return 1
    fi
    return 0
}
