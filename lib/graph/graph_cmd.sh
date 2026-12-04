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
# shellcheck source=lib/graph/scanners/overrides.sh
source "$MARS_ROOT/lib/graph/scanners/overrides.sh"
# shellcheck source=lib/graph/query.sh
source "$MARS_ROOT/lib/graph/query.sh"

_graph_run_full_scan() {
    local mode="$1"        # init | sync
    local skip_cg="$2"     # 0 | 1

    local db
    db=$(graph_db_path "$ACTIVE_PROJECT_NAME")
    graph_db_init "$db"
    graph_db_reset_scan_data "$db"

    local now_ts
    now_ts=$(utc_now)

    local service_repos=()
    local repo repo_path lang role branch has_cg
    for repo in "${ACTIVE_REPOS[@]}"; do
        repo_path="$ACTIVE_ROOT_DIR/$repo"
        [ -d "$repo_path" ] || continue

        role="service"
        if [ -n "$ACTIVE_CONVENTION_DIR" ] && [ "$repo" = "$ACTIVE_CONVENTION_DIR" ]; then
            role="convention"
        fi

        if [ "$role" = "service" ] && [ "$skip_cg" -eq 0 ] && codegraph_is_available; then
            if [ "$mode" = "init" ]; then
                codegraph_init_repo "$repo_path"
            else
                codegraph_sync_repo "$repo_path"
            fi
        fi

        lang=$(detect_service_language "$repo_path")
        branch=$(resolve_target_branch "$ACTIVE_PROJECT_NAME" "$repo")
        has_cg=0
        if codegraph_is_indexed "$repo_path"; then
            has_cg=1
        fi

        graph_db_upsert_service "$db" "$repo" "$repo_path" "$lang" "$role" "$branch" "$has_cg" "$now_ts"
        if [ "$role" = "service" ]; then
            service_repos+=("$repo")
        fi
    done

    if [ "${#service_repos[@]}" -gt 0 ]; then
        log_info "Scanning cross-service HTTP/REST relations..."
        scan_http_relations "$db" "$ACTIVE_ROOT_DIR" "${service_repos[@]}"

        log_info "Scanning cross-service gRPC/Protobuf relations..."
        scan_grpc_relations "$db" "$ACTIVE_ROOT_DIR" "${service_repos[@]}"

        log_info "Scanning cross-service Event/Topic relations..."
        scan_event_relations "$db" "$ACTIVE_ROOT_DIR" "${service_repos[@]}"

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
    echo "  init [-i <project>] [--no-codegraph]                          Initialize local CodeGraph + Cross-Service SQLite graph"
    echo "  sync [-i <project>] [--no-codegraph]                          Refresh CodeGraph + Cross-Service SQLite graph"
    echo "  status [-i <project>]                                         Show graph statistics and indexed services"
    echo "  deps <service> [--filter <kw>] [-t <type>] [-i <p>] [--json]  Show upstream callers & downstream dependencies"
    echo "  impact <service> [--depth N] [--filter <kw>] [-t <type>] [--json]  Show transitive blast radius if <service> changes"
    echo "  query <keyword> [--service <svc>] [-t <type>] [--limit N] [--json] Search endpoints, topics, RPCs, and cross-service edges"
    echo "  explore <query> [-r <repo>] [-i <project>]                    Run CodeGraph explore + query-filtered cross-service context"
    echo "  link <src> <dst> [-t <type>] [-d <detail>]                    Add persistent manual/agent cross-service edge"
    echo "  unlink <src> <dst> [-d <detail>]                              Remove/suppress a cross-service edge"
    echo "  export [--format mermaid|json|dot] [-o <file>]                Export cross-service graph"
}

