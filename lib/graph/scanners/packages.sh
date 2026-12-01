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
        repo_path="$root_dir/$svc"
        [ -d "$repo_path" ] || continue
        _pkg_extract_owned "$db" "$svc" "$repo_path"
    done

    # Pass 2: Match dependencies declared in sibling repos against owned packages
    local pkgs_file
    pkgs_file=$(mktemp)
    sqlite3 -separator $'\t' "$db" "SELECT DISTINCT service, identifier, method FROM endpoints WHERE protocol = 'package';" > "$pkgs_file"

    local owner_svc pkg_name pkg_eco
    while IFS=$'\t' read -r owner_svc pkg_name pkg_eco; do
        [ -z "$owner_svc" ] || [ -z "$pkg_name" ] && continue

        for svc in "${services[@]}"; do
            [ "$svc" = "$owner_svc" ] && continue
            repo_path="$root_dir/$svc"
            [ -d "$repo_path" ] || continue

            local found_manifest=""
            case "$pkg_eco" in
                npm)
                    if [ -f "$repo_path/package.json" ]; then
                        if jq -e --arg p "$pkg_name" '(.dependencies[$p] // .devDependencies[$p] // .peerDependencies[$p]) != null' "$repo_path/package.json" >/dev/null 2>&1; then
                            found_manifest="package.json"
                        fi
                    fi
                    ;;
                go)
                    if [ -f "$repo_path/go.mod" ] && grep -F -q "$pkg_name" "$repo_path/go.mod" 2>/dev/null; then
                        found_manifest="go.mod"
                    fi
                    ;;
                maven)
                    if [ -f "$repo_path/pom.xml" ] && grep -F -q "<artifactId>${pkg_name}</artifactId>" "$repo_path/pom.xml" 2>/dev/null; then
                        found_manifest="pom.xml"
                    elif [ -f "$repo_path/build.gradle" ] && grep -F -q "$pkg_name" "$repo_path/build.gradle" 2>/dev/null; then
                        found_manifest="build.gradle"
                    elif [ -f "$repo_path/build.gradle.kts" ] && grep -F -q "$pkg_name" "$repo_path/build.gradle.kts" 2>/dev/null; then
                        found_manifest="build.gradle.kts"
                    fi
                    ;;
                python)
                    if [ -f "$repo_path/requirements.txt" ] && grep -E -q "^${pkg_name}([[:space:]=<>!~]|$)" "$repo_path/requirements.txt" 2>/dev/null; then
                        found_manifest="requirements.txt"
                    elif [ -f "$repo_path/pyproject.toml" ] && grep -F -q "$pkg_name" "$repo_path/pyproject.toml" 2>/dev/null; then
                        found_manifest="pyproject.toml"
                    fi
                    ;;
                composer)
                    if [ -f "$repo_path/composer.json" ]; then
                        if jq -e --arg p "$pkg_name" '(.require[$p] // ."require-dev"[$p]) != null' "$repo_path/composer.json" >/dev/null 2>&1; then
                            found_manifest="composer.json"
                        fi
                    fi
                    ;;
            esac

            if [ -n "$found_manifest" ]; then
                graph_db_upsert_edge "$db" "$svc" "$owner_svc" "package_dep" "pkg:${pkg_name}" "$found_manifest" "high" "auto"
            fi
        done
    done < "$pkgs_file"
    rm -f "$pkgs_file"
}
