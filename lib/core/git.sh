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

# Remote default ref used to report "new commits on default": configured branch first, then common names.
_git_remote_default_ref() {
    local repo_path="$1" preferred="$2" ref b
    for b in "$preferred" master main develop; do
        [ -n "$b" ] || continue
        if git -C "$repo_path" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null 2>&1; then
            echo "origin/$b"
            return 0
        fi
    done
    ref=$(git -C "$repo_path" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
    echo "$ref"
}

_git_report_changes() {
    local repo_path="$1" diff_range="$2" log_range="$3"
    printf -- '- %s:\n' "$TXT_SYNC_RPT_AREAS"
    git -C "$repo_path" diff --name-only "$diff_range" 2>/dev/null | sed 's#/[^/]*$##' | sort | uniq -c | sort -rn | head -5 \
        | sed 's/^ *\([0-9]*\) /  - (\1 file) /'
    printf -- '- %s:\n' "$TXT_SYNC_RPT_COMMITS"
    git -C "$repo_path" log --no-merges --format='  - %s (%an)' "$log_range" 2>/dev/null | head -15
}

# Fast-forward-only sync of one repo (never merges, never touches dirty/detached/no-upstream repos).
# Writes "<status>\t<repo>\t<detail>" to <out_prefix>.status (status: updated|uptodate|skipped|error)
# and a markdown section to <out_prefix>.md when new remote branches appear or the default branch moved.
git_safe_sync_repo() {
    local repo="$1" repo_path="$2" out_prefix="$3" branch_filter="${4:-}" default_branch="${5:-}"
    local st detail branch default before after new dbefore dafter moved=""

    if ! git_has_remote "$repo_path" "origin"; then
        printf 'skipped\t%s\t%s\n' "$repo" "$TXT_SYNC_NO_ORIGIN" > "$out_prefix.status"
        return 0
    fi

    default=$(_git_remote_default_ref "$repo_path" "$default_branch")
    dbefore=""
    [ -n "$default" ] && dbefore=$(git -C "$repo_path" rev-parse -q --verify "$default" 2>/dev/null || true)
    before=$(git -C "$repo_path" for-each-ref --format='%(refname:short)' refs/remotes/origin | grep -v '^origin/HEAD$' | grep -v '^origin$' || true)

    if ! git -C "$repo_path" fetch --prune --quiet origin 2>"$out_prefix.err"; then
        printf 'error\t%s\t%s: %s\n' "$repo" "$TXT_SYNC_FETCH_FAILED" "$(head -1 "$out_prefix.err")" > "$out_prefix.status"
        return 0
    fi
    after=$(git -C "$repo_path" for-each-ref --format='%(refname:short)' refs/remotes/origin | grep -v '^origin/HEAD$' | grep -v '^origin$' || true)

    branch=$(git -C "$repo_path" branch --show-current 2>/dev/null || true)
    if [ -z "$branch" ]; then
        st=skipped; detail="$TXT_SYNC_DETACHED"
    elif [ -n "$branch_filter" ] && [ "$branch" != "$branch_filter" ]; then
        st=skipped; detail=$(printf "$TXT_SYNC_OTHER_BRANCH" "$branch" "$branch_filter")
    elif [ -n "$(git -C "$repo_path" status --porcelain -uno 2>/dev/null)" ]; then
        st=skipped; detail=$(printf "$TXT_SYNC_DIRTY" "$branch")
    elif ! git -C "$repo_path" rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
        st=skipped; detail=$(printf "$TXT_SYNC_NO_UPSTREAM" "$branch")
    elif [ "$(git -C "$repo_path" rev-parse HEAD)" = "$(git -C "$repo_path" rev-parse '@{u}')" ]; then
        st=uptodate; detail="$branch"
    else
        local n
        n=$(git -C "$repo_path" rev-list --count 'HEAD..@{u}')
        if git -C "$repo_path" merge --ff-only --quiet '@{u}' >/dev/null 2>&1; then
            st=updated; detail=$(printf "$TXT_SYNC_UPDATED" "$branch" "$n")
        else
            st=skipped; detail=$(printf "$TXT_SYNC_NO_FF" "$branch")
        fi
    fi
    printf '%s\t%s\t%s\n' "$st" "$repo" "$detail" > "$out_prefix.status"

    new=$(comm -13 <(printf '%s\n' "$before" | sort) <(printf '%s\n' "$after" | sort) | grep . || true)
    dafter=""
    [ -n "$default" ] && dafter=$(git -C "$repo_path" rev-parse -q --verify "$default" 2>/dev/null || true)
    [ -n "$dbefore" ] && [ -n "$dafter" ] && [ "$dbefore" != "$dafter" ] && moved=1
    [ -z "$new" ] && [ -z "$moved" ] && return 0

    local url b
    url=$(git -C "$repo_path" remote get-url origin | sed -E 's#^git@([^:]+):#https://\1/#; s#\.git$##')
    {
        printf '## %s\n\n' "$repo"
        if [ -n "$moved" ]; then
            printf "### $TXT_SYNC_RPT_DEFAULT_MOVED\n" "${default#origin/}"
            printf -- '- Link: %s/compare/%s...%s\n' "$url" "$dbefore" "$dafter"
            printf -- '- Diff: %s\n' "$(git -C "$repo_path" diff --shortstat "$dbefore" "$dafter")"
            _git_report_changes "$repo_path" "$dbefore..$dafter" "$dbefore..$dafter"
            printf '\n'
        fi
        for b in $new; do
            printf '### `%s`\n' "${b#origin/}"
            if [ -n "$default" ]; then
                printf -- '- Link: %s/compare/%s...%s\n' "$url" "${default#origin/}" "${b#origin/}"
            else
                printf -- '- Link: %s/tree/%s\n' "$url" "${b#origin/}"
            fi
            printf -- "- $TXT_SYNC_RPT_LAST\n" "$(git -C "$repo_path" log -1 --format='%cr' "$b")" "$(git -C "$repo_path" log -1 --format='%an' "$b")"
            if [ -z "$default" ]; then
                printf -- "- %s\n\n" "$TXT_SYNC_RPT_NO_DEFAULT"
                continue
            fi
            printf -- "- $TXT_SYNC_RPT_DIFF_VS\n" "$default" "$(git -C "$repo_path" diff --shortstat "$default...$b")"
            _git_report_changes "$repo_path" "$default...$b" "$default..$b"
            printf '\n'
        done
    } > "$out_prefix.md"
}

# Checkout an existing local branch, or create a tracking branch from origin. Never creates new branches.
# Prints one of: switched | skipped | missing | failed (caller summarizes).
git_safe_switch_repo() {
    local repo_path="$1" target_branch="$2"
    if [ "$(git -C "$repo_path" branch --show-current 2>/dev/null)" = "$target_branch" ]; then
        echo "switched"
        return 0
    fi
    if git_is_dirty "$repo_path"; then
        echo "skipped"
        return 0
    fi
    if git -C "$repo_path" show-ref --verify --quiet "refs/heads/$target_branch" 2>/dev/null; then
        git -C "$repo_path" checkout --quiet "$target_branch" >/dev/null 2>&1 && echo "switched" || echo "failed"
    elif git -C "$repo_path" show-ref --verify --quiet "refs/remotes/origin/$target_branch" 2>/dev/null; then
        git -C "$repo_path" checkout --quiet -b "$target_branch" --track "origin/$target_branch" >/dev/null 2>&1 && echo "switched" || echo "failed"
    else
        echo "missing"
    fi
}
