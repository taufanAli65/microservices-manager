#!/usr/bin/env bash
# MARS Convention Folder Auto-Discovery (Flexible: AGENTS.md, GEMINI.md, CLAUDE.md, rules/, skills/, .agents/, *.md)

# Extract YAML frontmatter field (name or description, including >- folded multi-line) from a SKILL.md file
_parse_skill_frontmatter() {
    local file="$1"
    awk '
        BEGIN { in_fm = 0; fm_done = 0; name = ""; desc = ""; in_desc = 0 }
        NR == 1 && /^---[[:space:]]*$/ { in_fm = 1; next }
        in_fm && /^---[[:space:]]*$/ { in_fm = 0; fm_done = 1; exit }
        in_fm {
            if ($0 ~ /^[[:space:]]+/ && in_desc) {
                line = $0
                sub(/^[[:space:]]+/, "", line)
                if (desc != "") desc = desc " " line
                else desc = line
                next
            }
            in_desc = 0
            if ($0 ~ /^name[[:space:]]*:/) {
                val = $0
                sub(/^name[[:space:]]*:[[:space:]]*/, "", val)
                gsub(/^["'\'']|["'\'']$/, "", val)
                name = val
            } else if ($0 ~ /^description[[:space:]]*:/) {
                val = $0
                sub(/^description[[:space:]]*:[[:space:]]*/, "", val)
                if (val == ">" || val == ">-" || val == "|" || val == "|-") {
                    in_desc = 1
                } else {
                    gsub(/^["'\'']|["'\'']$/, "", val)
                    desc = val
                }
            }
        }
        END {
            printf "%s\t%s\n", name, desc
        }
    ' "$file" 2>/dev/null
}

# Discover all convention assets in <conv_path> and emit JSON:
# {
#   "path": "...",
#   "exists": true/false,
#   "entrypoints": [...],
#   "rules": [...],
#   "skills": [{"name": "...", "description": "...", "path": "..."}],
#   "docs": [...]
# }
_is_relevant_convention_doc() {
    local dfile="$1"
    local repo_lang="${2:-unknown}"
    local bname
    bname=$(basename "$dfile")
    local lower_bname
    lower_bname=$(to_lower "$bname")

    # Skip repo meta/boilerplate files
    case "$lower_bname" in
        code_of_conduct.md|contributing.md|security.md|support.md|license.md|changelog.md|todo.md)
            return 1
            ;;
    esac

    # Filter out obvious cross-stack docs when active service language is known
    case "$repo_lang" in
        java/kotlin|go|python|php|rust)
            case "$lower_bname" in
                ts-*|typescript-*|angular-*|react-*|nextjs-*|android-*|swift-*|ios-*)
                    return 1
                    ;;
            esac
            ;;
        typescript|javascript)
            case "$lower_bname" in
                java-*|spring-*|android-*|swift-*|ios-*|golang-*)
                    return 1
                    ;;
            esac
            ;;
    esac

    return 0
}

