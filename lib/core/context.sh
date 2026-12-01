#!/usr/bin/env bash
# MARS Project & Repo Context Resolver

reset_context() {
    ACTIVE_PROJECT_NAME=""
    ACTIVE_ROOT_DIR=""
    ACTIVE_BRANCH_MODE="auto"
    ACTIVE_DEFAULT_BRANCH="main"
    ACTIVE_CONVENTION_DIR=""
    ACTIVE_CURRENT_REPO=""
    ACTIVE_REPOS=()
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

    local r
    while IFS= read -r r; do
        [ -n "$r" ] && ACTIVE_REPOS+=("$r")
    done < <(jq -r --arg p "$project_name" '.projects[$p].repos | keys[]' "$MARS_CONFIG_FILE" 2>/dev/null)

    # Identify active repo if probe_dir is inside ACTIVE_ROOT_DIR/<repo>
    if [ -n "$probe_dir" ]; then
        local norm_probe norm_root rel first_seg
        norm_probe=$(abs_dir "$probe_dir")
        norm_root=$(abs_dir "$ACTIVE_ROOT_DIR")
        if [[ "$norm_probe" == "$norm_root"/* ]]; then
            rel="${norm_probe#"$norm_root"/}"
            first_seg="${rel%%/*}"
            for r in "${ACTIVE_REPOS[@]}"; do
                if [ "$r" = "$first_seg" ]; then
                    ACTIVE_CURRENT_REPO="$r"
                    break
                fi
            done
        fi
    fi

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
