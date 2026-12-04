#!/usr/bin/env bash
# MARS Cross-Service Scanner: Polyglot HTTP / REST (Zero Infra Required)
# Uses temp files + batched awk/sqlite3 (no process substitutions) to avoid Bash 3.2 FD limits.

_http_extract_routes_for_service() {
    local db="$1"
    local service="$2"
    local repo_path="$3"

    local code_files spec_files raw_routes sql_batch
    code_files=$(mktemp)
    spec_files=$(mktemp)
    raw_routes=$(mktemp)
    sql_batch=$(mktemp)

    list_service_code_files "$repo_path" > "$code_files"

    if [ -s "$code_files" ]; then
        tr '\n' '\0' < "$code_files" | xargs -0 awk '
            function extract_route(s) {
                if (match(s, /"\/[^"[:space:]]+"/)) {
                    return substr(s, RSTART + 1, RLENGTH - 2)
                }
                if (match(s, /\047\/[^\047[:space:]]+\047/)) {
                    return substr(s, RSTART + 1, RLENGTH - 2)
                }
                if (match(s, /`\/[^`[:space:]]+`/)) {
                    return substr(s, RSTART + 1, RLENGTH - 2)
                }
                return ""
            }
            {
                line = $0
                if (line ~ /(\.|::)(get|post|put|patch|delete|GET|POST|PUT|PATCH|DELETE|HandleFunc|Handle|route|Route)[[:space:]]*\(/ ||
                    line ~ /@(Get|Post|Put|Patch|Delete|Request|Controller)(Mapping)?[[:space:]]*\(/ ||
                    line ~ /@(app|router)\.(get|post|put|patch|delete|route)[[:space:]]*\(/) {
                    r = extract_route(line)
                    if (r != "" && length(r) >= 3 && r ~ /^\/[a-zA-Z0-9._:\/{}-]+$/) {
                        low = tolower(line)
                        m = "ANY"
                        if (low ~ /(getmapping|\.get\(|::get\(|@get\()/) m = "GET"
                        else if (low ~ /(postmapping|\.post\(|::post\(|@post\()/) m = "POST"
                        else if (low ~ /(putmapping|\.put\(|::put\(|@put\()/) m = "PUT"
                        else if (low ~ /(patchmapping|\.patch\(|::patch\(|@patch\()/) m = "PATCH"
                        else if (low ~ /(deletemapping|\.delete\(|::delete\(|@delete\()/) m = "DELETE"
                        printf "%s\t%d\t%s\t%s\n", FILENAME, FNR, m, r
                    }
                }
            }
        ' 2>/dev/null >> "$raw_routes" || true
    fi

    # OpenAPI / Swagger YAML specs
    find "$repo_path" \
        \( -name ".git" -o -name "node_modules" -o -name "vendor" -o -name "dist" -o -name "build" -o -name "target" -o -name ".codegraph" \) -prune \
        -o -type f \( -name "*openapi*.yml" -o -name "*openapi*.yaml" -o -name "*swagger*.yml" -o -name "*swagger*.yaml" \) -print 2>/dev/null > "$spec_files"

    if [ -s "$spec_files" ]; then
        tr '\n' '\0' < "$spec_files" | xargs -0 awk '
            /^[[:space:]]*"?\/[a-zA-Z0-9._\/{}-]+"?[[:space:]]*:/ {
                s = $0
                sub(/^[[:space:]]*"?/, "", s)
                sub(/"?[[:space:]]*:.*$/, "", s)
                if (length(s) >= 3 && s ~ /^\/[a-zA-Z0-9._\/{}-]+$/) {
                    printf "%s\t%d\tOPENAPI\t%s\n", FILENAME, FNR, s
                }
            }
        ' 2>/dev/null >> "$raw_routes" || true
    fi

    if [ -s "$raw_routes" ]; then
        {
            echo "BEGIN TRANSACTION;"
            awk -F '\t' -v svc="$service" -v prefix="${repo_path}/" '
                function esc(s) { gsub(/\047/, "\047\047", s); return s }
                {
                    fpath = $1
                    sub("^" prefix, "", fpath)
                    lnum = $2 + 0
                    meth = $3
                    route = $4
                    key = meth "|" route
                    if (seen[key]++) next
                    printf "INSERT INTO endpoints(service, protocol, identifier, method, file_path, line_num) SELECT \047%s\047, \047http\047, \047%s\047, \047%s\047, \047%s\047, %d WHERE NOT EXISTS (SELECT 1 FROM endpoints WHERE service=\047%s\047 AND protocol=\047http\047 AND identifier=\047%s\047 AND method=\047%s\047);\n",
                        esc(svc), esc(route), esc(meth), esc(fpath), lnum, esc(svc), esc(route), esc(meth)
                }
            ' "$raw_routes"
            echo "COMMIT;"
        } > "$sql_batch"
        sqlite3 "$db" < "$sql_batch"
    fi

    rm -f "$code_files" "$spec_files" "$raw_routes" "$sql_batch"
}

# Records "<src>\x1f<rel_file>\x1f<url>" for every absolute URL and "/<segment>/" string literal in a service.
_http_collect_url_records() {
    local svc="$1" repo_path="$2" files="$3"
    tr '\n' '\0' < "$files" | xargs -0 grep -oHE "https?://[^\"'[:space:]<>\`),]+|[\"'\`]/[a-z0-9][a-z0-9-]*/" 2>/dev/null \
        | awk -v svc="$svc" -v prefix="${repo_path}/" -v fs="$MARS_FS" '{
            i = index($0, ":"); f = substr($0, 1, i - 1); u = substr($0, i + 1)
            sub("^" prefix, "", f); gsub(/^["\047`]/, "", u)
            print svc fs f fs u
        }'
}

