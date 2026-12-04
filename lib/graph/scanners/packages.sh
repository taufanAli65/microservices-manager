#!/usr/bin/env bash
# MARS Cross-Service Scanner: Shared Internal Packages / SDK Dependencies (Polyglot)
# Parses package.json, go.mod, pom.xml, build.gradle*, pyproject.toml, requirements.txt, composer.json

_pkg_extract_owned() {
    local db="$1"
    local svc="$2"
    local repo_path="$3"

    # Node.js / TypeScript: package.json -> name
    if [ -f "$repo_path/package.json" ]; then
        local pkg_name
        pkg_name=$(jq -r '.name // empty' "$repo_path/package.json" 2>/dev/null || true)
        if [ -n "$pkg_name" ]; then
            graph_db_insert_endpoint "$db" "$svc" "package" "$pkg_name" "npm" "package.json" 1
        fi
    fi

    # Go: go.mod -> module <path>
    if [ -f "$repo_path/go.mod" ]; then
        local go_mod
        go_mod=$(awk '/^module[[:space:]]+/ { print $2; exit }' "$repo_path/go.mod" 2>/dev/null || true)
        if [ -n "$go_mod" ]; then
            graph_db_insert_endpoint "$db" "$svc" "package" "$go_mod" "go" "go.mod" 1
        fi
    fi

    # Java Maven: pom.xml -> first <artifactId>
    if [ -f "$repo_path/pom.xml" ]; then
        local art_id
        art_id=$(awk '
            /<parent>/ { in_parent = 1 }
            /<\/parent>/ { in_parent = 0; next }
            !in_parent && /<artifactId>/ {
                s = $0
                sub(/^.*<artifactId>/, "", s)
                sub(/<\/artifactId>.*$/, "", s)
                gsub(/[[:space:]]/, "", s)
                if (s != "") { print s; exit }
            }
        ' "$repo_path/pom.xml" 2>/dev/null || true)
        if [ -n "$art_id" ]; then
            graph_db_insert_endpoint "$db" "$svc" "package" "$art_id" "maven" "pom.xml" 1
        fi
    fi

    # Gradle: settings.gradle(.kts) rootProject.name, matched by consumers like Maven artifacts
    local settings_file gradle_name
    for settings_file in "$repo_path/settings.gradle.kts" "$repo_path/settings.gradle"; do
        [ -f "$settings_file" ] || continue
        gradle_name=$(awk -F'["\047]' '/rootProject\.name/ { print $2; exit }' "$settings_file" 2>/dev/null || true)
        if [ -n "$gradle_name" ] && [ ! -f "$repo_path/pom.xml" ]; then
            graph_db_insert_endpoint "$db" "$svc" "package" "$gradle_name" "maven" "$(basename "$settings_file")" 1
        fi
        break
    done

    # Python: pyproject.toml -> name = "..."
    if [ -f "$repo_path/pyproject.toml" ]; then
        local py_pkg
        py_pkg=$(awk '
            /^[[:space:]]*name[[:space:]]*=[[:space:]]*["'\'']/ {
                s = $0
                sub(/^[^"'\'']*["'\'']/, "", s)
                sub(/["'\''].*$/, "", s)
                if (s != "") { print s; exit }
            }
        ' "$repo_path/pyproject.toml" 2>/dev/null || true)
        if [ -n "$py_pkg" ]; then
            graph_db_insert_endpoint "$db" "$svc" "package" "$py_pkg" "python" "pyproject.toml" 1
        fi
    fi

    # PHP: composer.json -> name
    if [ -f "$repo_path/composer.json" ]; then
        local php_pkg
        php_pkg=$(jq -r '.name // empty' "$repo_path/composer.json" 2>/dev/null || true)
        if [ -n "$php_pkg" ]; then
            graph_db_insert_endpoint "$db" "$svc" "package" "$php_pkg" "composer" "composer.json" 1
        fi
    fi
}

scan_package_relations() {
    local db="$1"
    local root_dir="$2"
    shift 2
    local services=("$@")

    local svc repo_path
    # Pass 1: Record owned packages per service
    for svc in "${services[@]}"; do
        repo_path=$(active_repo_path "$svc")
        [ -d "$repo_path" ] || continue
        _pkg_extract_owned "$db" "$svc" "$repo_path"
    done

    # Pass 2: one declared-dependency extraction per repo, joined against owned packages in awk
    local work
    work=$(mktemp -d)
    sqlite3 -separator $'\t' "$db" "SELECT DISTINCT service, identifier, method FROM endpoints WHERE protocol = 'package';" > "$work/owned.tsv"
    if [ ! -s "$work/owned.tsv" ]; then
        rm -rf "$work"
        return 0
    fi
    awk -F'\t' '$3 == "maven" { print $2 }' "$work/owned.tsv" | sort -u > "$work/maven_names"
    awk -F'\t' '$3 == "go" { print $2 }' "$work/owned.tsv" | sort -u > "$work/go_names"

    : > "$work/declared.tsv"
    local f
    for svc in "${services[@]}"; do
        repo_path=$(active_repo_path "$svc")
        [ -d "$repo_path" ] || continue
        if [ -f "$repo_path/package.json" ]; then
            jq -r '(.dependencies // {}) + (.devDependencies // {}) + (.peerDependencies // {}) | keys[]' "$repo_path/package.json" 2>/dev/null \
                | awk -v s="$svc" '{ print s "\tnpm\t" $0 "\tpackage.json" }' >> "$work/declared.tsv"
        fi
        if [ -f "$repo_path/pom.xml" ]; then
            grep -o '<artifactId>[^<]*</artifactId>' "$repo_path/pom.xml" 2>/dev/null | sed 's#</*artifactId>##g' \
                | awk -v s="$svc" '{ print s "\tmaven\t" $0 "\tpom.xml" }' >> "$work/declared.tsv"
        fi
        if [ -s "$work/maven_names" ]; then
            for f in build.gradle build.gradle.kts; do
                [ -f "$repo_path/$f" ] || continue
                grep -oF -f "$work/maven_names" "$repo_path/$f" 2>/dev/null | sort -u \
                    | awk -v s="$svc" -v f="$f" '{ print s "\tmaven\t" $0 "\t" f }' >> "$work/declared.tsv"
            done
        fi
        if [ -s "$work/go_names" ] && [ -f "$repo_path/go.mod" ]; then
            grep -oF -f "$work/go_names" "$repo_path/go.mod" 2>/dev/null | sort -u \
                | awk -v s="$svc" '{ print s "\tgo\t" $0 "\tgo.mod" }' >> "$work/declared.tsv"
        fi
        if [ -f "$repo_path/requirements.txt" ] || [ -f "$repo_path/pyproject.toml" ] || [ -f "$repo_path/composer.json" ]; then
            local owner_svc pkg_name pkg_eco
            while IFS=$'\t' read -r owner_svc pkg_name pkg_eco; do
                case "$pkg_eco" in
                    python)
                        if { [ -f "$repo_path/requirements.txt" ] && grep -E -q "^${pkg_name}([[:space:]=<>!~]|$)" "$repo_path/requirements.txt"; } \
                            || { [ -f "$repo_path/pyproject.toml" ] && grep -F -q "$pkg_name" "$repo_path/pyproject.toml"; }; then
                            printf '%s\tpython\t%s\trequirements\n' "$svc" "$pkg_name" >> "$work/declared.tsv"
                        fi ;;
                    composer)
                        if [ -f "$repo_path/composer.json" ] && jq -e --arg p "$pkg_name" '(.require[$p] // ."require-dev"[$p]) != null' "$repo_path/composer.json" >/dev/null 2>&1; then
                            printf '%s\tcomposer\t%s\tcomposer.json\n' "$svc" "$pkg_name" >> "$work/declared.tsv"
                        fi ;;
                esac
            done < "$work/owned.tsv"
        fi
    done

    awk -F'\t' '
        function esc(s) { gsub(/\047/, "\047\047", s); return s }
        NR == FNR { owner[$3 "|" $2] = owner[$3 "|" $2] $1 "\n"; next }
        { key = $2 "|" $3; if (!(key in owner)) next
          n = split(owner[key], os, "\n")
          for (i = 1; i <= n; i++) {
              if (os[i] == "" || os[i] == $1 || seen[$1 "|" os[i] "|" $3]++) continue
              printf "INSERT OR REPLACE INTO edges(source_service, target_service, relation_type, detail, source_file, confidence, origin) VALUES (\047%s\047, \047%s\047, \047package_dep\047, \047pkg:%s\047, \047%s\047, \047high\047, \047auto\047);\n", esc($1), esc(os[i]), esc($3), esc($4)
          } }' "$work/owned.tsv" "$work/declared.tsv" > "$work/edges.sql"
    graph_db_apply_sql_file "$db" "$work/edges.sql"
    rm -rf "$work"
}
