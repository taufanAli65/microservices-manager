#!/usr/bin/env bash
# MARS Knowledge Graph SQLite Database Layer

graph_db_path() {
    local project="$1"
    ensure_mars_dirs
    local slug
    slug=$(slugify "$project")
    echo "$MARS_GRAPHS_DIR/${slug}.db"
}

graph_overrides_path() {
    local project="$1"
    ensure_mars_dirs
    local slug
    slug=$(slugify "$project")
    echo "$MARS_GRAPHS_DIR/${slug}.overrides.json"
}

graph_db_init() {
    local db_path="$1"
    mkdir -p "$(dirname "$db_path")"
    sqlite3 "$db_path" < "$MARS_ROOT/lib/graph/schema.sql"
}

graph_db_reset_scan_data() {
    local db_path="$1"
    sqlite3 "$db_path" "PRAGMA foreign_keys = ON; DELETE FROM endpoints; DELETE FROM edges; DELETE FROM services;"
}

# Delete scan data owned by the repos listed (one per line) in scope_file; keeps everything else.
graph_db_reset_scope_data() {
    local db_path="$1" scope_file="$2"
    [ -s "$scope_file" ] || return 0
    {
        echo "PRAGMA foreign_keys = ON; BEGIN TRANSACTION; CREATE TEMP TABLE scope(name TEXT PRIMARY KEY);"
        awk '{ gsub(/\047/, "\047\047"); printf "INSERT OR IGNORE INTO scope VALUES (\047%s\047);\n", $0 }' "$scope_file"
        echo "DELETE FROM endpoints WHERE service IN (SELECT name FROM scope);"
        echo "DELETE FROM edges WHERE origin = 'auto' AND source_service IN (SELECT name FROM scope);"
        echo "DELETE FROM services WHERE name IN (SELECT name FROM scope);"
        echo "COMMIT;"
    } | sqlite3 "$db_path"
}

graph_db_set_meta() {
    local db_path="$1"
    local key="$2"
    local value="$3"
    local k_esc v_esc
    k_esc=$(sql_escape "$key")
    v_esc=$(sql_escape "$value")
    sqlite3 "$db_path" "INSERT OR REPLACE INTO meta(key, value) VALUES ('$k_esc', '$v_esc');"
}

graph_db_upsert_service() {
    local db_path="$1"
    local name="$2"
    local path="$3"
    local lang="$4"
    local role="$5"
    local branch="$6"
    local has_cg="$7"
    local scanned_at="$8"

    local n_e p_e l_e r_e b_e t_e
    n_e=$(sql_escape "$name")
    p_e=$(sql_escape "$path")
    l_e=$(sql_escape "$lang")
    r_e=$(sql_escape "$role")
    b_e=$(sql_escape "$branch")
    t_e=$(sql_escape "$scanned_at")

    sqlite3 "$db_path" \
        "INSERT OR REPLACE INTO services(name, path, language, role, default_branch, has_codegraph, last_scanned_at)
         VALUES ('$n_e', '$p_e', '$l_e', '$r_e', '$b_e', $has_cg, '$t_e');"
}

graph_db_insert_endpoint() {
    local db_path="$1"
    local service="$2"
    local protocol="$3"
    local identifier="$4"
    local method="${5:-}"
    local file_path="${6:-}"
    local line_num="${7:-0}"

    [ -z "$identifier" ] && return 0

    local s_e pr_e id_e m_e f_e
    s_e=$(sql_escape "$service")
    pr_e=$(sql_escape "$protocol")
    id_e=$(sql_escape "$identifier")
    m_e=$(sql_escape "$method")
    f_e=$(sql_escape "$file_path")

    sqlite3 "$db_path" \
        "INSERT INTO endpoints(service, protocol, identifier, method, file_path, line_num)
         SELECT '$s_e', '$pr_e', '$id_e', '$m_e', '$f_e', $line_num
         WHERE NOT EXISTS (
             SELECT 1 FROM endpoints
             WHERE service = '$s_e' AND protocol = '$pr_e' AND identifier = '$id_e' AND method = '$m_e'
         );"
}

graph_db_upsert_edge() {
    local db_path="$1"
    local src="$2"
    local dst="$3"
    local rel_type="$4"
    local detail="$5"
    local src_file="${6:-}"
    local confidence="${7:-medium}"
    local origin="${8:-auto}"

    # Never self-link
    [ "$src" = "$dst" ] && return 0
    [ -z "$src" ] || [ -z "$dst" ] && return 0

    local s_e d_e t_e det_e f_e c_e o_e
    s_e=$(sql_escape "$src")
    d_e=$(sql_escape "$dst")
    t_e=$(sql_escape "$rel_type")
    det_e=$(sql_escape "$detail")
    f_e=$(sql_escape "$src_file")
    c_e=$(sql_escape "$confidence")
    o_e=$(sql_escape "$origin")

    sqlite3 "$db_path" \
        "INSERT OR REPLACE INTO edges(source_service, target_service, relation_type, detail, source_file, confidence, origin)
         VALUES ('$s_e', '$d_e', '$t_e', '$det_e', '$f_e', '$c_e', '$o_e');"
}

graph_overrides_ensure() {
    local ov_file="$1"
    if [ ! -f "$ov_file" ]; then
        mkdir -p "$(dirname "$ov_file")"
        cat > "$ov_file" <<'EOF'
{
  "links": [],
  "ignore": []
}
EOF
    fi
}

graph_override_add_link() {
    local project="$1"
    local src="$2"
    local dst="$3"
    local rel_type="${4:-manual}"
    local detail="${5:-manual-link}"

    local ov_file tmp_file
    ov_file=$(graph_overrides_path "$project")
    graph_overrides_ensure "$ov_file"
    tmp_file="${ov_file}.tmp.$$"

    jq --arg s "$src" --arg d "$dst" --arg t "$rel_type" --arg det "$detail" \
        '.links = ([.links[] | select((.source == $s and .target == $d and .type == $t and .detail == $det) | not)] + [{"source": $s, "target": $d, "type": $t, "detail": $det}])' \
        "$ov_file" > "$tmp_file" && mv "$tmp_file" "$ov_file"
}

graph_override_remove_link() {
    local project="$1"
    local src="$2"
    local dst="$3"
    local detail="${4:-}"

    local ov_file tmp_file
    ov_file=$(graph_overrides_path "$project")
    graph_overrides_ensure "$ov_file"
    tmp_file="${ov_file}.tmp.$$"

    if [ -n "$detail" ]; then
        jq --arg s "$src" --arg d "$dst" --arg det "$detail" \
            '.links = [.links[] | select((.source == $s and .target == $d and .detail == $det) | not)]
             | .ignore = ([.ignore[] | select((.source == $s and .target == $d and .detail == $det) | not)] + [{"source": $s, "target": $d, "detail": $det}])' \
            "$ov_file" > "$tmp_file" && mv "$tmp_file" "$ov_file"
    else
        jq --arg s "$src" --arg d "$dst" \
            '.links = [.links[] | select((.source == $s and .target == $d) | not)]
             | .ignore = ([.ignore[] | select((.source == $s and .target == $d and (.detail // "") == "") | not)] + [{"source": $s, "target": $d}])' \
            "$ov_file" > "$tmp_file" && mv "$tmp_file" "$ov_file"
    fi
}
