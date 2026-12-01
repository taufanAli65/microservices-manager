#!/usr/bin/env bash
# MARS Git & Branch Detection Core

# Detect default branch for a git repo:
# 1. origin/HEAD symbolic-ref
# 2. remote tracking refs: origin/main, origin/master
# 3. local branches: main, master
# 4. current HEAD branch
# 5. fallback: main
detect_repo_default_branch() {
    local repo_path="$1"
    local ref=""

    if [ ! -d "$repo_path/.git" ] && [ ! -f "$repo_path/.git" ]; then
        echo "main"
        return 0
    fi

    # 1. Remote HEAD symbolic ref
    ref=$(git -C "$repo_path" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
    if [ -n "$ref" ]; then
        echo "${ref#origin/}"
        return 0
    fi

    # 2. Remote refs main / master
    if git -C "$repo_path" show-ref --verify --quiet refs/remotes/origin/main 2>/dev/null; then
        echo "main"
        return 0
    fi
    if git -C "$repo_path" show-ref --verify --quiet refs/remotes/origin/master 2>/dev/null; then
        echo "master"
        return 0
    fi

    # 3. Local branches main / master
    if git -C "$repo_path" show-ref --verify --quiet refs/heads/main 2>/dev/null; then
        echo "main"
        return 0
    fi
    if git -C "$repo_path" show-ref --verify --quiet refs/heads/master 2>/dev/null; then
        echo "master"
        return 0
    fi

    # 4. Current branch
    ref=$(git -C "$repo_path" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
    if [ -n "$ref" ] && [ "$ref" != "HEAD" ]; then
        echo "$ref"
        return 0
    fi

    echo "main"
}

git_current_branch() {
    local repo_path="$1"
    git -C "$repo_path" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown"
}

git_is_dirty() {
    local repo_path="$1"
    [ -n "$(git -C "$repo_path" status --porcelain 2>/dev/null)" ]
}

git_has_remote() {
    local repo_path="$1"
    local remote="${2:-origin}"
    git -C "$repo_path" remote get-url "$remote" >/dev/null 2>&1
}

git_sync_repo() {
    local repo_path="$1"
    local target_branch="$2"

    if ! git_has_remote "$repo_path" "origin"; then
        log_warn "No 'origin' remote configured for $(basename "$repo_path"); skipping fetch/pull."
        return 0
    fi

    git -C "$repo_path" fetch origin && git -C "$repo_path" pull origin "$target_branch"
}

git_switch_repo() {
    local repo_path="$1"
    local target_branch="$2"

    if git -C "$repo_path" show-ref --verify --quiet "refs/heads/$target_branch" 2>/dev/null; then
        git -C "$repo_path" checkout "$target_branch"
    elif git -C "$repo_path" show-ref --verify --quiet "refs/remotes/origin/$target_branch" 2>/dev/null; then
        git -C "$repo_path" checkout -b "$target_branch" "origin/$target_branch"
    else
        git -C "$repo_path" checkout "$target_branch"
    fi
}
