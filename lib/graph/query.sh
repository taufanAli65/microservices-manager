#!/usr/bin/env bash
# MARS Knowledge Graph Query, Impact Analysis & Export Engine

graph_require_db() {
    local db="$1"
    if [ ! -f "$db" ]; then
        log_err "Knowledge graph DB not found ($db). Run 'mars graph init' first."
        return 1
    fi
    return 0
}

graph_show_status() {
    local project="$1"
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local svc_count ep_count edge_count cg_count last_scan
    svc_count=$(sqlite3 "$db" "SELECT COUNT(*) FROM services;")
    cg_count=$(sqlite3 "$db" "SELECT COUNT(*) FROM services WHERE has_codegraph = 1;")
    ep_count=$(sqlite3 "$db" "SELECT COUNT(*) FROM endpoints;")
    edge_count=$(sqlite3 "$db" "SELECT COUNT(*) FROM edges;")
    last_scan=$(sqlite3 "$db" "SELECT value FROM meta WHERE key = 'last_scan';" 2>/dev/null || echo "unknown")

    echo -e "${BLUE}=== MARS Knowledge Graph Status: ${project} ===${NC}"
    echo -e "  Database   : ${DIM}${db}${NC}"
    echo -e "  Last Scan  : ${WHITE}${last_scan}${NC}"
    echo -e "  Services   : ${CYAN}${svc_count}${NC} (CodeGraph indexed: ${GREEN}${cg_count}${NC})"
    echo -e "  Endpoints  : ${YELLOW}${ep_count}${NC}"
    echo -e "  Edges      : ${MAGENTA}${edge_count}${NC}"
    echo ""

    if [ "$edge_count" -gt 0 ]; then
        echo -e "  ${BOLD}Edges by Type:${NC}"
        local rtype rcnt
        while IFS=$'\t' read -r rtype rcnt; do
            printf "    %-16s : %s\n" "$rtype" "$rcnt"
        done < <(sqlite3 -separator $'\t' "$db" "SELECT relation_type, COUNT(*) FROM edges GROUP BY relation_type ORDER BY COUNT(*) DESC;")
        echo ""
    fi

    echo -e "  ${BOLD}Indexed Services:${NC}"
    local s_name s_lang s_role s_cg
    while IFS=$'\t' read -r s_name s_lang s_role s_cg; do
        local cg_badge="${DIM}[no-codegraph]${NC}"
        [ "$s_cg" = "1" ] && cg_badge="${GREEN}[codegraph]${NC}"
        printf "    ${CYAN}%-26s${NC} %-12s %-11s %b\n" "$s_name" "$s_lang" "($s_role)" "$cg_badge"
    done < <(sqlite3 -separator $'\t' "$db" "SELECT name, language, role, has_codegraph FROM services ORDER BY name;")
}

# Helper: split query string into whitespace-delimited tokens (one per line)
_graph_query_tokens() {
    local raw="$1"
    printf '%s\n' "$raw" | tr -s '[:space:]' '\n' | awk 'NF > 0 { print }'
}

# Helper: build SQL predicate requiring all tokens of $1 to match given SQL expression $2
_graph_sql_tokens_and_clause() {
    local raw="$1"
    local expr="$2"
    local clause="" tok tok_e
    while IFS= read -r tok; do
        [ -z "$tok" ] && continue
        tok_e=$(sql_escape "$tok")
        if [ -n "$clause" ]; then
            clause="${clause} AND (${expr} LIKE '%${tok_e}%')"
        else
            clause="(${expr} LIKE '%${tok_e}%')"
        fi
    done < <(_graph_query_tokens "$raw")
    printf '%s' "$clause"
}

# Helper: build SQL predicate requiring at least one token of $1 to match given SQL expression $2
_graph_sql_tokens_any_clause() {
    local raw="$1"
    local expr="$2"
    local clause="" tok tok_e
    while IFS= read -r tok; do
        [ -z "$tok" ] && continue
        tok_e=$(sql_escape "$tok")
        if [ -n "$clause" ]; then
            clause="${clause} OR (${expr} LIKE '%${tok_e}%')"
        else
            clause="(${expr} LIKE '%${tok_e}%')"
        fi
    done < <(_graph_query_tokens "$raw")
    if [ -n "$clause" ]; then
        printf '(%s)' "$clause"
    fi
}

