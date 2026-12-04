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
    svc_count=$(sqlite3 "$db" "SELECT COUNT(*) FROM services WHERE role != 'external';")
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
    done < <(sqlite3 -separator $'\t' "$db" "SELECT name, language, role, has_codegraph FROM services WHERE role != 'external' ORDER BY name;")

    local unresolved
    unresolved=$(sqlite3 -separator $'\t' "$db" \
        "SELECT substr(target_service, 10), COUNT(*), COUNT(DISTINCT source_service) FROM edges
         WHERE target_service LIKE 'external:%' GROUP BY target_service ORDER BY COUNT(*) DESC;")
    if [ -n "$unresolved" ]; then
        echo ""
        echo -e "  ${BOLD}${TXT_GRAPH_UNRESOLVED_TITLE}${NC}"
        local host cnt srcs
        while IFS=$'\t' read -r host cnt srcs; do
            printf "    ${YELLOW}%-40s${NC} %s ref(s) from %s repo(s)\n" "$host" "$cnt" "$srcs"
        done <<< "$unresolved"
        echo -e "  ${DIM}${TXT_GRAPH_UNRESOLVED_HINT}${NC}"
    fi
}

graph_show_deps() {
    local project="$1"
    local service="$2"
    local as_json="${3:-0}"
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local s_e
    s_e=$(sql_escape "$service")

    if [ "$as_json" -eq 1 ]; then
        local upstream_json downstream_json
        upstream_json=$(sqlite3 -separator $'\t' "$db" \
            "SELECT source_service, relation_type, detail, confidence, origin FROM edges WHERE target_service = '$s_e' ORDER BY source_service;" \
            | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {service: .[0], type: .[1], detail: .[2], confidence: .[3], origin: .[4]})')
        downstream_json=$(sqlite3 -separator $'\t' "$db" \
            "SELECT target_service, relation_type, detail, confidence, origin FROM edges WHERE source_service = '$s_e' ORDER BY target_service;" \
            | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {service: .[0], type: .[1], detail: .[2], confidence: .[3], origin: .[4]})')

        jq -n \
            --arg project "$project" \
            --arg service "$service" \
            --argjson upstream "$upstream_json" \
            --argjson downstream "$downstream_json" \
            '{project: $project, service: $service, upstream_callers: $upstream, downstream_dependencies: $downstream}'
        return 0
    fi

    echo -e "${BLUE}=== Cross-Service Dependencies: ${service} (${project}) ===${NC}"
    echo -e "${YELLOW}Upstream (services calling/depending on ${service}):${NC}"
    local u_cnt=0 src rtype det conf orig
    while IFS=$'\t' read -r src rtype det conf orig; do
        [ -z "$src" ] && continue
        u_cnt=$((u_cnt + 1))
        printf "  ${CYAN}%s${NC} --[%s: %s]--> ${WHITE}%s${NC} ${DIM}(%s/%s)${NC}\n" "$src" "$rtype" "$det" "$service" "$conf" "$orig"
    done < <(sqlite3 -separator $'\t' "$db" "SELECT source_service, relation_type, detail, confidence, origin FROM edges WHERE target_service = '$s_e' ORDER BY source_service, relation_type;")
    [ "$u_cnt" -eq 0 ] && echo -e "  ${DIM}(none)${NC}"

    echo ""
    echo -e "${GREEN}Downstream (services called/used by ${service}):${NC}"
    local d_cnt=0 dst
    while IFS=$'\t' read -r dst rtype det conf orig; do
        [ -z "$dst" ] && continue
        d_cnt=$((d_cnt + 1))
        printf "  ${WHITE}%s${NC} --[%s: %s]--> ${CYAN}%s${NC} ${DIM}(%s/%s)${NC}\n" "$service" "$rtype" "$det" "$dst" "$conf" "$orig"
    done < <(sqlite3 -separator $'\t' "$db" "SELECT target_service, relation_type, detail, confidence, origin FROM edges WHERE source_service = '$s_e' ORDER BY target_service, relation_type;")
    [ "$d_cnt" -eq 0 ] && echo -e "  ${DIM}(none)${NC}"
    return 0
}