discover_convention_assets_json() {
    local conv_path="$1"
    local repo_lang="${2:-unknown}"

    if [ -z "$conv_path" ] || [ ! -d "$conv_path" ]; then
        jq -n --arg p "$conv_path" '{path: $p, exists: false, instructions: [], rules: [], skills: [], docs: []}'
        return 0
    fi

    local norm_conv
    norm_conv=$(abs_dir "$conv_path")

    local entrypoints_file rules_file skills_file docs_file seen_file
    entrypoints_file=$(mktemp)
    rules_file=$(mktemp)
    skills_file=$(mktemp)
    docs_file=$(mktemp)
    seen_file=$(mktemp)

    # 1. Top-level instruction entrypoints
    local ep
    for ep in "AGENTS.md" "GEMINI.md" "CLAUDE.md" "README.md"; do
        if [ -f "$norm_conv/$ep" ]; then
            echo "$norm_conv/$ep" >> "$entrypoints_file"
            echo "$norm_conv/$ep" >> "$seen_file"
        fi
    done

    # 2. Rules directories (rules/, .agents/rules/, .agent/rules/, .claude/rules/)
    local rdir rfile
    for rdir in "$norm_conv/rules" "$norm_conv/.agents/rules" "$norm_conv/.agent/rules" "$norm_conv/.claude/rules"; do
        if [ -d "$rdir" ]; then
            while IFS= read -r rfile; do
                [ -f "$rfile" ] || continue
                if ! grep -Fxq "$rfile" "$seen_file" 2>/dev/null; then
                    echo "$rfile" >> "$rules_file"
                    echo "$rfile" >> "$seen_file"
                fi
            done < <(find "$rdir" -maxdepth 2 -type f -name "*.md" 2>/dev/null | sort)
        fi
    done

    # 3. Skills directories (skills/*/SKILL.md, .agents/skills/*/SKILL.md, .agent/skills/*/SKILL.md, .claude/skills/*/SKILL.md)
    local sdir sfile s_name s_desc
    for sdir in "$norm_conv/skills" "$norm_conv/.agents/skills" "$norm_conv/.agent/skills" "$norm_conv/.claude/skills"; do
        if [ -d "$sdir" ]; then
            while IFS= read -r sfile; do
                [ -f "$sfile" ] || continue
                if ! grep -Fxq "$sfile" "$seen_file" 2>/dev/null; then
                    IFS=$'\t' read -r s_name s_desc <<< "$(_parse_skill_frontmatter "$sfile")"
                    if [ -z "$s_name" ]; then
                        s_name=$(basename "$(dirname "$sfile")")
                    fi
                    printf '%s\t%s\t%s\n' "$s_name" "$s_desc" "$sfile" >> "$skills_file"
                    echo "$sfile" >> "$seen_file"
                fi
            done < <(find "$sdir" -maxdepth 3 -type f -name "SKILL.md" 2>/dev/null | sort)
        fi
    done

    # 4. General convention markdown docs (up to depth 3, skipping archive/boilerplate/mismatched stack docs)
    local dfile doc_count=0
    while IFS= read -r dfile; do
        [ -f "$dfile" ] || continue
        if ! grep -Fxq "$dfile" "$seen_file" 2>/dev/null; then
            if _is_relevant_convention_doc "$dfile" "$repo_lang"; then
                echo "$dfile" >> "$docs_file"
                echo "$dfile" >> "$seen_file"
                doc_count=$((doc_count + 1))
                [ "$doc_count" -ge 12 ] && break
            fi
        fi
    done < <(find "$norm_conv" -maxdepth 3 \
        \( -name ".git" -o -name "node_modules" -o -name "vendor" -o -name ".codegraph" \
           -o -name ".sisyphus" -o -name "archive" -o -name "archives" -o -name "notepads" \
           -o -name "workflows" \) -prune \
        -o -type f -name "*.md" -print 2>/dev/null | sort)

    local ep_json rules_json skills_json docs_json
    ep_json=$(jq -R -s --arg root "$norm_conv/" 'split("\n") | map(select(length > 0) | {name: (sub("^" + $root; "")), path: .})' "$entrypoints_file")
    rules_json=$(jq -R -s 'split("\n") | map(select(length > 0) | {name: (split("/") | last), path: .})' "$rules_file")
    skills_json=$(jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {name: .[0], description: (.[1] // ""), path: .[2]})' "$skills_file")
    docs_json=$(jq -R -s --arg root "$norm_conv/" 'split("\n") | map(select(length > 0) | {name: (sub("^" + $root; "")), path: .})' "$docs_file")

    rm -f "$entrypoints_file" "$rules_file" "$skills_file" "$docs_file" "$seen_file"

    jq -n \
        --arg path "$norm_conv" \
        --argjson instructions "$ep_json" \
        --argjson rules "$rules_json" \
        --argjson skills "$skills_json" \
        --argjson docs "$docs_json" \
        '{path: $path, exists: true, instructions: $instructions, rules: $rules, skills: $skills, docs: $docs}'
}
