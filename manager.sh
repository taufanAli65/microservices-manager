#!/bin/bash

# ==========================================
# MARS - Microservices Automated Repo Sync
# Version: 1.0.0
# ==========================================

CONFIG_FILE="$HOME/.mars_config"
# Format Config File:
# LANG=en
# PROJECT|NamaProject|/Path/Ke/Root|repo1 repo2 repo3

# Warna
GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m' # No Color

# Global Variables
CURRENT_LANG="en"
OS_TYPE="Unknown"
USER_NAME=$(whoami)

# Context Variables
ACTIVE_PROJECT_NAME=""
ACTIVE_ROOT_DIR=""
ACTIVE_REPOS=()

# ==========================================
# SYSTEM & CONFIG CORE
# ==========================================
detect_os() {
    case "$(uname -s)" in
        Darwin*)    OS_TYPE="macOS" ;;
        Linux*)     OS_TYPE="Linux" ;;
        CYGWIN*|MINGW*|MSYS*) OS_TYPE="Windows" ;;
        *)          OS_TYPE="Unknown" ;;
    esac
}

load_config_lang() {
    if [ -f "$CONFIG_FILE" ]; then
        LANG_LINE=$(grep "^LANG=" "$CONFIG_FILE")
        if [ ! -z "$LANG_LINE" ]; then
            CURRENT_LANG=${LANG_LINE#*=}
        fi
    fi
}

save_lang() {
    if [ ! -f "$CONFIG_FILE" ]; then
        echo "LANG=$CURRENT_LANG" > "$CONFIG_FILE"
    else
        grep -v "^LANG=" "$CONFIG_FILE" > "$CONFIG_FILE.tmp"
        echo "LANG=$CURRENT_LANG" > "$CONFIG_FILE"
        cat "$CONFIG_FILE.tmp" >> "$CONFIG_FILE"
        rm "$CONFIG_FILE.tmp"
    fi
}

save_project() {
    local name=$1
    local path=$2
    local repos=$3
    
    if [ -f "$CONFIG_FILE" ]; then
        grep -v "^PROJECT|$name|" "$CONFIG_FILE" > "$CONFIG_FILE.tmp"
        mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
    fi
    
    echo "PROJECT|$name|$path|$repos" >> "$CONFIG_FILE"
}

remove_project_config() {
    local name=$1
    if [ -f "$CONFIG_FILE" ]; then
        grep -v "^PROJECT|$name|" "$CONFIG_FILE" > "$CONFIG_FILE.tmp"
        mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
        return 0
    else
        return 1
    fi
}

get_project_details() {
    local name=$1
    if [ -f "$CONFIG_FILE" ]; then
        LINE=$(grep "^PROJECT|$name|" "$CONFIG_FILE")
        if [ ! -z "$LINE" ]; then
            echo "$LINE"
        fi
    fi
}

# ==========================================
# LOCALIZATION ENGINE
# ==========================================
set_language() {
    APP_NAME="MARS"
    APP_LONG_NAME="Microservices Automated Repo Sync"

    if [ "$CURRENT_LANG" == "id" ]; then
        # INDONESIA
        TXT_DESC_TITLE="Deskripsi"
        TXT_APP_DESC="MARS adalah tool CLI manajemen multi-microservices. Mengelola banyak project microservices, sync repo, dan navigasi dengan mudah."
        
        TXT_CMD_INIT="  init                        : Daftarkan microservices baru di folder ini."
        TXT_CMD_INV="  -i,  -inventory              : List SEMUA Project Microservices yang terdaftar."
        
        TXT_CMD_LIST="  -l,  -list [opsi]           : List Repo/Service (Status Git).\n                                  Opsi:\n                                    -i <project>: Cek project tertentu (Tanpa harus cd).\n                                    -r <repo>   : Hanya cek repo tertentu."
        
        TXT_CMD_OPEN="  -o,  -open <project>        : Buka folder root Project.\n                                  Opsi:\n                                    -r <repo>   : Langsung buka folder repo."
        
        TXT_CMD_DEL="  -d,  -delete <project>       : Hapus Project dari config MARS (File aman)."
        
        TXT_CMD_ALL="  -a,  -all                   : Git Fetch/Pull semua repo di project aktif."
        TXT_CMD_REPO="  -r,  -repo <list>           : Target repo spesifik."
        
        TXT_CMD_SWITCH="  -s,  -switch [opsi]         : Pindah branch (Checkout).\n                                  Opsi:\n                                    -b <branch> : Target branch (Default: main).\n                                    -r <repo>   : Hanya switch repo tertentu."
        
        TXT_CMD_LANG="  -lang <en|id>               : Ganti bahasa."
        TXT_CMD_HELP="  -h,  -help                  : Tampilkan bantuan."
        
        TXT_HOW_TO="Contoh Penggunaan"
        TXT_EX_1="1. Cek status project 'Apollo' dari folder manapun:"
        TXT_EX_2="2. Cek status repo 'apollo-kit' di project 'Apollo':"
        TXT_EX_3="3. Cek daftar project yang dimanage (Inventory):"
        TXT_EX_4="4. Switch branch ke 'dev' (Harus di dalam folder project):"
        TXT_EX_5="5. Buka folder project 'Apollo' di Finder:"
        
        TXT_INIT_ASK_NAME="Masukkan Nama Microservice [Default: %s]: "
        TXT_INIT_SAVED="[SUKSES] Project '%s' berhasil didaftarkan dengan %d repositories."
        
        TXT_INV_TITLE="=== Daftar Microservices (Inventory) ==="
        TXT_INV_EMPTY="[INFO] Belum ada microservices yang didaftarkan."
        
        TXT_CTX_DETECT="[INFO] Terdeteksi di project: %s"
        TXT_CTX_USE="[INFO] Menggunakan project: %s"
        TXT_CTX_ERR="[ERROR] Anda tidak berada di folder project terdaftar. Gunakan -o untuk pindah, atau gunakan -l -i <nama_project>."
        
        TXT_DEL_CONFIRM="Hapus konfigurasi project '%s' dari MARS? (File tidak akan dihapus) [y/n]: "
        TXT_DEL_DONE="[SUKSES] Config project dihapus."
        
        TXT_OPEN_ERR="[ERROR] Project '%s' tidak ditemukan."
        TXT_OPEN_REPO_ERR="[ERROR] Repo '%s' tidak ditemukan di project '%s'."
        TXT_OPEN_MSG=">> Membuka: %s"
        
        TXT_LIST_TITLE="=== Status Service: %s ==="
        TXT_ERR_NOT_FOUND="[ERROR] Data tidak ditemukan."

    else
        # ENGLISH
        TXT_DESC_TITLE="Description"
        TXT_APP_DESC="MARS is a multi-microservices CLI tool. Manage multiple projects, sync repos, and navigate easily."

        TXT_CMD_INIT="  init                        : Register new microservices project in this folder."
        TXT_CMD_INV="  -i,  -inventory              : List ALL registered Microservices Projects."
        
        TXT_CMD_LIST="  -l,  -list [options]        : List Repos/Services (Git Status).\n                                  Options:\n                                    -i <project>: Check specific project (Anywhere).\n                                    -r <repo>   : Check specific repo only."
        
        TXT_CMD_OPEN="  -o,  -open <project>        : Open Project root folder.\n                                  Options:\n                                    -r <repo>   : Open specific repo folder."
        
        TXT_CMD_DEL="  -d,  -delete <project>       : Remove Project from MARS config (Files safe)."
        
        TXT_CMD_ALL="  -a,  -all                   : Git Fetch/Pull all repos in active project."
        TXT_CMD_REPO="  -r,  -repo <list>           : Target specific repos."
        
        TXT_CMD_SWITCH="  -s,  -switch [options]      : Switch branch (Checkout).\n                                  Options:\n                                    -b <branch> : Target branch (Default: main).\n                                    -r <repo>   : Switch specific repo only."
        
        TXT_CMD_LANG="  -lang <en|id>               : Change language."
        TXT_CMD_HELP="  -h,  -help                  : Show help."
        
        TXT_HOW_TO="Usage Examples"
        TXT_EX_1="1. Check 'Apollo' project status from anywhere:"
        TXT_EX_2="2. Check 'apollo-kit' repo in 'Apollo' project:"
        TXT_EX_3="3. List managed projects (Inventory):"
        TXT_EX_4="4. Switch branch to 'dev' (Must be inside project folder):"
        TXT_EX_5="5. Open 'Apollo' project folder in Finder:"
        
        TXT_INIT_ASK_NAME="Enter Microservice Name [Default: %s]: "
        TXT_INIT_SAVED="[SUCCESS] Project '%s' registered with %d repositories."
        
        TXT_INV_TITLE="=== Registered Microservices (Inventory) ==="
        TXT_INV_EMPTY="[INFO] No microservices registered yet."
        
        TXT_CTX_DETECT="[INFO] Detected context: %s"
        TXT_CTX_USE="[INFO] Using project: %s"
        TXT_CTX_ERR="[ERROR] You are not in a registered project folder. Use -o to navigate, or use -l -i <project_name>."
        
        TXT_DEL_CONFIRM="Remove project '%s' from MARS config? (Files will NOT be deleted) [y/n]: "
        TXT_DEL_DONE="[SUCCESS] Project config removed."
        
        TXT_OPEN_ERR="[ERROR] Project '%s' not found."
        TXT_OPEN_REPO_ERR="[ERROR] Repo '%s' not found in project '%s'."
        TXT_OPEN_MSG=">> Opening: %s"
        
        TXT_LIST_TITLE="=== Service Status: %s ==="
        TXT_ERR_NOT_FOUND="[ERROR] Data not found."
    fi
}

# ==========================================
# CONTEXT MANAGER
# ==========================================
detect_context() {
    CURRENT_DIR=$(pwd)
    FOUND=0
    
    while IFS= read -r line; do
        if [[ $line == PROJECT\|* ]]; then
            IFS='|' read -r _ P_NAME P_PATH P_REPOS <<< "$line"
            if [[ "$CURRENT_DIR" == "$P_PATH" || "$CURRENT_DIR" == "$P_PATH"/* ]]; then
                ACTIVE_PROJECT_NAME="$P_NAME"
                ACTIVE_ROOT_DIR="$P_PATH"
                IFS=' ' read -r -a ACTIVE_REPOS <<< "$P_REPOS"
                FOUND=1
                break
            fi
        fi
    done < "$CONFIG_FILE"

    if [ $FOUND -eq 1 ]; then
        return 0
    else
        return 1
    fi
}

# ==========================================
# COMMAND FUNCTIONS
# ==========================================

run_init() {
    CURRENT_DIR=$(pwd)
    DEFAULT_NAME=$(basename "$CURRENT_DIR")
    
    printf "$TXT_INIT_ASK_NAME" "$DEFAULT_NAME"
    read INPUT_NAME
    
    PROJECT_NAME="${INPUT_NAME:-$DEFAULT_NAME}"
    
    REPOS=()
    for d in */ ; do
        if [ -d "$d" ] && [ -d "$d/.git" ]; then
            DIR_NAME=${d%/}
            REPOS+=("$DIR_NAME")
        fi
    done
    
    if [ ${#REPOS[@]} -eq 0 ]; then
        echo -e "${RED}[ERROR] No git repos found in $CURRENT_DIR${NC}"
        exit 1
    fi
    
    REPO_STRING="${REPOS[*]}"
    save_project "$PROJECT_NAME" "$CURRENT_DIR" "$REPO_STRING"
    printf "$TXT_INIT_SAVED\n" "$PROJECT_NAME" "${#REPOS[@]}"
}

run_inventory() {
    echo -e "${BLUE}$TXT_INV_TITLE${NC}"
    FOUND=0
    COUNT=0
    if [ -f "$CONFIG_FILE" ]; then
        while IFS= read -r line; do
            if [[ $line == PROJECT\|* ]]; then
                IFS='|' read -r _ P_NAME P_PATH P_REPOS <<< "$line"
                ((COUNT++))
                echo -e " $COUNT. ${CYAN}$P_NAME${NC} ${WHITE}($P_PATH)${NC}"
                FOUND=1
            fi
        done < "$CONFIG_FILE"
    fi
    if [ $FOUND -eq 0 ]; then
        echo -e "${YELLOW}$TXT_INV_EMPTY${NC}"
    fi
}

run_delete() {
    PROJECT_TARGET="$1"
    DETAILS=$(get_project_details "$PROJECT_TARGET")
    if [ -z "$DETAILS" ]; then
        printf "$TXT_ERR_NOT_FOUND\n"
        exit 1
    fi
    printf "$TXT_DEL_CONFIRM" "$PROJECT_TARGET"
    read CONFIRM
    if [[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]]; then
        remove_project_config "$PROJECT_TARGET"
        echo -e "${GREEN}$TXT_DEL_DONE${NC}"
    else
        echo -e "${YELLOW}[INFO] Cancelled.${NC}"
    fi
}

run_open() {
    PROJECT_TARGET="$1"
    REPO_TARGET="$2"
    DETAILS=$(get_project_details "$PROJECT_TARGET")
    
    if [ -z "$DETAILS" ]; then
        printf "$TXT_OPEN_ERR\n" "$PROJECT_TARGET"
        exit 1
    fi
    
    IFS='|' read -r _ P_NAME P_PATH P_REPOS <<< "$DETAILS"
    TARGET_PATH="$P_PATH"
    
    if [ ! -z "$REPO_TARGET" ]; then
        TARGET_PATH="$P_PATH/$REPO_TARGET"
        if [ ! -d "$TARGET_PATH" ]; then
            printf "$TXT_OPEN_REPO_ERR\n" "$REPO_TARGET" "$PROJECT_TARGET"
            exit 1
        fi
    fi
    
    printf "$TXT_OPEN_MSG\n" "$TARGET_PATH"
    if [ "$OS_TYPE" == "macOS" ]; then
        open "$TARGET_PATH"
    elif [ "$OS_TYPE" == "Windows" ]; then
        explorer "$TARGET_PATH"
    else
        xdg-open "$TARGET_PATH"
    fi
}

run_list_services() {
    TARGET_PROJECT=$1
    FILTER_REPO=$2
    
    # 1. Check if Target Project is specified (via -i)
    if [ ! -z "$TARGET_PROJECT" ]; then
        DETAILS=$(get_project_details "$TARGET_PROJECT")
        if [ -z "$DETAILS" ]; then
            printf "$TXT_OPEN_ERR\n" "$TARGET_PROJECT"
            exit 1
        fi
        
        # Load details manually without context detection
        IFS='|' read -r _ P_NAME P_PATH P_REPOS <<< "$DETAILS"
        ACTIVE_PROJECT_NAME="$P_NAME"
        ACTIVE_ROOT_DIR="$P_PATH"
        IFS=' ' read -r -a ACTIVE_REPOS <<< "$P_REPOS"
        
        printf "$TXT_CTX_USE\n" "$ACTIVE_PROJECT_NAME"
        
    else
        # 2. No target specified, try Auto-Detect Context
        if ! detect_context; then
            echo -e "${RED}$TXT_CTX_ERR${NC}"
            exit 1
        fi
        printf "$TXT_CTX_DETECT\n" "$ACTIVE_PROJECT_NAME"
    fi

    # Display List
    printf "$TXT_LIST_TITLE\n" "$ACTIVE_PROJECT_NAME"
    
    for repo in "${ACTIVE_REPOS[@]}"; do
        # Filter Logic
        if [[ -n "$FILTER_REPO" && "$repo" != "$FILTER_REPO" ]]; then
            continue
        fi

        if [ -d "$ACTIVE_ROOT_DIR/$repo" ]; then
            cd "$ACTIVE_ROOT_DIR/$repo" || continue
            BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
            if [ -n "$(git status --porcelain)" ]; then
                STATUS="${RED}[MODIFIED]${NC}"
            else
                STATUS="${GREEN}[CLEAN]${NC}"
            fi
            printf "${CYAN}%-20s${NC} : ${YELLOW}%-20s${NC} %b\n" "$repo" "$BRANCH" "$STATUS"
        fi
    done
}

run_batch_ops() {
    OP_TYPE=$1
    FILTER_REPO=$2
    shift 2
    ARGS=("$@")
    
    if ! detect_context; then
        echo -e "${RED}$TXT_CTX_ERR${NC}"
        exit 1
    fi
    echo -e "${BLUE}Project: $ACTIVE_PROJECT_NAME${NC}"
    TARGET_REPOS=("${ACTIVE_REPOS[@]}")
    for repo in "${TARGET_REPOS[@]}"; do
        # Filter Logic
        if [[ -n "$FILTER_REPO" && "$repo" != "$FILTER_REPO" ]]; then
            continue
        fi
        
        REPO_PATH="$ACTIVE_ROOT_DIR/$repo"
        if [ -d "$REPO_PATH" ]; then
            cd "$REPO_PATH" || continue
            echo -e "${BLUE}>> $repo${NC}"
            case "$OP_TYPE" in
                "update")
                    git fetch origin && git pull origin main
                    ;;
                "switch")
                     git checkout "${ARGS[0]}"
                    ;;
            esac
        fi
    done
}

change_lang() {
    NEW_LANG=$1
    CURRENT_LANG="$NEW_LANG"
    save_lang
    set_language
    echo -e "${GREEN}[INFO] Language updated.${NC}"
}

show_help() {
    echo -e "${MAGENTA}==========================================${NC}"
    echo -e "${MAGENTA}   $APP_NAME  -  $APP_LONG_NAME${NC}"
    echo -e "${MAGENTA}==========================================${NC}"
    echo -e "${CYAN}[$OS_TYPE Detected]${NC}"
    echo ""
    echo "$TXT_USAGE: mars [command] [options]"
    echo ""
    echo -e "${YELLOW}$TXT_CMDS:${NC}"
    echo "$TXT_CMD_INIT"
    echo "$TXT_CMD_INV"
    echo -e "$TXT_CMD_LIST"
    echo -e "$TXT_CMD_OPEN"
    echo "$TXT_CMD_DEL"
    echo "$TXT_CMD_ALL"
    echo -e "$TXT_CMD_SWITCH"
    echo "$TXT_CMD_LANG"
    echo "$TXT_CMD_HELP"
    echo ""
    echo -e "${YELLOW}$TXT_HOW_TO:${NC}"
    echo "  $TXT_EX_1"
    echo "  mars -l -i Apollo"
    echo ""
    echo "  $TXT_EX_2"
    echo "  mars -l -i Apollo -r apollo-kit"
    echo ""
    echo "  $TXT_EX_3"
    echo "  mars -i"
    echo ""
    echo "  $TXT_EX_4"
    echo "  mars -s -b dev"
    echo ""
    echo "  $TXT_EX_5"
    echo "  mars -o Apollo"
    echo ""
}

# ==========================================
# MAIN EXECUTION FLOW
# ==========================================

load_config_lang
set_language
detect_os

CMD=$1

case "$CMD" in
    init)
        run_init
        ;;
    
    -i|-inventory)
        run_inventory
        ;;
        
    -d|-delete)
        if [ -z "$2" ]; then echo -e "${RED}[ERROR] Specify project name.${NC}"; exit 1; fi
        run_delete "$2"
        ;;
        
    -o|-open)
        if [ -z "$2" ]; then echo -e "${RED}[ERROR] Specify project name.${NC}"; exit 1; fi
        REPO_ARG=""
        if [[ "$3" == "-r" || "$3" == "-repo" ]]; then REPO_ARG="$4"; fi
        run_open "$2" "$REPO_ARG"
        ;;
        
    -l|-list)
        TARGET_PROJ=""
        FILTER_REPO=""
        
        # Parse Arguments manually for -l
        shift
        while [[ $# -gt 0 ]]; do
            case $1 in
                -i|-I|-inventory) TARGET_PROJ="$2"; shift 2 ;;
                -r|-repo) FILTER_REPO="$2"; shift 2 ;;
                *) shift ;;
            esac
        done
        
        run_list_services "$TARGET_PROJ" "$FILTER_REPO"
        ;;
        
    -a|-all)
        run_batch_ops "update" ""
        ;;
        
    -s|-switch)
        TARGET="main"
        FILTER=""
        shift
        while [[ $# -gt 0 ]]; do
            case $1 in
                -b|-branch) TARGET="$2"; shift 2 ;;
                -r|-repo) FILTER="$2"; shift 2 ;;
                *) shift ;;
            esac
        done
        run_batch_ops "switch" "$FILTER" "$TARGET"
        ;;
        
    -lang)
        change_lang "$2"
        ;;
        
    -h|-help|*)
        show_help
        ;;
esac
