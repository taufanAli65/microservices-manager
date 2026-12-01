#!/usr/bin/env bash
# MARS Command: init (register project, auto-detect branches & convention folder)

detect_candidate_convention_dir() {
    local root_dir="$1"
    local d name lower_name

    # Priority 1: folder name matching convention/standard/guideline
    for d in "$root_dir"/*/; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        lower_name=$(to_lower "$name")
        case "$lower_name" in
            *convention*|*standard*|*guideline*|*playbook*)
                echo "$name"
                return 0
                ;;
        esac
    done

    # Priority 2: non-service folder containing AGENTS.md, GEMINI.md, skills/, or .agents/
    for d in "$root_dir"/*/; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        if [ -d "$d/skills" ] || [ -d "$d/.agents" ] || [ -f "$d/AGENTS.md" ] || [ -f "$d/GEMINI.md" ]; then
            if [ ! -f "$d/package.json" ] && [ ! -f "$d/go.mod" ] && [ ! -f "$d/pom.xml" ] && [ ! -f "$d/pyproject.toml" ]; then
                echo "$name"
                return 0
            fi
        fi
    done

    echo ""
}

# Scan root_dir for git repos and return JSON map: { "<repo>": { "branch": "<detected>", "role": "..." } }
scan_project_repos_json() {
    local root_dir="$1"
    local conv_dir="${2:-}"
    local existing_project="${3:-}"
    local repos_json="{}"
    local d dir_name detected_branch role existing_override

    for d in "$root_dir"/*/; do
        [ -d "$d" ] || continue
        if [ -d "$d/.git" ] || [ -f "$d/.git" ]; then
            dir_name=$(basename "$d")
            detected_branch=$(detect_repo_default_branch "$d")
            role="service"
            if [ -n "$conv_dir" ] && [ "$dir_name" = "$conv_dir" ]; then
                role="convention"
            fi

            existing_override=""
            if [ -n "$existing_project" ] && [ -f "$MARS_CONFIG_FILE" ]; then
                existing_override=$(jq -r --arg p "$existing_project" --arg r "$dir_name" \
                    '.projects[$p].repos[$r].branch_override // empty' "$MARS_CONFIG_FILE" 2>/dev/null || true)
            fi

            if [ -n "$existing_override" ]; then
                repos_json=$(printf '%s' "$repos_json" | jq \
                    --arg r "$dir_name" \
                    --arg b "$detected_branch" \
                    --arg role "$role" \
                    --arg ov "$existing_override" \
                    '.[$r] = {"branch": $b, "role": $role, "branch_override": $ov}')
            else
                repos_json=$(printf '%s' "$repos_json" | jq \
                    --arg r "$dir_name" \
                    --arg b "$detected_branch" \
                    --arg role "$role" \
                    '.[$r] = {"branch": $b, "role": $role}')
            fi
        fi
    done

    printf '%s' "$repos_json"
}

run_init() {
    local opt_name=""
    local opt_branch=""
    local opt_conv=""
    local conv_explicit=0
    local non_interactive=0

    while [ $# -gt 0 ]; do
        case "$1" in
            -n|--name)
                opt_name="$2"; shift 2 ;;
            -b|--branch)
                opt_branch="$2"; shift 2 ;;
            -c|--convention)
                opt_conv="$2"; conv_explicit=1; shift 2 ;;
            -y|--yes)
                non_interactive=1; shift ;;
            *)
                shift ;;
        esac
    done

    local current_dir default_name project_name
    current_dir=$(abs_dir "$(pwd)")
    default_name=$(basename "$current_dir")

    # Quick check for git repos first
    local repo_count=0 d
    for d in "$current_dir"/*/; do
        [ -d "$d" ] || continue
        if [ -d "$d/.git" ] || [ -f "$d/.git" ]; then
            repo_count=$((repo_count + 1))
        fi
    done

    if [ "$repo_count" -eq 0 ]; then
        printf "${RED}${TXT_INIT_NO_REPOS}${NC}\n" "$current_dir" >&2
        exit 1
    fi

    # 1. Project Name
    if [ -n "$opt_name" ]; then
        project_name="$opt_name"
    elif [ "$non_interactive" -eq 1 ]; then
        project_name="$default_name"
    else
        printf "$TXT_INIT_ASK_NAME" "$default_name"
        read -r input_name
        project_name="${input_name:-$default_name}"
    fi

    # 2. Branch strategy (auto | main | master | custom)
    local branch_input=""
    if [ -n "$opt_branch" ]; then
        branch_input="$opt_branch"
    elif [ "$non_interactive" -eq 1 ]; then
        branch_input="auto"
    else
        printf "$TXT_INIT_ASK_BRANCH" "auto"
        read -r branch_input
        branch_input="${branch_input:-auto}"
    fi

    local branch_mode="auto"
    local default_branch="main"
    if [ "$branch_input" != "auto" ]; then
        branch_mode="fixed"
        default_branch="$branch_input"
    fi

    # 3. Convention directory auto-detect
    local detected_conv conv_dir=""
    detected_conv=$(detect_candidate_convention_dir "$current_dir")

    if [ "$conv_explicit" -eq 1 ]; then
        conv_dir="$opt_conv"
    elif [ "$non_interactive" -eq 1 ]; then
        conv_dir="$detected_conv"
    else
        local conv_prompt_default="${detected_conv:-none}"
        printf "$TXT_INIT_ASK_CONV" "$conv_prompt_default"
        read -r input_conv
        conv_dir="${input_conv:-$conv_prompt_default}"
    fi

    if [ "$conv_dir" = "none" ]; then
        conv_dir=""
    fi

    # 4. Scan repos & detect each repo's default branch
    local repos_json
    repos_json=$(scan_project_repos_json "$current_dir" "$conv_dir")

    # If auto mode, infer most common default branch for display fallback
    if [ "$branch_mode" = "auto" ]; then
        local common_branch
        common_branch=$(printf '%s' "$repos_json" | jq -r '[.[].branch] | group_by(.) | max_by(length) | .[0] // "main"')
        default_branch="${common_branch:-main}"
    fi

    config_save_project "$project_name" "$current_dir" "$branch_mode" "$default_branch" "$conv_dir" "$repos_json"

    local mode_label="$branch_mode"
    if [ "$branch_mode" = "fixed" ]; then
        mode_label="fixed:$default_branch"
    fi

    printf "${GREEN}${TXT_INIT_SAVED}${NC}\n" "$project_name" "$repo_count" "$mode_label"
    if [ -n "$conv_dir" ]; then
        log_info "Convention folder: $conv_dir"
    fi

    # Show detected branches summary
    local r b
    while IFS=$'\t' read -r r b; do
        printf "  ${CYAN}%-26s${NC} default branch: ${YELLOW}%s${NC}\n" "$r" "$b"
    done < <(printf '%s' "$repos_json" | jq -r 'to_entries[] | "\(.key)\t\(.value.branch)"')
}
