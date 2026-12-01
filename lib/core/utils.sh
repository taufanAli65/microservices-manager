#!/usr/bin/env bash
# MARS Core Utilities (Bash 3.2 compatible)

detect_os() {
    case "$(uname -s)" in
        Darwin*)             OS_TYPE="macOS" ;;
        Linux*)              OS_TYPE="Linux" ;;
        CYGWIN*|MINGW*|MSYS*) OS_TYPE="Windows" ;;
        *)                   OS_TYPE="Unknown" ;;
    esac
}

require_cmd() {
    local cmd="$1"
    local hint="${2:-}"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo -e "${RED}[ERROR] Required command '${cmd}' not found.${NC}" >&2
        if [ -n "$hint" ]; then
            echo -e "${YELLOW}[HINT] ${hint}${NC}" >&2
        fi
        return 1
    fi
    return 0
}

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

to_lower() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

slugify() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//'
}

# Resolve physical path for directory without relying on GNU realpath -m
abs_dir() {
    local dir="$1"
    if [ -d "$dir" ]; then
        (cd "$dir" 2>/dev/null && pwd -P)
    else
        printf '%s\n' "$dir"
    fi
}

# ISO-8601 UTC timestamp
utc_now() {
    date -u +"%Y-%m-%dT%H:%M:%SZ"
}

# Trim leading/trailing whitespace
trim() {
    printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

# SQLite single-quote escape
sql_escape() {
    printf '%s' "$1" | sed "s/'/''/g"
}

log_info() {
    echo -e "${CYAN}[INFO]${NC} $*"
}

log_ok() {
    echo -e "${GREEN}[OK]${NC} $*"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $*" >&2
}

log_err() {
    echo -e "${RED}[ERROR]${NC} $*" >&2
}
