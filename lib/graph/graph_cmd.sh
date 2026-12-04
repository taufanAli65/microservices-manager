#!/usr/bin/env bash
# MARS Command: graph (Local 2-Layer Knowledge Graph Router)

# shellcheck source=lib/graph/db.sh
source "$MARS_ROOT/lib/graph/db.sh"
# shellcheck source=lib/graph/codegraph.sh
source "$MARS_ROOT/lib/graph/codegraph.sh"
# shellcheck source=lib/graph/scanners/common.sh
source "$MARS_ROOT/lib/graph/scanners/common.sh"
# shellcheck source=lib/graph/scanners/http.sh
source "$MARS_ROOT/lib/graph/scanners/http.sh"
# shellcheck source=lib/graph/scanners/grpc.sh
source "$MARS_ROOT/lib/graph/scanners/grpc.sh"
# shellcheck source=lib/graph/scanners/events.sh
source "$MARS_ROOT/lib/graph/scanners/events.sh"
# shellcheck source=lib/graph/scanners/packages.sh
source "$MARS_ROOT/lib/graph/scanners/packages.sh"
# shellcheck source=lib/graph/scanners/resolve.sh
source "$MARS_ROOT/lib/graph/scanners/resolve.sh"
# shellcheck source=lib/graph/scanners/gateway.sh
source "$MARS_ROOT/lib/graph/scanners/gateway.sh"
# shellcheck source=lib/graph/scanners/overrides.sh
source "$MARS_ROOT/lib/graph/scanners/overrides.sh"
# shellcheck source=lib/graph/query.sh
source "$MARS_ROOT/lib/graph/query.sh"

# True when repo matches one of the project's `ignore` globs.
_graph_repo_ignored() {
    local repo="$1" glob
    for glob in "${GRAPH_IGNORE_GLOBS[@]+"${GRAPH_IGNORE_GLOBS[@]}"}"; do
        # shellcheck disable=SC2254
        case "$repo" in $glob) return 0 ;; esac
    done
    return 1
}

# Full scan by default. With a repo/domain filter, only in-scope repos are rescanned and only their
# rows are replaced; edges of other repos are kept. CodeGraph indexing runs only with --codegraph + scope.
_graph_run_full_scan() {
    local mode="$1"            # init | sync
    local use_cg="${2:-0}"     # 1 = --codegraph
    local filter_repo="${3:-}"
    local filter_domain="${4:-}"

    local scoped=0
    if [ -n "$filter_repo" ] || [ -n "$filter_domain" ]; then
        scoped=1
    fi
    if [ "$use_cg" -eq 1 ] && [ "$scoped" -eq 0 ]; then
        log_err "$TXT_GRAPH_CG_SCOPE_REQUIRED"
        exit 1
    fi

    local db
    db=$(graph_db_path "$ACTIVE_PROJECT_NAME")
    graph_db_init "$db"

    GRAPH_IGNORE_GLOBS=()
    local g
    while IFS= read -r g; do
        [ -n "$g" ] && GRAPH_IGNORE_GLOBS+=("$g")
    done < <(jq -r --arg p "$ACTIVE_PROJECT_NAME" '.projects[$p].ignore // [] | .[]' "$MARS_CONFIG_FILE" 2>/dev/null)

    local now_ts
    now_ts=$(utc_now)

    local service_repos=()
    GRAPH_ALL_SERVICES=()
    local repo repo_path lang role branch has_cg in_scope
    local i=0
    : > "${db}.scope"
    : > "${db}.services"
    while [ "$i" -lt "${#ACTIVE_REPOS[@]}" ]; do
        repo="${ACTIVE_REPOS[$i]}"
        repo_path="$ACTIVE_ROOT_DIR/${ACTIVE_REPO_PATHS[$i]}"
        branch="${ACTIVE_REPO_BRANCHES[$i]}"
        i=$((i + 1))
        [ -d "$repo_path" ] || continue

        role="service"
        if [ -n "$ACTIVE_CONVENTION_ABS" ] && [ "$repo_path" = "$ACTIVE_CONVENTION_ABS" ]; then
            role="convention"
        elif _graph_repo_ignored "$repo"; then
            role="ignored"
        fi
        [ "$role" = "service" ] && GRAPH_ALL_SERVICES+=("$repo")

        in_scope=1
        repo_matches_filters "$repo" "$filter_repo" "$filter_domain" || in_scope=0
        [ "$in_scope" -eq 1 ] || continue
        echo "$repo" >> "${db}.scope"

        if [ "$role" = "service" ] && [ "$use_cg" -eq 1 ] && codegraph_is_available; then
            if [ "$mode" = "init" ]; then
                codegraph_init_repo "$repo_path"
            else
                codegraph_sync_repo "$repo_path"
            fi
        fi

        lang=$(detect_service_language "$repo_path")
        has_cg=0
        if codegraph_is_indexed "$repo_path"; then
            has_cg=1
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$repo" "$repo_path" "$lang" "$role" "$branch" "$has_cg" >> "${db}.services"
        if [ "$role" = "service" ]; then
            service_repos+=("$repo")
        fi
    done

    if [ "$scoped" -eq 1 ]; then
        graph_db_reset_scope_data "$db" "${db}.scope"
    else
        graph_db_reset_scan_data "$db"
    fi
    if [ -s "${db}.services" ]; then
        awk -F'\t' -v ts="$now_ts" '
            function esc(s) { gsub(/\047/, "\047\047", s); return s }
            BEGIN { print "BEGIN TRANSACTION;" }
            { printf "INSERT OR REPLACE INTO services(name, path, language, role, default_branch, has_codegraph, last_scanned_at) VALUES (\047%s\047, \047%s\047, \047%s\047, \047%s\047, \047%s\047, %d, \047%s\047);\n", esc($1), esc($2), esc($3), esc($4), esc($5), $6, esc(ts) }
            END { print "COMMIT;" }' "${db}.services" | sqlite3 "$db"
    fi
    rm -f "${db}.services" "${db}.scope"

    if [ "${#service_repos[@]}" -gt 0 ]; then
        log_info "Scanning cross-service HTTP/REST relations..."
        scan_http_relations "$db" "$ACTIVE_ROOT_DIR" "${service_repos[@]}"

        log_info "Scanning cross-service gRPC/Protobuf relations..."
        scan_grpc_relations "$db" "$ACTIVE_ROOT_DIR" "${service_repos[@]}"

        log_info "Scanning cross-service Event/Topic relations..."
        scan_event_relations "$db" "$ACTIVE_ROOT_DIR" "${service_repos[@]}"

        log_info "Scanning gateway routes..."
        scan_gateway_relations "$db" "${service_repos[@]}"

        log_info "Scanning cross-service Package/SDK dependencies..."
        scan_package_relations "$db" "$ACTIVE_ROOT_DIR" "${service_repos[@]}"
    fi

    apply_graph_overrides "$db" "$ACTIVE_PROJECT_NAME"
    graph_db_set_meta "$db" "project" "$ACTIVE_PROJECT_NAME"
    graph_db_set_meta "$db" "root" "$ACTIVE_ROOT_DIR"
    graph_db_set_meta "$db" "last_scan" "$now_ts"

    local ep_cnt edge_cnt
    ep_cnt=$(sqlite3 "$db" "SELECT COUNT(*) FROM endpoints;")
    edge_cnt=$(sqlite3 "$db" "SELECT COUNT(*) FROM edges;")
    log_ok "Knowledge Graph ready for '${ACTIVE_PROJECT_NAME}': ${#service_repos[@]} services, ${ep_cnt} endpoints/topics/packages, ${edge_cnt} cross-service edges."
}