# Helper: build SQL integer expression counting how many tokens match given SQL expression $2
_graph_sql_tokens_hit_count() {
    local raw="$1"
    local expr="$2"
    local sum_expr="" tok tok_e
    while IFS= read -r tok; do
        [ -z "$tok" ] && continue
        tok_e=$(sql_escape "$tok")
        if [ -n "$sum_expr" ]; then
            sum_expr="${sum_expr} + (CASE WHEN ${expr} LIKE '%${tok_e}%' THEN 1 ELSE 0 END)"
        else
            sum_expr="(CASE WHEN ${expr} LIKE '%${tok_e}%' THEN 1 ELSE 0 END)"
        fi
    done < <(_graph_query_tokens "$raw")
    printf '%s' "${sum_expr:-0}"
}

graph_show_deps() {
    local project="$1"
    local service="$2"
    local as_json="${3:-0}"
    local filter_kw="${4:-}"
    local filter_type="${5:-}"
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local s_e
    s_e=$(sql_escape "$service")

    local up_where="target_service = '$s_e'"
    local down_where="source_service = '$s_e'"

    if [ -n "$filter_type" ]; then
        local t_e
        t_e=$(sql_escape "$filter_type")
        up_where="${up_where} AND relation_type = '$t_e'"
        down_where="${down_where} AND relation_type = '$t_e'"
    fi

    if [ -n "$filter_kw" ]; then
        # Match against detail, relation_type, and the PEER service (not the queried service itself)
        local up_tok down_tok
        up_tok=$(_graph_sql_tokens_and_clause "$filter_kw" "(detail || ' ' || relation_type || ' ' || source_service)")
        down_tok=$(_graph_sql_tokens_and_clause "$filter_kw" "(detail || ' ' || relation_type || ' ' || target_service)")
        [ -n "$up_tok" ] && up_where="${up_where} AND ${up_tok}"
        [ -n "$down_tok" ] && down_where="${down_where} AND ${down_tok}"
    fi

    if [ "$as_json" -eq 1 ]; then
        local upstream_json downstream_json
        upstream_json=$(sqlite3 -separator $'\t' "$db" \
            "SELECT source_service, relation_type, detail, confidence, origin FROM edges WHERE ${up_where} ORDER BY source_service, relation_type, detail;" \
            | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {service: .[0], type: .[1], detail: .[2], confidence: .[3], origin: .[4]})')
        downstream_json=$(sqlite3 -separator $'\t' "$db" \
            "SELECT target_service, relation_type, detail, confidence, origin FROM edges WHERE ${down_where} ORDER BY target_service, relation_type, detail;" \
            | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {service: .[0], type: .[1], detail: .[2], confidence: .[3], origin: .[4]})')

        jq -n \
            --arg project "$project" \
            --arg service "$service" \
            --arg filter "$filter_kw" \
            --arg type "$filter_type" \
            --argjson upstream "$upstream_json" \
            --argjson downstream "$downstream_json" \
            '{project: $project, service: $service, filter: $filter, type: $type, upstream_callers: $upstream, downstream_dependencies: $downstream}'
        return 0
    fi

    local filter_label=""
    [ -n "$filter_kw" ] && filter_label="${filter_label} filter='${filter_kw}'"
    [ -n "$filter_type" ] && filter_label="${filter_label} type='${filter_type}'"

    echo -e "${BLUE}=== Cross-Service Dependencies: ${service} (${project})${filter_label} ===${NC}"
    echo -e "${YELLOW}Upstream (services calling/depending on ${service}):${NC}"
    local u_cnt=0 src rtype det conf orig
    while IFS=$'\t' read -r src rtype det conf orig; do
        [ -z "$src" ] && continue
        u_cnt=$((u_cnt + 1))
        printf "  ${CYAN}%s${NC} --[%s: %s]--> ${WHITE}%s${NC} ${DIM}(%s/%s)${NC}\n" "$src" "$rtype" "$det" "$service" "$conf" "$orig"
    done < <(sqlite3 -separator $'\t' "$db" "SELECT source_service, relation_type, detail, confidence, origin FROM edges WHERE ${up_where} ORDER BY source_service, relation_type, detail;")
    [ "$u_cnt" -eq 0 ] && echo -e "  ${DIM}(none)${NC}"

    echo ""
    echo -e "${GREEN}Downstream (services called/used by ${service}):${NC}"
    local d_cnt=0 dst
    while IFS=$'\t' read -r dst rtype det conf orig; do
        [ -z "$dst" ] && continue
        d_cnt=$((d_cnt + 1))
        printf "  ${WHITE}%s${NC} --[%s: %s]--> ${CYAN}%s${NC} ${DIM}(%s/%s)${NC}\n" "$service" "$rtype" "$det" "$dst" "$conf" "$orig"
    done < <(sqlite3 -separator $'\t' "$db" "SELECT target_service, relation_type, detail, confidence, origin FROM edges WHERE ${down_where} ORDER BY target_service, relation_type, detail;")
    [ "$d_cnt" -eq 0 ] && echo -e "  ${DIM}(none)${NC}"
    return 0
}