# Recursive CTE BFS traversal: find all services transitively impacted if <service> changes
# If A depends on B (edge A -> B), changing B impacts A!
# Also for event_flow: if B publishes to A (edge B -> A), changing B's event impacts A!
graph_show_impact() {
    local project="$1"
    local service="$2"
    local max_depth="${3:-3}"
    local as_json="${4:-0}"
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local s_e
    s_e=$(sql_escape "$service")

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
        WHERE (target_service = '$s_e' AND relation_type != 'event_flow')
           OR (source_service = '$s_e' AND relation_type = 'event_flow')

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
            | jq -R -s --arg project "$project" --arg service "$service" --argjson depth "$max_depth" \
                '{
                    project: $project,
                    changed_service: $service,
                    max_depth: $depth,
                    impacted_services: (split("\n") | map(select(length > 0) | split("\t") | {service: .[0], hop: (.[1] | tonumber), path: .[2], via: .[3]}))
                }'
        return 0
    fi

    echo -e "${BLUE}=== Cross-Service Blast Radius if '${service}' Changes (max depth: ${max_depth}) ===${NC}"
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
    local db
    db=$(graph_db_path "$project")
    graph_require_db "$db" || return 1

    local k_e
    k_e=$(sql_escape "$keyword")

    echo -e "${BLUE}=== Knowledge Graph Search: '${keyword}' (${project}) ===${NC}"

    echo -e "${YELLOW}Matching Endpoints / Topics / RPCs / Packages:${NC}"
    local e_cnt=0 svc proto ident meth fpath lnum
    while IFS=$'\t' read -r svc proto ident meth fpath lnum; do
        [ -z "$svc" ] && continue
        e_cnt=$((e_cnt + 1))
        printf "  ${CYAN}%-22s${NC} [%-9s] %-7s ${WHITE}%s${NC} ${DIM}(%s:%s)${NC}\n" "$svc" "$proto" "$meth" "$ident" "$fpath" "$lnum"
    done < <(sqlite3 -separator $'\t' "$db" \
        "SELECT service, protocol, identifier, method, file_path, line_num FROM endpoints
         WHERE service LIKE '%$k_e%' OR identifier LIKE '%$k_e%' OR protocol LIKE '%$k_e%'
         ORDER BY service, protocol, identifier LIMIT 50;")
    [ "$e_cnt" -eq 0 ] && echo -e "  ${DIM}(none)${NC}"

    echo ""
    echo -e "${GREEN}Matching Cross-Service Edges:${NC}"
    local g_cnt=0 src dst rtype det sf
    while IFS=$'\t' read -r src dst rtype det sf; do
        [ -z "$src" ] && continue
        g_cnt=$((g_cnt + 1))
        printf "  ${CYAN}%s${NC} --[%s: %s]--> ${CYAN}%s${NC} ${DIM}(%s)${NC}\n" "$src" "$rtype" "$det" "$dst" "$sf"
    done < <(sqlite3 -separator $'\t' "$db" \
        "SELECT source_service, target_service, relation_type, detail, source_file FROM edges
         WHERE source_service LIKE '%$k_e%' OR target_service LIKE '%$k_e%' OR detail LIKE '%$k_e%' OR relation_type LIKE '%$k_e%'
         ORDER BY source_service, target_service LIMIT 50;")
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

# Compact grouped summary for mars agent context injection (shows ALL connected services concisely)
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
         FROM edges WHERE target_service = '$s_e'
         GROUP BY source_service, relation_type
         ORDER BY COUNT(*) DESC, source_service LIMIT 10;")
    down=$(sqlite3 -separator '|' "$db" \
        "SELECT target_service, relation_type, COUNT(*), GROUP_CONCAT(detail, ', ')
         FROM edges WHERE source_service = '$s_e'
         GROUP BY target_service, relation_type
         ORDER BY COUNT(*) DESC, target_service LIMIT 10;")

    if [ -n "$up" ]; then
        echo "  Upstream callers (depend on ${service}):"
        local a b cnt details
        while IFS='|' read -r a b cnt details; do
            [ -n "$a" ] && echo "    - ${a} --[${b} (${cnt})]--> ${service}: ${details:0:120}"
        done <<< "$up"
    else
        echo "  Upstream callers: (none indexed)"
    fi

    if [ -n "$down" ]; then
        echo "  Downstream dependencies (${service} calls/uses):"
        local a b cnt details
        while IFS='|' read -r a b cnt details; do
            [ -n "$a" ] && echo "    - ${service} --[${b} (${cnt})]--> ${a}: ${details:0:120}"
        done <<< "$down"
    else
        echo "  Downstream dependencies: (none indexed)"
    fi
    local total
    total=$(sqlite3 "$db" "SELECT COUNT(*) FROM (SELECT 1 FROM edges WHERE source_service = '$s_e' OR target_service = '$s_e' GROUP BY source_service, target_service, relation_type);")
    if [ "${total:-0}" -gt 20 ]; then
        echo "  (+$((total - 20)) more; use mars_graph_deps ${service})"
    fi
    return 0
}

# Top edges crossing the boundary of a domain (repo names one per line in $2).
graph_compact_summary_for_domain() {
    local project="$1" repos_file="$2"
    local db
    db=$(graph_db_path "$project")
    [ -f "$db" ] || return 1
    local rows
    rows=$({
        echo "CREATE TEMP TABLE d(name TEXT PRIMARY KEY);"
        awk '{ gsub(/\047/, "\047\047"); printf "INSERT OR IGNORE INTO d VALUES (\047%s\047);\n", $0 }' "$repos_file"
        echo ".separator |"
        echo "SELECT source_service, relation_type, target_service, COUNT(*) FROM edges
              WHERE (source_service IN (SELECT name FROM d)) <> (target_service IN (SELECT name FROM d))
              GROUP BY source_service, relation_type, target_service ORDER BY COUNT(*) DESC LIMIT 10;"
    } | sqlite3 "$db")
    if [ -z "$rows" ]; then
        echo "  Cross-domain edges: (none indexed)"
        return 0
    fi
    echo "  Top cross-domain edges:"
    local a b c n
    while IFS='|' read -r a b c n; do
        [ -n "$a" ] && echo "    - ${a} --[${b} (${n})]--> ${c}"
    done <<< "$rows"
}
