#!/usr/bin/env bash
# MARS Cross-Service Scanner Common Helpers (Polyglot, Bash 3.2 compatible)

detect_service_language() {
    local repo_path="$1"
    if [ -f "$repo_path/go.mod" ]; then
        echo "go"
    elif [ -f "$repo_path/tsconfig.json" ]; then
        echo "typescript"
    elif [ -f "$repo_path/package.json" ]; then
        echo "javascript"
    elif [ -f "$repo_path/pom.xml" ] || [ -f "$repo_path/build.gradle" ] || [ -f "$repo_path/build.gradle.kts" ]; then
        echo "java/kotlin"
    elif [ -f "$repo_path/pyproject.toml" ] || [ -f "$repo_path/requirements.txt" ] || [ -f "$repo_path/setup.py" ]; then
        echo "python"
    elif [ -f "$repo_path/composer.json" ]; then
        echo "php"
    elif [ -f "$repo_path/Cargo.toml" ]; then
        echo "rust"
    else
        echo "unknown"
    fi
}

rel_path_from_repo() {
    local repo_path="$1"
    local full_path="$2"
    printf '%s\n' "${full_path#"$repo_path"/}"
}

# List application code files (skipping build/vendor/git/codegraph dirs)
list_service_code_files() {
    local repo_path="$1"
    find "$repo_path" \
        \( -name ".git" -o -name "node_modules" -o -name "vendor" -o -name "dist" \
           -o -name "build" -o -name "target" -o -name ".next" -o -name ".codegraph" \
           -o -name "__pycache__" -o -name ".venv" -o -name "venv" -o -name "coverage" \
           -o -name ".idea" -o -name ".vscode" \) -prune \
        -o -type f \( \
            -name "*.ts" -o -name "*.tsx" -o -name "*.js" -o -name "*.jsx" -o -name "*.mjs" -o -name "*.cjs" \
            -o -name "*.go" \
            -o -name "*.py" \
            -o -name "*.java" -o -name "*.kt" \
            -o -name "*.php" \
            -o -name "*.rs" \
        \) -print 2>/dev/null
}

# List source code + config/env/spec files (no infra files required)
list_service_source_files() {
    local repo_path="$1"
    find "$repo_path" \
        \( -name ".git" -o -name "node_modules" -o -name "vendor" -o -name "dist" \
           -o -name "build" -o -name "target" -o -name ".next" -o -name ".codegraph" \
           -o -name "__pycache__" -o -name ".venv" -o -name "venv" -o -name "coverage" \
           -o -name ".idea" -o -name ".vscode" \) -prune \
        -o -type f \( \
            -name "*.ts" -o -name "*.tsx" -o -name "*.js" -o -name "*.jsx" -o -name "*.mjs" -o -name "*.cjs" \
            -o -name "*.go" \
            -o -name "*.py" \
            -o -name "*.java" -o -name "*.kt" \
            -o -name "*.php" \
            -o -name "*.rs" \
            -o -name "*.proto" \
            -o -name "*.env*" -o -name ".env*" \
            -o -name "application*.yml" -o -name "application*.yaml" -o -name "application*.properties" \
            -o -name "config*.yml" -o -name "config*.yaml" -o -name "config*.json" \
            -o -name "*openapi*.yml" -o -name "*openapi*.yaml" -o -name "*swagger*.yml" -o -name "*swagger*.yaml" \
        \) -print 2>/dev/null
}