scan_http_relations() {
    local db="$1"
    local root_dir="$2"
    shift 2
    local services=("$@")

    local svc repo_path
    for svc in "${services[@]}"; do
        repo_path=$(active_repo_path "$svc")
        [ -d "$repo_path" ] || continue
        _http_extract_routes_for_service "$db" "$svc" "$repo_path"
    done

    local work routes_file
    work=$(mktemp -d)
    routes_file="$work/routes.tsv"
    sqlite3 -separator $'\t' "$db" "SELECT DISTINCT service, identifier, method FROM endpoints WHERE protocol = 'http' AND length(identifier) >= 4;" > "$routes_file"
    # base route (path params stripped) -> owner; only routes long enough to be distinctive
    awk -F'\t' '{ b = $2; gsub(/\/[:{][^\/]+/, "", b); sub(/\/+$/, "", b); if (length(b) >= 5) print b "\t" $1 "\t" $3 "\t" $2 }' "$routes_file" > "$work/route_index.tsv"
    # A route only counts when the literal ends there: "/user" must not match "/users" or "/userId".
    cut -f1 "$work/route_index.tsv" | sort -u \
        | sed 's/[][\.*^$+?(){}|]/\\&/g' | awk '{ print $0 "([\"\047`/?#]|$)" }' > "$work/route_patterns.txt"

    local rules_json repos_json
    rules_json=$(project_url_rules_json)
    repos_json=$(graph_target_services "${services[@]}" | jq -R . | jq -s -c .)

    # Heuristic (no url_rules): one combined alternation instead of one grep per service x target.
    local target alt=""
    if [ -z "$rules_json" ]; then
        graph_target_services "${services[@]}" > "$work/targets.txt"
        while IFS= read -r target; do
            local up
            up=$(printf '%s' "$target" | tr '-' '_' | tr '[:lower:]' '[:upper:]')
            alt="${alt:+$alt|}https?://[a-zA-Z0-9._-]*${target}|${up}_(URL|HOST|API|BASE_URL|ENDPOINT)|@FeignClient[^)]*${target}|${target}:[0-9]{2,5}"
        done < "$work/targets.txt"
    fi

    : > "$work/url_records"
    : > "$work/edges.sql"
    for svc in "${services[@]}"; do
        repo_path=$(active_repo_path "$svc")
        [ -d "$repo_path" ] || continue

        # Test code is not a runtime dependency.
        list_service_source_files "$repo_path" \
            | grep -Ev '/(src/test|test|tests|__tests__|__mocks__)/|\.(spec|test)\.[a-z]+$|Tests?\.(java|kt)$' > "$work/files" || true
        [ -s "$work/files" ] || continue
        grep -Ev '/(package\.json|package-lock\.json|yarn\.lock|pnpm-lock\.yaml|go\.mod|go\.sum|pom\.xml|composer\.json|composer\.lock)$' "$work/files" > "$work/url_files" || true

        # (a) Outbound service URLs
        if [ -s "$work/url_files" ]; then
            if [ -n "$rules_json" ]; then
                _http_collect_url_records "$svc" "$repo_path" "$work/url_files" >> "$work/url_records"
            elif [ -n "$alt" ]; then
                tr '\n' '\0' < "$work/url_files" | xargs -0 grep -oHE "$alt" 2>/dev/null \
                    | awk -v svc="$svc" -v prefix="${repo_path}/" '
                        NR == FNR { t[$0] = 1; u = $0; gsub(/-/, "_", u); up[$0] = toupper(u); next }
                        { i = index($0, ":"); f = substr($0, 1, i - 1); m = substr($0, i + 1); sub("^" prefix, "", f)
                          for (k in t) if (k != svc && !(k in done) && (index(m, k) || index(m, up[k] "_"))) {
                              done[k] = 1
                              gsub(/\047/, "\047\047", f)
                              printf "INSERT OR REPLACE INTO edges(source_service, target_service, relation_type, detail, source_file, confidence, origin) VALUES (\047%s\047, \047%s\047, \047http_call\047, \047service-url:%s\047, \047%s\047, \047high\047, \047auto\047);\n", svc, k, k, f
                          } }' "$work/targets.txt" - >> "$work/edges.sql"
            fi
        fi

        # (b) Outbound HTTP client calls referencing routes exposed by sibling services
        if [ -s "$work/route_patterns.txt" ]; then
            grep -E '\.(ts|tsx|js|jsx|mjs|cjs|go|py|java|kt|php|rs)$' "$work/files" > "$work/code_files" || true
            [ -s "$work/code_files" ] || continue
            tr '\n' '\0' < "$work/code_files" | xargs -0 grep -E -l "(axios|fetch\(|http\.(Get|Post|Put|Delete|NewRequest|Client|Do)|requests\.(get|post|put|delete)|httpx\.|RestTemplate|WebClient|FeignClient|Http::|Guzzle|got\(|superagent|ky\(|client\.(Get|Post|Put|Delete|Do|get|post|put|delete)|HttpClient|this\.http\.)" 2>/dev/null > "$work/client_files" || true
            [ -s "$work/client_files" ] || continue
            tr '\n' '\0' < "$work/client_files" | xargs -0 grep -oHE -f "$work/route_patterns.txt" 2>/dev/null \
                | awk -F'\t' -v svc="$svc" -v prefix="${repo_path}/" '
                    NR == FNR { owners[$1] = owners[$1] $2 "\t" $3 "\t" $4 "\n"; next }
                    { i = index($0, ":"); f = substr($0, 1, i - 1); b = substr($0, i + 1); sub("^" prefix, "", f)
                      sub("[\"\047`/?#]$", "", b)
                      if (!(b in owners) || (b in seen)) next
                      seen[b] = 1
                      n = split(owners[b], rows, "\n")
                      # Skip routes exposed by more than one other service: the caller cannot be attributed.
                      delete other
                      no = 0
                      for (r = 1; r <= n; r++) { if (rows[r] == "") continue; split(rows[r], c, "\t"); if (c[1] != svc && !(c[1] in other)) { other[c[1]] = 1; no++ } }
                      if (no != 1) next
                      for (r = 1; r <= n; r++) {
                          if (rows[r] == "") continue
                          split(rows[r], c, "\t")
                          if (c[1] == svc) continue
                          meth = (c[2] == "" ? "HTTP" : c[2]); d = meth " " c[3]
                          gsub(/\047/, "\047\047", d); gsub(/\047/, "\047\047", f)
                          printf "INSERT OR REPLACE INTO edges(source_service, target_service, relation_type, detail, source_file, confidence, origin) VALUES (\047%s\047, \047%s\047, \047http_call\047, \047%s\047, \047%s\047, \047high\047, \047auto\047);\n", svc, c[1], d, f
                      } }' "$work/route_index.tsv" - >> "$work/edges.sql"
        fi
    done

    if [ -s "$work/url_records" ]; then
        sort -u "$work/url_records" | resolve_url_records_to_sql "$rules_json" "$repos_json" "http_call" >> "$work/edges.sql"
    fi
    graph_db_apply_sql_file "$db" "$work/edges.sql"
    rm -rf "$work"
}
