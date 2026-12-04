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
                if (match(s, /\x27\/[^\x27[:space:]]+\x27/)) {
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
                function esc(s) { gsub(/\x27/, "\x27\x27", s); return s }
                {
                    fpath = $1
                    sub("^" prefix, "", fpath)
                    lnum = $2 + 0
                    meth = $3
                    route = $4
                    key = meth "|" route
                    if (seen[key]++) next
                    printf "INSERT INTO endpoints(service, protocol, identifier, method, file_path, line_num) SELECT \x27%s\x27, \x27http\x27, \x27%s\x27, \x27%s\x27, \x27%s\x27, %d WHERE NOT EXISTS (SELECT 1 FROM endpoints WHERE service=\x27%s\x27 AND protocol=\x27http\x27 AND identifier=\x27%s\x27 AND method=\x27%s\x27);\n",
                        esc(svc), esc(route), esc(meth), esc(fpath), lnum, esc(svc), esc(route), esc(meth)
                }
            ' "$raw_routes"
            echo "COMMIT;"
        } > "$sql_batch"
        sqlite3 "$db" < "$sql_batch"
    fi

    rm -f "$code_files" "$spec_files" "$raw_routes" "$sql_batch"
}

_http_normalize_base_route() {
    local route="$1"
    # Strip path parameter placeholders (:id, {id}) and trailing slash
    local norm
    norm=$(printf '%s' "$route" | sed -E 's#/[:{][^/]+##g; s#/+$##')
    printf '%s' "$norm"
}