# Recursive CTE BFS traversal: find all services transitively impacted if <service> changes
# If A depends on B (edge A -> B), changing B impacts A!
# Also for event_flow: if B publishes to A (edge B -> A), changing B's event impacts A!
# Optional filter_kw scopes hop-1 seed edges to matching detail/peer/type; filter_type restricts relation_type across hops.
graph_show_impact() {
    local project="$1"
    local service="$2"
    local max_depth="${3:-3}"
    local as_json="${4:-0}"
    local filter_kw="${5:-}"
    local filter_type="${6:-}"
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local s_e
    s_e=$(sql_escape "$service")

    local seed_extra="" rec_extra=""
    if [ -n "$filter_type" ]; then
        local t_e
        t_e=$(sql_escape "$filter_type")
        seed_extra="${seed_extra} AND relation_type = '$t_e'"
        rec_extra="${rec_extra} AND e.relation_type = '$t_e'"
    fi

    if [ -n "$filter_kw" ]; then
        local seed_tok
        seed_tok=$(_graph_sql_tokens_and_clause "$filter_kw" "(detail || ' ' || relation_type || ' ' || CASE WHEN relation_type = 'event_flow' AND source_service = '$s_e' THEN target_service ELSE source_service END)")
        [ -n "$seed_tok" ] && seed_extra="${seed_extra} AND ${seed_tok}"
    fi

    local sql_query="
    WITH RECURSIVE impacted(svc, depth, path, via) AS (
        SELECT
            CASE
                WHEN relation_type = 'event_flow' AND source_service = '$s_e' THEN target_service
                ELSE source_service
            END AS svc,
            1 AS depth,
            '$s_e -> ' || CASE
                WHEN relation_type = 'event_flow' AND source_service = '$s_e' THEN target_service
                ELSE source_service
            END AS path,
            relation_type || ':' || detail AS via
        FROM edges
        WHERE ((target_service = '$s_e' AND relation_type != 'event_flow')
           OR (source_service = '$s_e' AND relation_type = 'event_flow'))
          ${seed_extra}

        UNION

        SELECT
            CASE
                WHEN e.relation_type = 'event_flow' AND e.source_service = i.svc THEN e.target_service
                ELSE e.source_service
            END AS svc,
            i.depth + 1 AS depth,
            i.path || ' -> ' || CASE
                WHEN e.relation_type = 'event_flow' AND e.source_service = i.svc THEN e.target_service
                ELSE e.source_service
            END AS path,
            e.relation_type || ':' || e.detail AS via
        FROM edges e
        JOIN impacted i
          ON (e.target_service = i.svc AND e.relation_type != 'event_flow')
          OR (e.source_service = i.svc AND e.relation_type = 'event_flow')
        WHERE i.depth < $max_depth
          ${rec_extra}
          AND instr(i.path, CASE
                WHEN e.relation_type = 'event_flow' AND e.source_service = i.svc THEN e.target_service
                ELSE e.source_service
              END) = 0
    )
    SELECT svc, MIN(depth) AS min_depth, path, via
    FROM impacted
    WHERE svc != '$s_e'
    GROUP BY svc
    ORDER BY min_depth ASC, svc ASC;
    "

    if [ "$as_json" -eq 1 ]; then
        sqlite3 -separator $'\t' "$db" "$sql_query" \
            | jq -R -s --arg project "$project" --arg service "$service" --arg filter "$filter_kw" --arg type "$filter_type" --argjson depth "$max_depth" \
                '{
                    project: $project,
                    changed_service: $service,
                    max_depth: $depth,
                    filter: $filter,
                    type: $type,
                    impacted_services: (split("\n") | map(select(length > 0) | split("\t") | {service: .[0], hop: (.[1] | tonumber), path: .[2], via: .[3]}))
                }'
        return 0
    fi

    local filter_label=""
    [ -n "$filter_kw" ] && filter_label="${filter_label}, filter: '${filter_kw}'"
    [ -n "$filter_type" ] && filter_label="${filter_label}, type: '${filter_type}'"

    echo -e "${BLUE}=== Cross-Service Blast Radius if '${service}' Changes (max depth: ${max_depth}${filter_label}) ===${NC}"
    local cnt=0 imp_svc hop path via
    while IFS=$'\t' read -r imp_svc hop path via; do
        [ -z "$imp_svc" ] && continue
        cnt=$((cnt + 1))
        printf "  ${RED}[hop %s]${NC} ${CYAN}%-24s${NC} via ${YELLOW}%s${NC} ${DIM}(%s)${NC}\n" "$hop" "$imp_svc" "$via" "$path"
    done < <(sqlite3 -separator $'\t' "$db" "$sql_query")

    if [ "$cnt" -eq 0 ]; then
        echo -e "  ${GREEN}No impacted sibling services detected.${NC}"
    fi
    return 0
}

