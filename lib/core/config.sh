#!/usr/bin/env bash
# MARS JSON Configuration Engine (~/.mars/config.json) + Legacy v1 Migration

ensure_mars_dirs() {
    mkdir -p "$MARS_HOME" "$MARS_GRAPHS_DIR"
}

init_empty_config() {
    ensure_mars_dirs
    if [ ! -f "$MARS_CONFIG_FILE" ]; then
        cat > "$MARS_CONFIG_FILE" <<'EOF'
{
  "version": 2,
  "lang": "en",
  "default_branch_mode": "auto",
  "projects": {}
}
EOF
    fi
}

# Atomic jq update helper: config_jq_update '<jq_filter>' [jq_args...]
config_jq_update() {
    local filter="$1"
    shift
    init_empty_config
    local tmp_file="${MARS_CONFIG_FILE}.tmp.$$"
    if jq "$@" "$filter" "$MARS_CONFIG_FILE" > "$tmp_file"; then
        mv "$tmp_file" "$MARS_CONFIG_FILE"
        return 0
    else
        rm -f "$tmp_file"
        return 1
    fi
}

# Auto-migrate legacy ~/.mars_config (v1) to ~/.mars/config.json (v2)
migrate_legacy_config_if_needed() {
    if [ -f "$MARS_CONFIG_FILE" ]; then
        return 0
    fi
    if [ ! -f "$MARS_LEGACY_CONFIG_FILE" ]; then
        return 0
    fi

    init_empty_config

    local line p_name p_path p_repos repo detected_branch
    while IFS= read -r line || [ -n "$line" ]; do
        if [[ "$line" == LANG=* ]]; then
            local legacy_lang="${line#*=}"
            if [ "$legacy_lang" = "en" ] || [ "$legacy_lang" = "id" ]; then
                config_jq_update '.lang = $lang' --arg lang "$legacy_lang"
            fi
        elif [[ "$line" == PROJECT\|* ]]; then
            IFS='|' read -r _ p_name p_path p_repos <<< "$line"
            [ -z "$p_name" ] && continue

            local repos_json="{}"
            local repo_arr=()
            IFS=' ' read -r -a repo_arr <<< "$p_repos"
            for repo in "${repo_arr[@]}"; do
                [ -z "$repo" ] && continue
                if [ -d "$p_path/$repo" ]; then
                    detected_branch=$(detect_repo_default_branch "$p_path/$repo")
                else
                    detected_branch="main"
                fi
                repos_json=$(printf '%s' "$repos_json" | jq \
                    --arg r "$repo" \
                    --arg b "$detected_branch" \
                    '.[$r] = {"branch": $b}')
            done

            config_jq_update \
                '.projects[$name] = {
                    "name": $name,
                    "root": $root,
                    "branch_mode": "auto",
                    "default_branch": "main",
                    "convention_dir": "",
                    "repos": $repos
                }' \
                --arg name "$p_name" \
                --arg root "$p_path" \
                --argjson repos "$repos_json"
        fi
    done < "$MARS_LEGACY_CONFIG_FILE"

    if [ ! -f "${MARS_LEGACY_CONFIG_FILE}.bak" ]; then
        cp "$MARS_LEGACY_CONFIG_FILE" "${MARS_LEGACY_CONFIG_FILE}.bak" 2>/dev/null || true
    fi
    log_info "Migrated legacy config ($MARS_LEGACY_CONFIG_FILE) -> $MARS_CONFIG_FILE (backup saved)." >&2
}

load_config_lang() {
    migrate_legacy_config_if_needed
    if [ -f "$MARS_CONFIG_FILE" ]; then
        local lang
        lang=$(jq -r '.lang // "en"' "$MARS_CONFIG_FILE" 2>/dev/null || echo "en")
        if [ -n "$lang" ] && [ "$lang" != "null" ]; then
            CURRENT_LANG="$lang"
        fi
    fi
}

save_lang() {
    config_jq_update '.lang = $lang' --arg lang "$CURRENT_LANG"
}

config_project_exists() {
    local name="$1"
    [ -f "$MARS_CONFIG_FILE" ] || return 1
    jq -e --arg name "$name" '.projects[$name] != null' "$MARS_CONFIG_FILE" >/dev/null 2>&1
}

config_get_project_json() {
    local name="$1"
    [ -f "$MARS_CONFIG_FILE" ] || return 1
    jq -r --arg name "$name" '.projects[$name] // empty' "$MARS_CONFIG_FILE"
}

config_list_projects() {
    [ -f "$MARS_CONFIG_FILE" ] || return 0
    jq -r '.projects | keys[]' "$MARS_CONFIG_FILE" 2>/dev/null
}

config_save_project() {
    local name="$1"
    local root="$2"
    local branch_mode="$3"
    local default_branch="$4"
    local convention_dir="$5"
    local repos_json="$6"

    # Merge so project-level keys set via `mars config set` survive init/rescan.
    config_jq_update \
        '.projects[$name] = ((.projects[$name] // {}) + {
            "name": $name,
            "root": $root,
            "branch_mode": $bmode,
            "default_branch": $dbranch,
            "convention_dir": $conv,
            "repos": $repos
        })' \
        --arg name "$name" \
        --arg root "$root" \
        --arg bmode "$branch_mode" \
        --arg dbranch "$default_branch" \
        --arg conv "$convention_dir" \
        --argjson repos "$repos_json"
}

