#!/usr/bin/env bash
# MARS Cross-Service Scanner: gRPC / Protobuf (Polyglot, Zero Infra Required)

scan_grpc_relations() {
    local db="$1"
    local root_dir="$2"
    shift 2
    local services=("$@")

    local svc repo_path proto_files raw_grpc sql_batch
    # Pass 1: Extract .proto service & rpc definitions
    for svc in "${services[@]}"; do
        repo_path=$(active_repo_path "$svc")
        [ -d "$repo_path" ] || continue

        proto_files=$(mktemp)
        raw_grpc=$(mktemp)
        sql_batch=$(mktemp)

        find "$repo_path" \
            \( -name ".git" -o -name "node_modules" -o -name "vendor" -o -name "dist" -o -name "build" -o -name "target" -o -name ".codegraph" \) -prune \
            -o -type f -name "*.proto" -print 2>/dev/null > "$proto_files"

        if [ -s "$proto_files" ]; then
            tr '\n' '\0' < "$proto_files" | xargs -0 awk '
                FNR == 1 { cur_svc = "" }
                /^[[:space:]]*service[[:space:]]+[A-Za-z0-9_]+/ {
                    line = $0
                    sub(/^[[:space:]]*service[[:space:]]+/, "", line)
                    sub(/[^A-Za-z0-9_].*$/, "", line)
                    cur_svc = line
                    printf "%s\t%d\tSERVICE\t%s\n", FILENAME, FNR, cur_svc
                }
                /^[[:space:]]*rpc[[:space:]]+[A-Za-z0-9_]+/ {
                    line = $0
                    sub(/^[[:space:]]*rpc[[:space:]]+/, "", line)
                    sub(/[^A-Za-z0-9_].*$/, "", line)
                    if (cur_svc != "") {
                        printf "%s\t%d\tRPC\t%s.%s\n", FILENAME, FNR, cur_svc, line
                    }
                }
            ' 2>/dev/null > "$raw_grpc" || true
        fi

        if [ -s "$raw_grpc" ]; then
            {
                echo "BEGIN TRANSACTION;"
                awk -F '\t' -v svc="$svc" -v prefix="${repo_path}/" '
                    function esc(s) { gsub(/\x27/, "\x27\x27", s); return s }
                    {
                        fpath = $1
                        sub("^" prefix, "", fpath)
                        lnum = $2 + 0
                        kind = $3
                        ident = $4
                        key = kind "|" ident
                        if (seen[key]++) next
                        printf "INSERT INTO endpoints(service, protocol, identifier, method, file_path, line_num) SELECT \x27%s\x27, \x27grpc\x27, \x27%s\x27, \x27%s\x27, \x27%s\x27, %d WHERE NOT EXISTS (SELECT 1 FROM endpoints WHERE service=\x27%s\x27 AND protocol=\x27grpc\x27 AND identifier=\x27%s\x27 AND method=\x27%s\x27);\n",
                            esc(svc), esc(ident), esc(kind), esc(fpath), lnum, esc(svc), esc(ident), esc(kind)
                    }
                ' "$raw_grpc"
                echo "COMMIT;"
            } > "$sql_batch"
            sqlite3 "$db" < "$sql_batch"
        fi

        rm -f "$proto_files" "$raw_grpc" "$sql_batch"
    done

    # Pass 2: Match gRPC client usages across sibling services
    local grpc_svcs_file
    grpc_svcs_file=$(mktemp)
    sqlite3 -separator $'\t' "$db" "SELECT DISTINCT service, identifier FROM endpoints WHERE protocol = 'grpc' AND method = 'SERVICE';" > "$grpc_svcs_file"

    if [ -s "$grpc_svcs_file" ]; then
        local dst proto_svc src
        while IFS=$'\t' read -r dst proto_svc; do
            [ -z "$dst" ] || [ -z "$proto_svc" ] && continue

            local client_re="(New${proto_svc}Client|${proto_svc}Client|${proto_svc}Stub|${proto_svc}BlockingStub|@GrpcClient.*${proto_svc})"
            for src in "${services[@]}"; do
                [ "$src" = "$dst" ] && continue
                repo_path=$(active_repo_path "$src")
                [ -d "$repo_path" ] || continue

                local code_files match_file hit=""
                code_files=$(mktemp)
                list_service_code_files "$repo_path" > "$code_files"

                while IFS= read -r match_file; do
                    [ -f "$match_file" ] || continue
                    if grep -E -q "$client_re" "$match_file" 2>/dev/null; then
                        hit="$match_file"
                        break
                    fi
                done < "$code_files"
                rm -f "$code_files"

                if [ -n "$hit" ]; then
                    local rel_file
                    rel_file=$(rel_path_from_repo "$repo_path" "$hit")
                    graph_db_upsert_edge "$db" "$src" "$dst" "grpc_call" "grpc:${proto_svc}" "$rel_file" "high" "auto"
                fi
            done
        done < "$grpc_svcs_file"
    fi

    rm -f "$grpc_svcs_file"
}
