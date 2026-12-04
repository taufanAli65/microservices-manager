#!/usr/bin/env bash
# MARS Core Constants & Colors

MARS_VERSION="2.0.0"
MARS_APP_NAME="MARS"
MARS_APP_LONG_NAME="Microservices Automated Repo Sync"

# User Data Directories (MARS_HOME overridable for isolated testing)
MARS_HOME="${MARS_HOME:-$HOME/.mars}"
MARS_CONFIG_FILE="$MARS_HOME/config.json"
MARS_LEGACY_CONFIG_FILE="${MARS_LEGACY_CONFIG_FILE:-$HOME/.mars_config}"
MARS_GRAPHS_DIR="$MARS_HOME/graphs"

# Field separator for internal records: unlike tab, it is not IFS whitespace, so empty fields survive `read`.
MARS_FS=$'\x1f'

# ANSI Colors (respect NO_COLOR)
if [ -n "${NO_COLOR:-}" ]; then
    GREEN=''
    RED=''
    BLUE=''
    YELLOW=''
    CYAN=''
    MAGENTA=''
    WHITE=''
    BOLD=''
    DIM=''
    NC=''
else
    GREEN='\033[0;32m'
    RED='\033[0;31m'
    BLUE='\033[0;34m'
    YELLOW='\033[1;33m'
    CYAN='\033[0;36m'
    MAGENTA='\033[0;35m'
    WHITE='\033[0;37m'
    BOLD='\033[1m'
    DIM='\033[2m'
    NC='\033[0m'
fi

# Runtime Globals
CURRENT_LANG="en"
OS_TYPE="Unknown"

# Active Context Globals
ACTIVE_PROJECT_NAME=""
ACTIVE_ROOT_DIR=""
ACTIVE_BRANCH_MODE="auto"
ACTIVE_DEFAULT_BRANCH="main"
ACTIVE_CONVENTION_DIR=""
ACTIVE_CURRENT_REPO=""
ACTIVE_REPOS=()
