#!/usr/bin/env bash
# MARS Project & Repo Context Resolver

reset_context() {
    ACTIVE_PROJECT_NAME=""
    ACTIVE_ROOT_DIR=""
    ACTIVE_BRANCH_MODE="auto"
    ACTIVE_DEFAULT_BRANCH="main"
    ACTIVE_CONVENTION_DIR=""
    ACTIVE_CONVENTION_ABS=""
    ACTIVE_CURRENT_REPO=""
    ACTIVE_CURRENT_DOMAIN=""
    ACTIVE_REPOS=()
    ACTIVE_REPO_PATHS=()
    ACTIVE_REPO_DOMAINS=()
    ACTIVE_REPO_BRANCHES=()
    ACTIVE_REPO_STACKS=()
}

# Load context explicitly by project name
load_project_context() {
    local project_name="$1"
    local probe_dir="${2:-}"

    reset_context
    if ! config_project_exists "$project_name"; then
        return 1
    fi

    ACTIVE_PROJECT_NAME="$project_name"
    ACTIVE_ROOT_DIR=$(jq -r --arg p "$project_name" '.projects[$p].root // empty' "$MARS_CONFIG_FILE")
    ACTIVE_BRANCH_MODE=$(jq -r --arg p "$project_name" '.projects[$p].branch_mode // "auto"' "$MARS_CONFIG_FILE")
    ACTIVE_DEFAULT_BRANCH=$(jq -r --arg p "$project_name" '.projects[$p].default_branch // "main"' "$MARS_CONFIG_FILE")
    ACTIVE_CONVENTION_DIR=$(jq -r --arg p "$project_name" '.projects[$p].convention_dir // empty' "$MARS_CONFIG_FILE")

    ACTIVE_CONVENTION_ABS=$(resolve_convention_path "$ACTIVE_ROOT_DIR" "$ACTIVE_CONVENTION_DIR")

    # One jq pass for all repos; effective branch mirrors resolve_target_branch minus live git detection.
    local r p d b s
    while IFS="$MARS_FS" read -r r p d b s; do
        [ -n "$r" ] || continue
        ACTIVE_REPOS+=("$r")
        ACTIVE_REPO_PATHS+=("$p")
        ACTIVE_REPO_DOMAINS+=("$d")
        ACTIVE_REPO_BRANCHES+=("$b")
        ACTIVE_REPO_STACKS+=("$s")
    done < <(jq -r --arg p "$project_name" '
        .projects[$p] as $proj
        | ($proj.repos // {}) | to_entries | sort_by(.key)[]
        | [ .key,
            (.value.path // .key),
            (.value.domain // ""),
            (.value.branch_override
                // (if ($proj.branch_mode // "auto") == "fixed" then ($proj.default_branch // "main") else null end)
                // .value.branch // "main"),
            (.value.stack // "") ]
        | join("\u001f")' "$MARS_CONFIG_FILE" 2>/dev/null)

    if [ -n "$probe_dir" ]; then
        local norm_probe norm_root rel i best_len=0
        norm_probe=$(abs_dir "$probe_dir")
        norm_root=$(abs_dir "$ACTIVE_ROOT_DIR")
        if [[ "$norm_probe" == "$norm_root"/* ]]; then
            rel="${norm_probe#"$norm_root"/}"
            i=0
            while [ "$i" -lt "${#ACTIVE_REPOS[@]}" ]; do
                p="${ACTIVE_REPO_PATHS[$i]}"
                if [[ "$rel" == "$p" || "$rel" == "$p"/* ]] && [ "${#p}" -gt "$best_len" ]; then
                    best_len=${#p}
                    ACTIVE_CURRENT_REPO="${ACTIVE_REPOS[$i]}"
                    ACTIVE_CURRENT_DOMAIN="${ACTIVE_REPO_DOMAINS[$i]}"
                fi
                i=$((i + 1))
            done
            if [ -z "$ACTIVE_CURRENT_REPO" ]; then
                for d in "${ACTIVE_REPO_DOMAINS[@]}"; do
                    if [ -n "$d" ] && [ "$rel" = "$d" ]; then
                        ACTIVE_CURRENT_DOMAIN="$d"
                        break
                    fi
                done
            fi
        fi
    fi

    return 0
}

# Index of a repo in ACTIVE_REPOS, or empty when unknown.
active_repo_index() {
    local i=0
    while [ "$i" -lt "${#ACTIVE_REPOS[@]}" ]; do
        if [ "${ACTIVE_REPOS[$i]}" = "$1" ]; then
            echo "$i"
            return 0
        fi
        i=$((i + 1))
    done
    return 1
}

active_repo_path() {
    local i
    i=$(active_repo_index "$1") || { printf '%s/%s\n' "$ACTIVE_ROOT_DIR" "$1"; return 0; }
    printf '%s/%s\n' "$ACTIVE_ROOT_DIR" "${ACTIVE_REPO_PATHS[$i]}"
}

active_repo_domain() {
    local i
    i=$(active_repo_index "$1") || return 0
    printf '%s\n' "${ACTIVE_REPO_DOMAINS[$i]}"
}

active_repo_branch() {
    local i
    i=$(active_repo_index "$1") || { echo "main"; return 0; }
    printf '%s\n' "${ACTIVE_REPO_BRANCHES[$i]}"
}

active_repo_stack() {
    local i
    i=$(active_repo_index "$1") || return 0
    printf '%s\n' "${ACTIVE_REPO_STACKS[$i]}"
}

# True when repo passes the optional repo and domain filters.
repo_matches_filters() {
    local repo="$1" filter_repo="${2:-}" filter_domain="${3:-}"
    [ -z "$filter_repo" ] || [ "$repo" = "$filter_repo" ] || return 1
    [ -z "$filter_domain" ] || [ "$(active_repo_domain "$repo")" = "$filter_domain" ] || return 1
    return 0
}

# Auto-detect project from a directory (defaults to pwd).
# Uses longest matching root path to avoid ambiguity with nested directories.
detect_context() {
    local target_dir="${1:-$(pwd)}"
    local norm_dir
    norm_dir=$(abs_dir "$target_dir")

    reset_context
    [ -f "$MARS_CONFIG_FILE" ] || return 1

    local best_project=""
    local best_len=0
    local p_name p_root norm_root root_len

    while IFS=$'\t' read -r p_name p_root; do
        [ -z "$p_name" ] && continue
        norm_root=$(abs_dir "$p_root")
        if [[ "$norm_dir" == "$norm_root" || "$norm_dir" == "$norm_root"/* ]]; then
            root_len=${#norm_root}
            if [ "$root_len" -gt "$best_len" ]; then
                best_len=$root_len
                best_project="$p_name"
            fi
        fi
    done < <(jq -r '.projects | to_entries[] | "\(.key)\t\(.value.root)"' "$MARS_CONFIG_FILE" 2>/dev/null)

    if [ -n "$best_project" ]; then
        load_project_context "$best_project" "$norm_dir"
        return 0
    fi
    return 1
}

# Helper to resolve either explicit -i <project> or auto-detected CWD context
resolve_project_or_context() {
    local target_project="${1:-}"
    local target_dir="${2:-$(pwd)}"

    if [ -n "$target_project" ]; then
        if ! load_project_context "$target_project" "$target_dir"; then
            printf "${RED}${TXT_OPEN_ERR}${NC}\n" "$target_project" >&2
            return 1
        fi
        return 0
    fi

    if ! detect_context "$target_dir"; then
        echo -e "${RED}${TXT_CTX_ERR}${NC}" >&2
        return 1
    fi
    return 0
}
