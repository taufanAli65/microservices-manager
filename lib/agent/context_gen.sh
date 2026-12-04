#!/usr/bin/env bash
# MARS Agent Context Generator (Prompt & JSON formats)

agent_generate_context_json() {
    local target_dir="${1:-$(pwd)}"
    if ! detect_context "$target_dir"; then
        return 1
    fi

    local conv_abs="$ACTIVE_CONVENTION_ABS"
    local cur_repo_path=""
    [ -n "$ACTIVE_CURRENT_REPO" ] && cur_repo_path=$(active_repo_path "$ACTIVE_CURRENT_REPO")

    local repo_lang="unknown"
    if [ -n "$cur_repo_path" ] && [ -d "$cur_repo_path" ]; then
        if type detect_service_language >/dev/null 2>&1; then
            repo_lang=$(detect_service_language "$cur_repo_path")
        fi
    fi

    local cur_stack=""
    [ -n "$ACTIVE_CURRENT_REPO" ] && cur_stack=$(active_repo_stack "$ACTIVE_CURRENT_REPO")

    # With stack_conventions configured, point at the stack's folders instead of enumerating every file.
    local stack_map conv_json
    stack_map=$(jq -c --arg p "$ACTIVE_PROJECT_NAME" '.projects[$p].stack_conventions // empty' "$MARS_CONFIG_FILE" 2>/dev/null)
    if [ -n "$stack_map" ] && [ -n "$conv_abs" ]; then
        conv_json=$(jq -n --arg path "$conv_abs" --arg stack "$cur_stack" --argjson map "$stack_map" '
            $path as $root
            | { path: $root, exists: true, mode: "stack", stack: $stack,
                index: ($root + "/README.md"),
                folders: ((($map[$stack] // []) + ["process", "security"]) | unique | map($root + "/" + . + "/")) }')
        [ -d "$conv_abs" ] || conv_json=$(printf '%s' "$conv_json" | jq '.exists = false')
    else
        conv_json=$(discover_convention_assets_json "$conv_abs" "$repo_lang")
    fi

    local domain_repos_json="[]" di=0
    if [ -n "$ACTIVE_CURRENT_DOMAIN" ]; then
        domain_repos_json=$(while [ "$di" -lt "${#ACTIVE_REPOS[@]}" ]; do
            [ "${ACTIVE_REPO_DOMAINS[$di]}" = "$ACTIVE_CURRENT_DOMAIN" ] && echo "${ACTIVE_REPOS[$di]}"
            di=$((di + 1))
        done | jq -R . | jq -s -c .)
    fi

    local repos_json domains_json
    repos_json=$(printf '%s\n' "${ACTIVE_REPOS[@]+"${ACTIVE_REPOS[@]}"}" | jq -R 'select(length > 0)' | jq -s -c .)
    domains_json=$(printf '%s\n' "${ACTIVE_REPO_DOMAINS[@]+"${ACTIVE_REPO_DOMAINS[@]}"}" | jq -R 'select(length > 0)' | jq -s -c 'group_by(.) | map({name: .[0], repos: length})')

    local graph_db has_graph=false deps_json="null"
    if type graph_db_path >/dev/null 2>&1; then
        graph_db=$(graph_db_path "$ACTIVE_PROJECT_NAME")
        if [ -f "$graph_db" ]; then
            has_graph=true
            if [ -n "$ACTIVE_CURRENT_REPO" ] && has_cmd "sqlite3"; then
                deps_json=$(graph_show_deps "$ACTIVE_PROJECT_NAME" "$ACTIVE_CURRENT_REPO" 1 2>/dev/null || echo "null")
            fi
        fi
    fi

    local has_codegraph=false
    if [ -n "$cur_repo_path" ] && [ -d "$cur_repo_path/.codegraph" ]; then
        has_codegraph=true
    elif [ -z "$ACTIVE_CURRENT_REPO" ] && [ -d "$ACTIVE_ROOT_DIR/.codegraph" ]; then
        has_codegraph=true
    fi

    jq -n \
        --arg project "$ACTIVE_PROJECT_NAME" \
        --arg root "$ACTIVE_ROOT_DIR" \
        --arg current_repo "$ACTIVE_CURRENT_REPO" \
        --arg current_domain "$ACTIVE_CURRENT_DOMAIN" \
        --arg current_stack "$cur_stack" \
        --argjson domains "$domains_json" \
        --argjson domain_repos "$domain_repos_json" \
        --arg branch_mode "$ACTIVE_BRANCH_MODE" \
        --arg default_branch "$ACTIVE_DEFAULT_BRANCH" \
        --arg convention_dir "$ACTIVE_CONVENTION_DIR" \
        --argjson repos "$repos_json" \
        --argjson convention "$conv_json" \
        --argjson has_graph "$has_graph" \
        --argjson has_codegraph "$has_codegraph" \
        --argjson graph_deps "$deps_json" \
        '{
            detected: true,
            project: $project,
            root: $root,
            current_repo: $current_repo,
            current_domain: $current_domain,
            current_stack: $current_stack,
            domains: $domains,
            domain_repos: $domain_repos,
            branch_mode: $branch_mode,
            default_branch: $default_branch,
            convention_dir: $convention_dir,
            repos: $repos,
            convention: $convention,
            graph: {
                initialized: $has_graph,
                codegraph_indexed: $has_codegraph,
                current_service_deps: $graph_deps
            }
        }'
}

# Emit the prompt capped at MARS_CONTEXT_MAX_LINES (SessionStart injects it into every session).
agent_generate_context_prompt() {
    local body max="${MARS_CONTEXT_MAX_LINES:-60}"
    body=$(_agent_context_prompt_body "$@") || return 1
    if [ "$(printf '%s\n' "$body" | wc -l | tr -d ' ')" -le "$max" ]; then
        printf '%s\n' "$body"
        return 0
    fi
    printf '%s\n' "$body" | head -n $((max - 2))
    echo "  ... (truncated; query more with mars_graph_deps / mars_graph_query or 'mars agent context')"
    echo "[/MARS_CONTEXT]"
}

_agent_context_prompt_body() {
    local target_dir="${1:-$(pwd)}"
    local ctx_json
    ctx_json=$(agent_generate_context_json "$target_dir") || return 1

    local project root cur_repo bmode dbranch conv_dir conv_exists conv_path has_graph has_codegraph
    project=$(printf '%s' "$ctx_json" | jq -r '.project')
    root=$(printf '%s' "$ctx_json" | jq -r '.root')
    cur_repo=$(printf '%s' "$ctx_json" | jq -r '.current_repo')
    bmode=$(printf '%s' "$ctx_json" | jq -r '.branch_mode')
    dbranch=$(printf '%s' "$ctx_json" | jq -r '.default_branch')
    conv_dir=$(printf '%s' "$ctx_json" | jq -r '.convention_dir')
    conv_exists=$(printf '%s' "$ctx_json" | jq -r '.convention.exists')
    conv_path=$(printf '%s' "$ctx_json" | jq -r '.convention.path')
    has_graph=$(printf '%s' "$ctx_json" | jq -r '.graph.initialized')
    has_codegraph=$(printf '%s' "$ctx_json" | jq -r '.graph.codegraph_indexed')

    local repos_csv
    repos_csv=$(printf '%s' "$ctx_json" | jq -r '.repos | join(", ")')

    echo "[MARS_CONTEXT]"
    echo "You are operating inside a MARS-managed microservices workspace."
    echo "- Project: ${project}"
    echo "- Project Root: ${root}"
    if [ -n "$cur_repo" ]; then
        local resolved_b
        resolved_b=$(resolve_target_branch "$project" "$cur_repo")
        echo "- Active Service Repo: ${cur_repo} (sync/default branch: ${resolved_b})"
    fi
    if [ "$has_codegraph" = "true" ]; then
        echo "- Intra-Service CodeGraph: indexed (.codegraph/ present — call codegraph_explore MCP first for multi-class/flow exploration)"
    elif [ -n "$cur_repo" ]; then
        echo "- Intra-Service CodeGraph: not indexed (use grep/read_file; run 'mars graph init' to index)"
    fi
    echo "- Branch Strategy: ${bmode} (project default: ${dbranch})"
    local cur_domain domain_count
    cur_domain=$(printf '%s' "$ctx_json" | jq -r '.current_domain // ""')
    domain_count=$(printf '%s' "$ctx_json" | jq '.domains | length')
    if [ "$domain_count" -eq 0 ]; then
        echo "- Sibling Repos: ${repos_csv}"
    elif [ -n "$cur_repo" ]; then
        echo "- Domain: ${cur_domain:-none} | Stack: $(printf '%s' "$ctx_json" | jq -r '.current_stack // ""')"
    elif [ -n "$cur_domain" ]; then
        echo "- Active Domain: ${cur_domain}"
        echo "- Repos in domain: $(printf '%s' "$ctx_json" | jq -r '.domain_repos | join(", ")')"
    else
        echo "- Domains ($(printf '%s' "$ctx_json" | jq '.repos | length') repos): $(printf '%s' "$ctx_json" | jq -r '.domains | map("\(.name) (\(.repos))") | join(", ")')"
    fi

    if [ "$conv_exists" = "true" ] && [ "$(printf '%s' "$ctx_json" | jq -r '.convention.mode // ""')" = "stack" ]; then
        echo ""
        echo "### Project Conventions (${conv_path})"
        echo "When designing or editing code, read the index, then the folders for this stack:"
        echo "  - [Index] $(printf '%s' "$ctx_json" | jq -r '.convention.index')"
        printf '%s' "$ctx_json" | jq -r '.convention.folders[] | "  - [Folder] \(.)"'
    elif [ "$conv_exists" = "true" ]; then
        echo ""
        echo "### Project Conventions & Skills (${conv_dir})"
        echo "Convention Root: ${conv_path}"
        echo "Note: For read-only questions, skip reading convention files. When designing or editing code, read only the relevant instruction/skill files below:"

        local cname cpath
        while IFS=$'\t' read -r cname cpath; do
            [ -n "$cpath" ] && echo "  - [Instruction] ${cname}: ${cpath}"
        done < <(printf '%s' "$ctx_json" | jq -r '(.convention.instructions // .convention.entrypoints // [])[] | if type == "object" then "\(.name)\t\(.path)" else "\((split("/") | last))\t\(.)" end')

        while IFS=$'\t' read -r cname cpath; do
            [ -n "$cpath" ] && echo "  - [Rule] ${cname}: ${cpath}"
        done < <(printf '%s' "$ctx_json" | jq -r '(.convention.rules // [])[] | if type == "object" then "\(.name)\t\(.path)" else "\((split("/") | last))\t\(.)" end')

        local sname sdesc spath
        while IFS=$'\t' read -r sname sdesc spath; do
            [ -n "$spath" ] || continue
            if [ -n "$sdesc" ]; then
                echo "  - [Skill] ${sname} (${spath}): ${sdesc}"
            else
                echo "  - [Skill] ${sname} (${spath})"
            fi
        done < <(printf '%s' "$ctx_json" | jq -r '.convention.skills[]? | "\(.name)\t\(.description // "")\t\(.path)"')

        while IFS=$'\t' read -r cname cpath; do
            [ -n "$cpath" ] && echo "  - [Doc] ${cname}: ${cpath}"
        done < <(printf '%s' "$ctx_json" | jq -r '(.convention.docs // [])[] | if type == "object" then "\(.name)\t\(.path)" else "\((split("/") | last))\t\(.)" end')
    elif [ -n "$conv_dir" ]; then
        echo ""
        echo "### Project Convention Folder"
        echo "- Configured convention_dir '${conv_dir}' not found at $(resolve_convention_path "$root" "$conv_dir")."
    fi

    echo ""
    echo "### Cross-Service Knowledge Graph"
    if [ "$has_graph" = "true" ] && [ -n "$cur_repo" ] && type graph_compact_summary_for_service >/dev/null 2>&1; then
        graph_compact_summary_for_service "$project" "$cur_repo" || true
    elif [ "$has_graph" = "true" ] && [ -n "$cur_domain" ]; then
        local dom_file
        dom_file=$(mktemp)
        printf '%s' "$ctx_json" | jq -r '.domain_repos[]' > "$dom_file"
        graph_compact_summary_for_domain "$project" "$dom_file" || true
        rm -f "$dom_file"
    elif [ "$has_graph" = "true" ]; then
        echo "  Graph initialized. Query with: mars graph status | mars graph query <keyword>"
    else
        echo "  Not initialized yet. Run 'mars graph init' to index intra-service (codegraph) and cross-service relations."
    fi

    echo ""
    echo "### MARS Tools & Commands"
    echo "- Prefer MARS MCP tools when available (avoids terminal sandbox): mars_graph_deps, mars_graph_impact, mars_graph_query, mars_graph_link, mars_agent_context"
    echo "- CLI fallback (outside sandbox): mars graph deps ${cur_repo:-<service>} | mars graph impact ${cur_repo:-<service>} --depth 3 | mars graph query <keyword>"
    echo "[/MARS_CONTEXT]"
}