# Absolute path of a repo; .repos[r].path is relative to root and defaults to the repo name.
repo_abs_path() {
    local project="$1" repo="$2"
    jq -r --arg p "$project" --arg r "$repo" \
        '(.projects[$p].root // "") + "/" + (.projects[$p].repos[$r].path // $r)' "$MARS_CONFIG_FILE"
}

# convention_dir may be absolute (outside root) or relative to root.
resolve_convention_path() {
    local root="$1" conv="$2"
    case "$conv" in
        "") echo "" ;;
        /*) echo "$conv" ;;
        *) echo "$root/$conv" ;;
    esac
}

# Domain mapping file ("<domain>\t<repo>" lines); only used when .domain_source is configured.
project_domain_source_path() {
    local project="$1" root="$2" src=""
    [ -f "$MARS_CONFIG_FILE" ] && src=$(jq -r --arg p "$project" '.projects[$p].domain_source // empty' "$MARS_CONFIG_FILE" 2>/dev/null)
    [ -n "$src" ] || return 0
    resolve_convention_path "$root" "$src"
}

MARS_PROJECT_SETTABLE_KEYS="ignore stack_conventions url_rules sync domain_source"

# mars config set <key> <json>: project-level keys only, value must be valid JSON.
config_set_project_key() {
    local project="$1" key="$2" value="$3"
    case " $MARS_PROJECT_SETTABLE_KEYS " in
        *" $key "*) ;;
        *) return 2 ;;
    esac
    printf '%s' "$value" | jq -e . >/dev/null 2>&1 || return 3
    if [ "$value" = "null" ]; then
        config_jq_update 'del(.projects[$p][$k])' --arg p "$project" --arg k "$key"
    else
        config_jq_update '.projects[$p][$k] = $v' --arg p "$project" --arg k "$key" --argjson v "$value"
    fi
}

config_remove_project() {
    local name="$1"
    if ! config_project_exists "$name"; then
        return 1
    fi
    config_jq_update 'del(.projects[$name])' --arg name "$name"
}

config_set_project_branch() {
    local project="$1"
    local target="$2"
    if ! config_project_exists "$project"; then
        return 1
    fi
    if [ "$target" = "auto" ]; then
        config_jq_update '.projects[$p].branch_mode = "auto"' --arg p "$project"
    else
        config_jq_update \
            '.projects[$p].branch_mode = "fixed" | .projects[$p].default_branch = $b' \
            --arg p "$project" \
            --arg b "$target"
    fi
}

config_set_repo_branch() {
    local project="$1"
    local repo="$2"
    local target="$3"
    if ! config_project_exists "$project"; then
        return 1
    fi
    if ! jq -e --arg p "$project" --arg r "$repo" '.projects[$p].repos[$r] != null' "$MARS_CONFIG_FILE" >/dev/null 2>&1; then
        return 2
    fi
    if [ "$target" = "auto" ]; then
        local detected
        detected=$(detect_repo_default_branch "$(repo_abs_path "$project" "$repo")")
        config_jq_update \
            'del(.projects[$p].repos[$r].branch_override) | .projects[$p].repos[$r].branch = $b' \
            --arg p "$project" \
            --arg r "$repo" \
            --arg b "$detected"
    else
        config_jq_update \
            '.projects[$p].repos[$r].branch_override = $b' \
            --arg p "$project" \
            --arg r "$repo" \
            --arg b "$target"
    fi
}

config_set_convention_dir() {
    local project="$1"
    local conv_dir="$2"
    if ! config_project_exists "$project"; then
        return 1
    fi
    if [ "$conv_dir" = "none" ] || [ -z "$conv_dir" ]; then
        conv_dir=""
    fi
    config_jq_update \
        '.projects[$p].convention_dir = $c' \
        --arg p "$project" \
        --arg c "$conv_dir"
}

# Resolve effective target branch for a repo:
# 1. Explicit CLI flag (-b)
# 2. Per-repo branch_override
# 3. Project fixed default_branch (when branch_mode == "fixed")
# 4. Repo auto-detected branch in config (when branch_mode == "auto")
# 5. Live git detection fallback
resolve_target_branch() {
    local project="$1"
    local repo="$2"
    local cli_override="${3:-}"

    if [ -n "$cli_override" ]; then
        echo "$cli_override"
        return 0
    fi

    if [ ! -f "$MARS_CONFIG_FILE" ]; then
        echo "main"
        return 0
    fi

    local repo_override branch_mode proj_default repo_branch root_dir
    repo_override=$(jq -r --arg p "$project" --arg r "$repo" '.projects[$p].repos[$r].branch_override // empty' "$MARS_CONFIG_FILE")
    if [ -n "$repo_override" ]; then
        echo "$repo_override"
        return 0
    fi

    branch_mode=$(jq -r --arg p "$project" '.projects[$p].branch_mode // "auto"' "$MARS_CONFIG_FILE")
    if [ "$branch_mode" = "fixed" ]; then
        proj_default=$(jq -r --arg p "$project" '.projects[$p].default_branch // "main"' "$MARS_CONFIG_FILE")
        echo "$proj_default"
        return 0
    fi

    repo_branch=$(jq -r --arg p "$project" --arg r "$repo" '.projects[$p].repos[$r].branch // empty' "$MARS_CONFIG_FILE")
    if [ -n "$repo_branch" ]; then
        echo "$repo_branch"
        return 0
    fi

    root_dir=$(repo_abs_path "$project" "$repo")
    if [ -d "$root_dir" ]; then
        detect_repo_default_branch "$root_dir"
        return 0
    fi

    echo "main"
}