_http_is_generic_route() {
    local base_route="$1"
    [ "${#base_route}" -lt 5 ] && return 0

    local low
    low=$(printf '%s' "$base_route" | tr '[:upper:]' '[:lower:]')

    case "$low" in
        /health|/health/*|/healthz|/healthcheck|/health-check|\
        /ready|/readyz|/readiness|/live|/livez|/liveness|\
        /metrics|/metrics/*|/status|/ping|/version|/info|\
        /docs|/docs/*|/swagger|/swagger/*|/swagger-ui|/swagger-ui/*|\
        /openapi|/openapi/*|/api-docs|/api-docs/*|/actuator|/actuator/*|\
        /favicon.ico|/robots.txt|/graphql|\
        /api|/api/v[0-9]|/api/v[0-9][0-9]|/v[0-9]|/v[0-9][0-9]|\
        /internal|/public|/private|/admin|/webhook|/webhooks|/callback|/callbacks|\
        /login|/logout|/auth|/token|/refresh|/register|/signup|/signin|\
        /me|/profile|/users|/user|/items|/item|/list|/create|/update|/delete|\
        /search|/export|/import|/upload|/download|/files|/config|/settings|\
        /events|/jobs|/tasks|/logs|/audit|/notifications|/messages)
            return 0
            ;;
    esac
    return 1
}

_http_route_segment_count() {
    local base_route="$1"
    printf '%s\n' "$base_route" | awk -F'/' '{
        c = 0
        for (i = 1; i <= NF; i++) {
            if ($i != "") c++
        }
        print c
    }'
}

_http_escape_ere() {
    printf '%s' "$1" | sed 's/[.[\\*^$()+?{|]/\\&/g'
}

scan_http_relations() {
    local db="$1"
    local root_dir="$2"
    shift 2
    local services=("$@")

    local svc repo_path
    for svc in "${services[@]}"; do
        repo_path="$root_dir/$svc"
        [ -d "$repo_path" ] || continue
        _http_extract_routes_for_service "$db" "$svc" "$repo_path"
    done

    local routes_file route_counts_file
    routes_file=$(mktemp)
    route_counts_file=$(mktemp)
    sqlite3 -separator $'\t' "$db" "SELECT DISTINCT service, identifier, method FROM endpoints WHERE protocol = 'http' AND length(identifier) >= 4;" > "$routes_file"

    # Precompute how many distinct services own each normalized base_route (Bash 3.2 safe)
    if [ -s "$routes_file" ]; then
        awk -F '\t' '
            {
                svc = $1
                r = $2
                gsub(/\/[:{][^\/]+/, "", r)
                sub(/\/+$/, "", r)
                if (length(r) < 5) next
                key = svc "|" r
                if (!seen_pair[key]++) {
                    owners[r]++
                }
            }
            END {
                for (r in owners) {
                    printf "%s\t%d\n", r, owners[r]
                }
            }
        ' "$routes_file" > "$route_counts_file"
    fi

    local target_svc norm_under norm_upper rel_file
    for svc in "${services[@]}"; do
        repo_path="$root_dir/$svc"
        [ -d "$repo_path" ] || continue

        local svc_files
        svc_files=$(mktemp)
        list_service_source_files "$repo_path" > "$svc_files"

        if [ ! -s "$svc_files" ]; then
            rm -f "$svc_files"
            continue
        fi

        # Track sibling services with explicit URL/host/env/FeignClient evidence from svc
        local confirmed_targets="|"

        # (a) Outbound service URL / host / env var / FeignClient references
        local url_scan_files
        url_scan_files=$(mktemp)
        grep -Ev '/(package\.json|package-lock\.json|yarn\.lock|pnpm-lock\.yaml|go\.mod|go\.sum|pom\.xml|composer\.json|composer\.lock)$' "$svc_files" > "$url_scan_files" || true

        if [ -s "$url_scan_files" ]; then
            for target_svc in "${services[@]}"; do
                [ "$svc" = "$target_svc" ] && continue
                norm_under=$(printf '%s' "$target_svc" | tr '-' '_')
                norm_upper=$(printf '%s' "$norm_under" | tr '[:lower:]' '[:upper:]')

                local pattern="(https?://[a-zA-Z0-9._-]*${target_svc}|${norm_upper}_(URL|HOST|API|BASE_URL|ENDPOINT)|@FeignClient[^)]*${target_svc}|${target_svc}:[0-9]{2,5})"
                local hit=""
                hit=$(tr '\n' '\0' < "$url_scan_files" | xargs -0 grep -E -l "$pattern" 2>/dev/null | head -n 1 || true)

                if [ -n "$hit" ]; then
                    confirmed_targets="${confirmed_targets}${target_svc}|"
                    rel_file=$(rel_path_from_repo "$repo_path" "$hit")
                    graph_db_upsert_edge "$db" "$svc" "$target_svc" "http_call" "service-url:${target_svc}" "$rel_file" "high" "auto"
                fi
            done
        fi
        rm -f "$url_scan_files"

        # (b) Outbound HTTP client calls referencing routes exposed by sibling services
        # Evidence-gated: skip generic boilerplate routes; require either explicit URL/host
        # evidence to owner_svc OR a unique multi-segment route owned by only 1 service.
        if [ -s "$routes_file" ]; then
            local client_candidates client_files
            client_candidates=$(mktemp)
            client_files=$(mktemp)
            grep -E '\.(ts|tsx|js|jsx|mjs|cjs|go|py|java|kt|php|rs)$' "$svc_files" > "$client_candidates" || true
            if [ -s "$client_candidates" ]; then
                tr '\n' '\0' < "$client_candidates" | xargs -0 grep -E -l "(axios|fetch\(|http\.(Get|Post|Put|Delete|NewRequest|Client|Do)|requests\.(get|post|put|delete)|httpx\.|RestTemplate|WebClient|FeignClient|Http::|Guzzle|got\(|superagent|ky\(|client\.(Get|Post|Put|Delete|Do|get|post|put|delete))" 2>/dev/null > "$client_files" || true
            fi
            rm -f "$client_candidates"

            if [ -s "$client_files" ]; then
                local owner_svc route_path route_method base_route has_url_evidence owner_cnt seg_cnt esc_route route_re
                while IFS=$'\t' read -r owner_svc route_path route_method; do
                    [ -z "$owner_svc" ] && continue
                    [ "$owner_svc" = "$svc" ] && continue

                    base_route=$(_http_normalize_base_route "$route_path")
                    if _http_is_generic_route "$base_route"; then
                        continue
                    fi

                    has_url_evidence=0
                    case "$confirmed_targets" in
                        *"|${owner_svc}|"*) has_url_evidence=1 ;;
                    esac

                    if [ "$has_url_evidence" -eq 0 ]; then
                        owner_cnt=$(awk -F '\t' -v r="$base_route" '$1 == r { print $2; exit }' "$route_counts_file")
                        owner_cnt="${owner_cnt:-0}"
                        seg_cnt=$(_http_route_segment_count "$base_route")
                        # Skip ambiguous routes owned by multiple services or single-segment routes without URL evidence
                        if [ "$owner_cnt" -ne 1 ] || [ "$seg_cnt" -lt 2 ]; then
                            continue
                        fi
                    fi

                    esc_route=$(_http_escape_ere "$base_route")
                    route_re="(^|[^a-zA-Z0-9_/-])${esc_route}([\"'/?#\`[:space:]]|$)"
                    local route_hit=""
                    route_hit=$(tr '\n' '\0' < "$client_files" | xargs -0 grep -E -l "$route_re" 2>/dev/null | head -n 1 || true)

                    if [ -n "$route_hit" ]; then
                        rel_file=$(rel_path_from_repo "$repo_path" "$route_hit")
                        graph_db_upsert_edge "$db" "$svc" "$owner_svc" "http_call" "${route_method:-HTTP} ${route_path}" "$rel_file" "high" "auto"
                    fi
                done < "$routes_file"
            fi
            rm -f "$client_files"
        fi

        rm -f "$svc_files"
    done

    rm -f "$routes_file" "$route_counts_file"
}