graph_search_query() {
    local project="$1"
    local keyword="$2"
    local filter_service="${3:-}"
    local filter_type="${4:-}"
    local limit="${5:-25}"
    local as_json="${6:-0}"
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local k_e
    k_e=$(sql_escape "$keyword")

    local ep_scope="" edge_scope=""
    if [ -n "$filter_service" ]; then
        local fs_e
        fs_e=$(sql_escape "$filter_service")
        ep_scope="${ep_scope} AND service = '$fs_e'"
        edge_scope="${edge_scope} AND (source_service = '$fs_e' OR target_service = '$fs_e')"
    fi
    if [ -n "$filter_type" ]; then
        local ft_e
        ft_e=$(sql_escape "$filter_type")
        edge_scope="${edge_scope} AND relation_type = '$ft_e'"
        case "$filter_type" in
            http_call)   ep_scope="${ep_scope} AND protocol = 'http'" ;;
            grpc_call)   ep_scope="${ep_scope} AND protocol = 'grpc'" ;;
            event_flow)  ep_scope="${ep_scope} AND protocol IN ('event_pub', 'event_sub')" ;;
            package_dep) ep_scope="${ep_scope} AND protocol = 'package'" ;;
            *)           ep_scope="${ep_scope} AND protocol LIKE '%${ft_e}%'" ;;
        esac
    fi

    # Build multi-token predicates & detail-first relevance scoring
    local ep_all_tok ep_ident_any ep_ident_hits ep_svc_hits
    ep_all_tok=$(_graph_sql_tokens_and_clause "$keyword" "(identifier || ' ' || method || ' ' || protocol || ' ' || service)")
    ep_ident_any=$(_graph_sql_tokens_any_clause "$keyword" "(identifier || ' ' || method)")
    ep_ident_hits=$(_graph_sql_tokens_hit_count "$keyword" "(identifier || ' ' || method)")
    ep_svc_hits=$(_graph_sql_tokens_hit_count "$keyword" "service")

    local edge_all_tok edge_det_any edge_det_hits edge_svc_hits
    edge_all_tok=$(_graph_sql_tokens_and_clause "$keyword" "(detail || ' ' || relation_type || ' ' || source_service || ' ' || target_service)")
    edge_det_any=$(_graph_sql_tokens_any_clause "$keyword" "detail")
    edge_det_hits=$(_graph_sql_tokens_hit_count "$keyword" "detail")
    edge_svc_hits=$(_graph_sql_tokens_hit_count "$keyword" "(source_service || ' ' || target_service)")

    local ep_score="(CASE WHEN lower(identifier) = lower('$k_e') THEN 100 ELSE 0 END) + (CASE WHEN identifier LIKE '%$k_e%' THEN 50 ELSE 0 END) + (${ep_ident_hits}) * 25 + (${ep_svc_hits}) * 5"
    local edge_score="(CASE WHEN lower(detail) = lower('$k_e') THEN 100 ELSE 0 END) + (CASE WHEN detail LIKE '%$k_e%' THEN 50 ELSE 0 END) + (${edge_det_hits}) * 25 + (CASE WHEN confidence IN ('high', 'manual') THEN 10 ELSE 0 END) + (${edge_svc_hits}) * 5"

    # Primary endpoints query: must match all tokens AND at least one token in identifier/method
    local ep_rows=""
    ep_rows=$(sqlite3 -separator $'\t' "$db" \
        "SELECT service, protocol, identifier, method, file_path, line_num, (${ep_score}) AS score
         FROM endpoints
         WHERE ${ep_all_tok} AND ${ep_ident_any} ${ep_scope}
         ORDER BY score DESC, service ASC, protocol ASC, identifier ASC
         LIMIT ${limit};")

    # Fallback endpoints query only when no identifier-level match exists (e.g. searching a service name)
    if [ -z "$ep_rows" ]; then
        ep_rows=$(sqlite3 -separator $'\t' "$db" \
            "SELECT service, protocol, identifier, method, file_path, line_num, (${ep_score}) AS score
             FROM endpoints
             WHERE ${ep_all_tok} ${ep_scope}
             ORDER BY score DESC, service ASC, protocol ASC, identifier ASC
             LIMIT 10;")
    fi

    # Primary edges query: detail-first (prevents unrelated cross-domain edges from leaking when keyword matches a service name)
    local edge_rows="" edge_fallback=0
    edge_rows=$(sqlite3 -separator $'\t' "$db" \
        "SELECT source_service, target_service, relation_type, detail, source_file, confidence, (${edge_score}) AS score
         FROM edges
         WHERE ${edge_all_tok} AND ${edge_det_any} ${edge_scope}
         ORDER BY score DESC, source_service ASC, target_service ASC, detail ASC
         LIMIT ${limit};")

    # Fallback edges query only when no detail-level match exists (capped at 10)
    if [ -z "$edge_rows" ]; then
        edge_rows=$(sqlite3 -separator $'\t' "$db" \
            "SELECT source_service, target_service, relation_type, detail, source_file, confidence, (${edge_score}) AS score
             FROM edges
             WHERE ${edge_all_tok} ${edge_scope}
             ORDER BY score DESC, source_service ASC, target_service ASC, detail ASC
             LIMIT 10;")
        [ -n "$edge_rows" ] && edge_fallback=1
    fi

    if [ "$as_json" -eq 1 ]; then
        local ep_json edge_json
        ep_json=$(printf '%s\n' "$ep_rows" \
            | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {service: .[0], protocol: .[1], identifier: .[2], method: .[3], file_path: .[4], line_num: (.[5] | tonumber), score: (.[6] | tonumber)})')
        edge_json=$(printf '%s\n' "$edge_rows" \
            | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {source: .[0], target: .[1], type: .[2], detail: .[3], source_file: .[4], confidence: .[5], score: (.[6] | tonumber)})')
        jq -n \
            --arg project "$project" \
            --arg keyword "$keyword" \
            --arg service "$filter_service" \
            --arg type "$filter_type" \
            --argjson endpoints "$ep_json" \
            --argjson edges "$edge_json" \
            '{project: $project, keyword: $keyword, service: $service, type: $type, endpoints: $endpoints, edges: $edges}'
        return 0
    fi

    local scope_label=""
    [ -n "$filter_service" ] && scope_label="${scope_label} service='${filter_service}'"
    [ -n "$filter_type" ] && scope_label="${scope_label} type='${filter_type}'"

    echo -e "${BLUE}=== Knowledge Graph Search: '${keyword}' (${project})${scope_label} ===${NC}"

    echo -e "${YELLOW}Matching Endpoints / Topics / RPCs / Packages:${NC}"
    local e_cnt=0 svc proto ident meth fpath lnum _sc
    if [ -n "$ep_rows" ]; then
        while IFS=$'\t' read -r svc proto ident meth fpath lnum _sc; do
            [ -z "$svc" ] && continue
            e_cnt=$((e_cnt + 1))
            printf "  ${CYAN}%-22s${NC} [%-9s] %-7s ${WHITE}%s${NC} ${DIM}(%s:%s)${NC}\n" "$svc" "$proto" "$meth" "$ident" "$fpath" "$lnum"
        done <<< "$ep_rows"
    fi
    [ "$e_cnt" -eq 0 ] && echo -e "  ${DIM}(none)${NC}"

    echo ""
    if [ "$edge_fallback" -eq 1 ]; then
        echo -e "${GREEN}Matching Cross-Service Edges (service/type fallback, max 10):${NC}"
    else
        echo -e "${GREEN}Matching Cross-Service Edges:${NC}"
    fi
    local g_cnt=0 src dst rtype det sf conf
    if [ -n "$edge_rows" ]; then
        while IFS=$'\t' read -r src dst rtype det sf conf _sc; do
            [ -z "$src" ] && continue
            g_cnt=$((g_cnt + 1))
            printf "  ${CYAN}%s${NC} --[%s: %s]--> ${CYAN}%s${NC} ${DIM}(%s)${NC}\n" "$src" "$rtype" "$det" "$dst" "$sf"
        done <<< "$edge_rows"
    fi
    [ "$g_cnt" -eq 0 ] && echo -e "  ${DIM}(none)${NC}"
    return 0
}

graph_export() {
    local project="$1"
    local fmt="${2:-mermaid}"
    local out_file="${3:-}"
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local output=""
    case "$fmt" in
        mermaid)
            output="graph LR"$'\n'
            local s_name s_lang s_id
            while IFS=$'\t' read -r s_name s_lang; do
                [ -z "$s_name" ] && continue
                s_id=$(printf '%s' "$s_name" | tr -c 'a-zA-Z0-9_' '_')
                output+="    ${s_id}[\"${s_name} (${s_lang})\"]"$'\n'
            done < <(sqlite3 -separator $'\t' "$db" "SELECT name, language FROM services WHERE role != 'convention' ORDER BY name;")

            local src dst rtype det src_id dst_id safe_det
            while IFS=$'\t' read -r src dst rtype det; do
                [ -z "$src" ] && continue
                src_id=$(printf '%s' "$src" | tr -c 'a-zA-Z0-9_' '_')
                dst_id=$(printf '%s' "$dst" | tr -c 'a-zA-Z0-9_' '_')
                safe_det=$(printf '%s' "$det" | tr '"' "'")
                output+="    ${src_id} -->|\"${rtype}: ${safe_det}\"| ${dst_id}"$'\n'
            done < <(sqlite3 -separator $'\t' "$db" "SELECT source_service, target_service, relation_type, detail FROM edges ORDER BY source_service, target_service;")
            ;;
        dot)
            output="digraph \"${project}\" {"$'\n'"  rankdir=LR;"$'\n'
            local src dst rtype det safe_det
            while IFS=$'\t' read -r src dst rtype det; do
                [ -z "$src" ] && continue
                safe_det=$(printf '%s' "$det" | tr '"' "'")
                output+="  \"${src}\" -> \"${dst}\" [label=\"${rtype}: ${safe_det}\"];"$'\n'
            done < <(sqlite3 -separator $'\t' "$db" "SELECT source_service, target_service, relation_type, detail FROM edges ORDER BY source_service, target_service;")
            output+="}"$'\n'
            ;;
        json)
            local svcs_json edges_json
            svcs_json=$(sqlite3 -separator $'\t' "$db" \
                "SELECT name, language, role, default_branch, has_codegraph FROM services ORDER BY name;" \
                | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {name: .[0], language: .[1], role: .[2], default_branch: .[3], has_codegraph: (.[4] == "1")})')
            edges_json=$(sqlite3 -separator $'\t' "$db" \
                "SELECT source_service, target_service, relation_type, detail, source_file, confidence, origin FROM edges ORDER BY source_service, target_service;" \
                | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {source: .[0], target: .[1], type: .[2], detail: .[3], source_file: .[4], confidence: .[5], origin: .[6]})')
            output=$(jq -n --arg project "$project" --argjson services "$svcs_json" --argjson edges "$edges_json" \
                '{project: $project, services: $services, edges: $edges}')
            ;;
        *)
            log_err "Unsupported export format '$fmt'. Use: mermaid, json, or dot."
            return 1
            ;;
    esac

    if [ -n "$out_file" ]; then
        printf '%s\n' "$output" > "$out_file"
        log_ok "Exported graph ($fmt) to $out_file"
    else
        printf '%s\n' "$output"
    fi
}

