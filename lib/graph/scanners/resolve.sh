#!/usr/bin/env bash
# URL -> repo resolution driven by the project's optional `url_rules` config (logic in resolve.jq).
# Order: host_aliases (glob) > first path segment equal to a repo > host_patterns (jq regex, named captures).
# Only hosts inside url_rules.internal_domain are considered; unmatched internal hosts become external:<host>.

project_url_rules_json() {
    jq -c --arg p "$ACTIVE_PROJECT_NAME" '.projects[$p].url_rules // empty' "$MARS_CONFIG_FILE" 2>/dev/null
}

# stdin: "<src>\x1f<file>\x1f<url>[\x1f<detail>]" lines; stdout: SQL statements.
resolve_url_records_to_sql() {
    local rules_json="$1" repos_json="$2" relation="$3"
    jq -R -r --argjson rules "$rules_json" --argjson repos "$repos_json" --arg rel "$relation" \
        -f "$MARS_ROOT/lib/graph/scanners/resolve.jq"
}

graph_db_apply_sql_file() {
    local db="$1" sql_file="$2"
    [ -s "$sql_file" ] || return 0
    { echo "BEGIN TRANSACTION;"; cat "$sql_file"; echo "COMMIT;"; } | sqlite3 "$db"
}

# Repos that may be edge targets: every non-ignored service of the project during a (possibly scoped) scan.
graph_target_services() {
    if declare -p GRAPH_ALL_SERVICES >/dev/null 2>&1 && [ "${#GRAPH_ALL_SERVICES[@]}" -gt 0 ]; then
        printf '%s\n' "${GRAPH_ALL_SERVICES[@]}"
    else
        printf '%s\n' "$@"
    fi
}