run_graph_cmd() {
    require_cmd "sqlite3" "Install sqlite3 to use MARS Knowledge Graph." || exit 1

    local subcmd="${1:-help}"
    shift || true

    local target_project=""
    local filter_repo=""
    local filter_service=""
    local filter_kw=""
    local filter_type=""
    local limit=25
    local skip_cg=0
    local as_json=0
    local depth=3
    local fmt="mermaid"
    local out_file=""
    local link_detail=""
    local positional=()

    while [ $# -gt 0 ]; do
        case "$1" in
            -i|-I|-inventory|--project) target_project="$2"; shift 2 ;;
            -r|-repo|--repo)            filter_repo="$2"; shift 2 ;;
            --service|-s)               filter_service="$2"; shift 2 ;;
            --filter|--query|-q)        filter_kw="$2"; shift 2 ;;
            --limit)                    limit="$2"; shift 2 ;;
            --no-codegraph)             skip_cg=1; shift ;;
            --json)                     as_json=1; shift ;;
            --depth)                    depth="$2"; shift 2 ;;
            -f|--format)                fmt="$2"; shift 2 ;;
            -o|--out|--output)          out_file="$2"; shift 2 ;;
            -t|--type)                  filter_type="$2"; shift 2 ;;
            -d|--detail)                link_detail="$2"; shift 2 ;;
            *)                          positional+=("$1"); shift ;;
        esac
    done

    case "$subcmd" in
        init)
            resolve_project_or_context "$target_project" || exit 1
            _graph_run_full_scan "init" "$skip_cg"
            ;;
        sync)
            resolve_project_or_context "$target_project" || exit 1
            _graph_run_full_scan "sync" "$skip_cg"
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
            graph_show_deps "$ACTIVE_PROJECT_NAME" "$svc" "$as_json" "$filter_kw" "$filter_type"
            ;;
        impact)
            resolve_project_or_context "$target_project" || exit 1
            local svc="${positional[0]:-$ACTIVE_CURRENT_REPO}"
            if [ -z "$svc" ]; then
                log_err "Specify a service name: mars graph impact <service>"
                exit 1
            fi
            graph_show_impact "$ACTIVE_PROJECT_NAME" "$svc" "$depth" "$as_json" "$filter_kw" "$filter_type"
            ;;
        query)
            resolve_project_or_context "$target_project" || exit 1
            local kw="${positional[*]:-}"
            if [ -z "$kw" ]; then
                log_err "Specify a search keyword: mars graph query <keyword>"
                exit 1
            fi
            graph_search_query "$ACTIVE_PROJECT_NAME" "$kw" "${filter_service:-$filter_repo}" "$filter_type" "$limit" "$as_json"
            ;;
        explore)
            resolve_project_or_context "$target_project" || exit 1
            local q="${positional[*]:-}"
            if [ -z "$q" ]; then
                log_err "Specify a query: mars graph explore <query> [-r <repo>]"
                exit 1
            fi
            local repo="${filter_repo:-$ACTIVE_CURRENT_REPO}"
            if [ -n "$repo" ] && [ -d "$ACTIVE_ROOT_DIR/$repo" ]; then
                echo -e "${BLUE}=== Layer 1: CodeGraph Explore (${repo}) ===${NC}"
                codegraph_explore_repo "$ACTIVE_ROOT_DIR/$repo" "$q" || true
                echo ""
                echo -e "${BLUE}=== Layer 2: Relevant Cross-Service Context (${repo} | query: '${q}') ===${NC}"
                local filtered_json up_n down_n
                filtered_json=$(graph_show_deps "$ACTIVE_PROJECT_NAME" "$repo" 1 "$q" "$filter_type" 2>/dev/null || echo "")
                up_n=$(printf '%s' "$filtered_json" | jq -r '.upstream_callers | length' 2>/dev/null || echo "0")
                down_n=$(printf '%s' "$filtered_json" | jq -r '.downstream_dependencies | length' 2>/dev/null || echo "0")
                if [ "${up_n:-0}" -gt 0 ] || [ "${down_n:-0}" -gt 0 ]; then
                    graph_show_deps "$ACTIVE_PROJECT_NAME" "$repo" 0 "$q" "$filter_type" || true
                else
                    echo -e "  ${DIM}(no cross-service edges matching '${q}' for ${repo}; run 'mars graph deps ${repo}' for full dependencies)${NC}"
                fi
            else
                graph_search_query "$ACTIVE_PROJECT_NAME" "$q" "$filter_service" "$filter_type" "$limit" "$as_json"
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
            local link_type="${filter_type:-manual}"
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
