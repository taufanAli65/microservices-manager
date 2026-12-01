#!/usr/bin/env bash
# MARS Cross-Service Scanner: Declarative Manual / Agent Overrides (~/.mars/graphs/<project>.overrides.json)

apply_graph_overrides() {
    local db="$1"
    local project="$2"

    local ov_file
    ov_file=$(graph_overrides_path "$project")
    [ -f "$ov_file" ] || return 0

    # 1. Apply manual links
    local src dst rtype det
    while IFS=$'\t' read -r src dst rtype det; do
        [ -z "$src" ] || [ -z "$dst" ] && continue
        graph_db_upsert_edge "$db" "$src" "$dst" "${rtype:-manual}" "${det:-manual-link}" "overrides.json" "manual" "override"
    done < <(jq -r '.links[]? | [(.source // ""), (.target // ""), (.type // "manual"), (.detail // "manual-link")] | @tsv' "$ov_file" 2>/dev/null)

    # 2. Apply ignore suppressions
    local ig_src ig_dst ig_det s_e d_e det_e
    while IFS=$'\t' read -r ig_src ig_dst ig_det; do
        [ -z "$ig_src" ] || [ -z "$ig_dst" ] && continue
        s_e=$(sql_escape "$ig_src")
        d_e=$(sql_escape "$ig_dst")
        if [ -n "$ig_det" ]; then
            det_e=$(sql_escape "$ig_det")
            sqlite3 "$db" "DELETE FROM edges WHERE source_service = '$s_e' AND target_service = '$d_e' AND detail = '$det_e';"
        else
            sqlite3 "$db" "DELETE FROM edges WHERE source_service = '$s_e' AND target_service = '$d_e';"
        fi
    done < <(jq -r '.ignore[]? | [(.source // ""), (.target // ""), (.detail // "")] | @tsv' "$ov_file" 2>/dev/null)
}