run_graph_help() {
    echo -e "${BLUE}Usage: mars graph <subcommand> [options]${NC}"
    echo ""
    echo "Subcommands:"
    echo "  init [-i <p>] [--domain <d>|-r <repo>] [--codegraph]  Build cross-service SQLite graph (CodeGraph only with --codegraph + scope)"
    echo "  sync [-i <p>] [--domain <d>|-r <repo>] [--codegraph]  Refresh cross-service SQLite graph"
    echo "  status [-i <project>]                            Show graph statistics and indexed services"
    echo "  deps <service> [-i <project>] [--json]           Show upstream callers & downstream dependencies"
    echo "  impact <service> [--depth N] [-i <p>] [--json]   Show transitive blast radius if <service> changes"
    echo "  query <keyword> [-i <project>]                   Search endpoints, topics, RPCs, and cross-service edges"
    echo "  explore <query> [-r <repo>] [-i <project>]       Run CodeGraph explore + cross-service context"
    echo "  link <src> <dst> [-t <type>] [-d <detail>]       Add persistent manual/agent cross-service edge"
    echo "  unlink <src> <dst> [-d <detail>]                 Remove/suppress a cross-service edge"
    echo "  export [--format mermaid|json|dot] [-o <file>]   Export cross-service graph"
}

run_graph_cmd() {
    require_cmd "sqlite3" "Install sqlite3 to use MARS Knowledge Graph." || exit 1

    local subcmd="${1:-help}"
    shift || true

    local target_project=""
    local filter_repo=""
    local skip_cg=0
    local use_cg=0
    local filter_domain=""
    local as_json=0
    local depth=3
    local fmt="mermaid"
    local out_file=""
    local link_type="manual"
    local link_detail=""
    local positional=()

    while [ $# -gt 0 ]; do
        case "$1" in
            -i|-I|-inventory|--project) target_project="$2"; shift 2 ;;
            -r|-repo|--repo)            filter_repo="$2"; shift 2 ;;
            --no-codegraph)             skip_cg=1; shift ;;
            --codegraph)                use_cg=1; shift ;;
            -domain|--domain)           filter_domain="$2"; shift 2 ;;
            --json)                     as_json=1; shift ;;
            --depth)                    depth="$2"; shift 2 ;;
            -f|--format)                fmt="$2"; shift 2 ;;
            -o|--out|--output)          out_file="$2"; shift 2 ;;
            -t|--type)                  link_type="$2"; shift 2 ;;
            -d|--detail)                link_detail="$2"; shift 2 ;;
            *)                          positional+=("$1"); shift ;;
        esac
    done

    case "$subcmd" in
        init)
            resolve_project_or_context "$target_project" || exit 1
            _graph_run_full_scan "init" "$use_cg" "$filter_repo" "$filter_domain"
            ;;
        sync)
            resolve_project_or_context "$target_project" || exit 1
            _graph_run_full_scan "sync" "$use_cg" "$filter_repo" "$filter_domain"
            ;;
        status)
            resolve_project_or_context "$target_project" || exit 1
            graph_show_status "$ACTIVE_PROJECT_NAME"
            ;;
        deps)
            resolve_project_or_context "$target_project" || exit 1
            local svc="${positional[0]:-$ACTIVE_CURRENT_REPO}"
            if [ -z "$svc" ]; then
                log_err "Specify a service name: mars graph deps <service>"
                exit 1
            fi
            graph_show_deps "$ACTIVE_PROJECT_NAME" "$svc" "$as_json"
            ;;
        impact)
            resolve_project_or_context "$target_project" || exit 1
            local svc="${positional[0]:-$ACTIVE_CURRENT_REPO}"
            if [ -z "$svc" ]; then
                log_err "Specify a service name: mars graph impact <service>"
                exit 1
            fi
            graph_show_impact "$ACTIVE_PROJECT_NAME" "$svc" "$depth" "$as_json"
            ;;
        query)
            resolve_project_or_context "$target_project" || exit 1
            local kw="${positional[0]:-}"
            if [ -z "$kw" ]; then
                log_err "Specify a search keyword: mars graph query <keyword>"
                exit 1
            fi
            graph_search_query "$ACTIVE_PROJECT_NAME" "$kw"
            ;;
        explore)
            resolve_project_or_context "$target_project" || exit 1
            local q="${positional[*]:-}"
            if [ -z "$q" ]; then
                log_err "Specify a query: mars graph explore <query> [-r <repo>]"
                exit 1
            fi
            local repo="${filter_repo:-$ACTIVE_CURRENT_REPO}"
            if [ -n "$repo" ] && [ -d "$(active_repo_path "$repo")" ]; then
                echo -e "${BLUE}=== Layer 1: CodeGraph Explore (${repo}) ===${NC}"
                codegraph_explore_repo "$(active_repo_path "$repo")" "$q" || true
                echo ""
                echo -e "${BLUE}=== Layer 2: Cross-Service Context (${repo}) ===${NC}"
                graph_show_deps "$ACTIVE_PROJECT_NAME" "$repo" 0 || true
            else
                graph_search_query "$ACTIVE_PROJECT_NAME" "$q"
            fi
            ;;
        link)
            resolve_project_or_context "$target_project" || exit 1
            local src="${positional[0]:-}"
            local dst="${positional[1]:-}"
            if [ -z "$src" ] || [ -z "$dst" ]; then
                log_err "Usage: mars graph link <src_service> <dst_service> [-t <type>] [-d <detail>]"
                exit 1
            fi
            local det="${link_detail:-manual-link}"
            graph_override_add_link "$ACTIVE_PROJECT_NAME" "$src" "$dst" "$link_type" "$det"
            local db
            db=$(graph_db_path "$ACTIVE_PROJECT_NAME")
            if [ -f "$db" ]; then
                graph_db_upsert_edge "$db" "$src" "$dst" "$link_type" "$det" "overrides.json" "manual" "override"
            fi
            log_ok "Linked ${src} --[${link_type}: ${det}]--> ${dst} (saved in overrides.json)."
            ;;
        unlink)
            resolve_project_or_context "$target_project" || exit 1
            local src="${positional[0]:-}"
            local dst="${positional[1]:-}"
            if [ -z "$src" ] || [ -z "$dst" ]; then
                log_err "Usage: mars graph unlink <src_service> <dst_service> [-d <detail>]"
                exit 1
            fi
            graph_override_remove_link "$ACTIVE_PROJECT_NAME" "$src" "$dst" "$link_detail"
            local db
            db=$(graph_db_path "$ACTIVE_PROJECT_NAME")
            if [ -f "$db" ]; then
                apply_graph_overrides "$db" "$ACTIVE_PROJECT_NAME"
            fi
            log_ok "Unlinked ${src} -> ${dst} (recorded in overrides.json)."
            ;;
        export)
            resolve_project_or_context "$target_project" || exit 1
            graph_export "$ACTIVE_PROJECT_NAME" "$fmt" "$out_file"
            ;;
        help|-h|--help|*)
            run_graph_help
            ;;
    esac
}