# Helper: truncate comma-separated details to at most max_items and append (+N more)
_graph_format_capped_details() {
    local details="$1"
    local total="$2"
    local max_items="${3:-3}"
    printf '%s\n' "$details" | awk -F ', ' -v total="$total" -v cap="$max_items" '{
        out = ""
        n = (NF < cap ? NF : cap)
        for (i = 1; i <= n; i++) {
            out = (out == "" ? $i : out ", " $i)
        }
        rem = total - n
        if (rem > 0) {
            out = out " (+" rem " more)"
        }
        print out
    }'
}

# Compact grouped summary for mars agent context injection (high/manual confidence, capped at 3 details per pair)
graph_compact_summary_for_service() {
    local project="$1"
    local service="$2"
    local db
    db=$(graph_db_path "$project")
    [ -f "$db" ] || return 1

    local s_e
    s_e=$(sql_escape "$service")

    local up down
    up=$(sqlite3 -separator '|' "$db" \
        "SELECT source_service, relation_type, COUNT(*), GROUP_CONCAT(detail, ', ')
         FROM (
             SELECT source_service, relation_type, detail
             FROM edges
             WHERE target_service = '$s_e'
               AND confidence IN ('high', 'manual')
             ORDER BY source_service, relation_type, detail
         )
         GROUP BY source_service, relation_type
         ORDER BY source_service, relation_type;")
    down=$(sqlite3 -separator '|' "$db" \
        "SELECT target_service, relation_type, COUNT(*), GROUP_CONCAT(detail, ', ')
         FROM (
             SELECT target_service, relation_type, detail
             FROM edges
             WHERE source_service = '$s_e'
               AND confidence IN ('high', 'manual')
             ORDER BY target_service, relation_type, detail
         )
         GROUP BY target_service, relation_type
         ORDER BY target_service, relation_type;")

    if [ -n "$up" ]; then
        echo "  Upstream callers (depend on ${service}):"
        local a b cnt details capped
        while IFS='|' read -r a b cnt details; do
            if [ -n "$a" ]; then
                capped=$(_graph_format_capped_details "$details" "$cnt" 3)
                echo "    - ${a} --[${b} (${cnt})]--> ${service}: ${capped}"
            fi
        done <<< "$up"
    else
        echo "  Upstream callers: (none indexed)"
    fi

    if [ -n "$down" ]; then
        echo "  Downstream dependencies (${service} calls/uses):"
        local a b cnt details capped
        while IFS='|' read -r a b cnt details; do
            if [ -n "$a" ]; then
                capped=$(_graph_format_capped_details "$details" "$cnt" 3)
                echo "    - ${service} --[${b} (${cnt})]--> ${a}: ${capped}"
            fi
        done <<< "$down"
    else
        echo "  Downstream dependencies: (none indexed)"
    fi
    return 0
}
