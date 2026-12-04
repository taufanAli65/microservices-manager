#!/usr/bin/env bash
# Spring Cloud Gateway routes (properties + YAML) -> gateway_route edges.
# A route's Path predicate wins over its uri, because path prefixes name the target repo directly.

_gateway_route_records() {
    local svc="$1" repo_path="$2" file="$3"
    local rel="${file#"$repo_path"/}"
    awk -v svc="$svc" -v f="$rel" -v fs="$MARS_FS" '
        function val(s) { sub(/^[^=:]*[=:][[:space:]]*/, "", s); gsub(/["\x27[:space:]]/, "", s); return s }
        function emit(uri, path,   p) {
            if (path != "") {
                p = path; sub(/^Path=/, "", p); sub(/,.*$/, "", p)
                pre = p; sub(/\/\*\*?$/, "", pre)
                print svc fs f fs pre "/" fs "Path=" p
            } else if (uri ~ /^https?:/) {
                print svc fs f fs uri fs "uri=" uri
            }
        }
        # properties: spring.cloud.gateway[.server.webflux].routes[N].uri / .predicates[M]=Path=...
        /spring\.cloud\.gateway.*routes\[[0-9]+\]\.uri[[:space:]]*=/ {
            match($0, /routes\[[0-9]+\]/); k = substr($0, RSTART, RLENGTH); uri[k] = val($0); keys[k] = 1; next
        }
        /spring\.cloud\.gateway.*routes\[[0-9]+\]\.predicates\[[0-9]+\][[:space:]]*=[[:space:]]*Path=/ {
            match($0, /routes\[[0-9]+\]/); k = substr($0, RSTART, RLENGTH)
            v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); gsub(/[[:space:]]/, "", v)
            if (!(k in path)) path[k] = v; keys[k] = 1; next
        }
        # YAML: "uri: ..." followed by "- Path=..." within the same route item
        /^[[:space:]]*-?[[:space:]]*id:[[:space:]]*/ { if (yuri != "" || ypath != "") emit(yuri, ypath); yuri = ""; ypath = ""; next }
        /^[[:space:]]*uri:[[:space:]]*/ { yuri = val($0); next }
        /^[[:space:]]*-[[:space:]]*Path=/ { if (ypath == "") { v = $0; sub(/^[[:space:]]*-[[:space:]]*/, "", v); gsub(/[[:space:]"\x27]/, "", v); ypath = v }; next }
        END {
            if (yuri != "" || ypath != "") emit(yuri, ypath)
            for (k in keys) emit(uri[k], path[k])
        }
    ' "$file" 2>/dev/null
}

scan_gateway_relations() {
    local db="$1"
    shift
    local services=("$@")
    local svc repo_path f work
    work=$(mktemp -d)
    : > "$work/records"
    for svc in "${services[@]}"; do
        repo_path=$(active_repo_path "$svc")
        [ -d "$repo_path" ] || continue
        list_service_source_files "$repo_path" | grep -E '/application[^/]*\.(properties|ya?ml)$' > "$work/files" || true
        [ -s "$work/files" ] || continue
        while IFS= read -r f; do
            grep -q 'gateway' "$f" 2>/dev/null || continue
            _gateway_route_records "$svc" "$repo_path" "$f" >> "$work/records"
        done < "$work/files"
    done
    if [ -s "$work/records" ]; then
        local rules_json repos_json
        rules_json=$(project_url_rules_json)
        [ -n "$rules_json" ] || rules_json='{}'
        repos_json=$(graph_target_services "${services[@]}" | jq -R . | jq -s -c .)
        sort -u "$work/records" | resolve_url_records_to_sql "$rules_json" "$repos_json" "gateway_route" > "$work/edges.sql"
        graph_db_apply_sql_file "$db" "$work/edges.sql"
    fi
    rm -rf "$work"
}
