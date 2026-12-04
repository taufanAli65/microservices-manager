#!/usr/bin/env bash
# MARS Localization: English (en)

TXT_USAGE="Usage"
TXT_CMDS="Commands"
TXT_DESC_TITLE="Description"
TXT_APP_DESC="MARS is a multi-microservices CLI tool for managing repos, branch configs, local cross-service knowledge graphs, and AI agent conventions."

TXT_CMD_INIT="  init [options]              : Register microservices project in current folder (auto-detects branches & convention dir).\n                                  Options:\n                                    -n, --name <name>       : Project name (default: folder name)\n                                    -b, --branch <mode>     : Branch strategy (auto | main | master | <name>)\n                                    -c, --convention <dir>  : Convention folder relative to root (or 'none')\n                                    -y, --yes               : Non-interactive mode (accept defaults)"
TXT_CMD_INV="  -i,  -inventory, inventory  : List ALL registered microservices projects."
TXT_CMD_LIST="  -l,  -list, list [options]  : List repos/services with Git status & configured default branch.\n                                  Options:\n                                    -i <project>            : Check specific project from anywhere\n                                    -r <repo>               : Check specific repo only"
TXT_CMD_OPEN="  -o,  -open, open <project>  : Open project root folder in Finder/Explorer.\n                                  Options:\n                                    -r <repo>               : Open specific repo folder"
TXT_CMD_DEL="  -d,  -delete, delete <proj> : Remove project from MARS config (files remain safe).\n                                  Options:\n                                    -y, --yes               : Skip confirmation prompt"
TXT_CMD_ALL="  -a,  -all, sync [options]   : Fetch & pull repos using configured branch (auto/main/master).\n                                  Options:\n                                    -i <project>            : Target specific project\n                                    -r <repo>               : Sync specific repo only\n                                    -b <branch>             : Override target branch for this run"
TXT_CMD_SWITCH="  -s,  -switch, switch [opts] : Switch branch (checkout).\n                                  Options:\n                                    -b <branch>             : Target branch (defaults to configured branch)\n                                    -r <repo>               : Switch specific repo only\n                                    -i <project>            : Target specific project"
TXT_CMD_CONFIG="  config <subcmd>             : Configure project branches, convention folder, or language.\n                                  Subcommands:\n                                    show [-i <project>]                      : Show config & resolved branches\n                                    branch <auto|main|master|name> [-i <p>]  : Set project branch policy\n                                    repo-branch <repo> <branch|auto> [-i <p>]: Override branch for one repo\n                                    convention <dir|none> [-i <project>]     : Set/clear convention folder\n                                    rescan [-i <project>]                    : Re-scan repos & default branches\n                                    lang <en|id>                             : Change CLI language"
TXT_CMD_REVIEW="  review [post] [pr|url|svc#pr]: Fetch PR/local diff & line ranges for a MARS-registered service, or post inline PR review.\n                                  Options:\n                                    -r, --repo <service>    : Target sibling service repo\n                                    --base <branch>         : Override base branch for local diff\n                                    --local                 : Diff uncommitted working-tree changes against HEAD\n                                    --format <text|json>    : Output format (--json alias)\n                                    post --payload <file>   : Post validated inline comments + summary (never APPROVE)"
TXT_CMD_GRAPH="  graph <subcmd>              : Fully local 2-layer Knowledge Graph (CodeGraph + Cross-Service SQLite).\n                                  Subcommands:\n                                    init [-i <p>] [--no-codegraph]           : Build CodeGraph + cross-service DB\n                                    sync [-i <p>] [--no-codegraph]           : Refresh CodeGraph & cross-service DB\n                                    status [-i <project>]                    : Show graph stats & indexed services\n                                    deps [svc] [--filter <kw>] [-t <type>]   : Show upstream & downstream deps\n                                    impact [svc] [--depth N] [--filter <kw>] : Trace transitive blast radius\n                                    query <kw> [--service <svc>] [-t <type>] : Search routes, RPCs, topics & edges\n                                    explore <query> [-r <repo>] [-i <p>]     : CodeGraph explore + relevant cross-service deps\n                                    link <src> <dst> [-t <type>] [-d <det>]  : Add persistent manual/agent link\n                                    unlink <src> <dst> [-d <detail>]         : Remove/suppress a graph edge\n                                    export [--format mermaid|json|dot] [-o f]: Export cross-service graph"
TXT_CMD_AGENT="  agent <subcmd>              : Multi-agent integration & convention folder auto-discovery.\n                                  Subcommands:\n                                    install [--all|--antigravity|--claude|--cursor|--gemini|--codex]\n                                    uninstall [--all|--antigravity|--claude|--cursor|--gemini|--codex]\n                                    status                                   : Show agent integration status\n                                    detect [--dir <path>]                    : Check if path is managed by MARS\n                                    context [--dir <path>] [--format prompt|json]\n                                                                             : Emit project + convention + graph context\n                                    setup-github-mcp [--mode remote|stdio]   : Merge GitHub MCP into ~/.gemini/config/mcp_config.json"
TXT_CMD_LANG="  -lang, --lang <en|id>       : Change CLI language."
TXT_CMD_VERSION="  -v,  -version, --version    : Show MARS version."
TXT_CMD_HELP="  -h,  -help, --help, help    : Show this help."

TXT_HOW_TO="Usage Examples"
TXT_EX_1="1. Register current microservices root (auto-detect main/master & convention dir):"
TXT_EX_2="2. Force all repos in active project to sync from master (or return to auto):"
TXT_EX_3="3. Configure convention folder & refresh project repos:"
TXT_EX_4="4. Build local cross-service Knowledge Graph & check impact:"
TXT_EX_5="5. Install MARS globally into Antigravity / Claude / Cursor / Gemini / Codex:"
TXT_EX_6="6. Check status of project 'Apollo' from anywhere:"

TXT_INIT_ASK_NAME="Enter Microservices Project Name [Default: %s]: "
TXT_INIT_ASK_BRANCH="Default branch strategy [auto/main/master] [Default: %s]: "
TXT_INIT_ASK_CONV="Convention folder (relative to root, or 'none') [Default: %s]: "
TXT_INIT_SAVED="[SUCCESS] Project '%s' registered with %d repositories (branch mode: %s)."
TXT_INIT_NO_REPOS="[ERROR] No git repositories found in %s"

TXT_INV_TITLE="=== Registered Microservices (Inventory) ==="
TXT_INV_EMPTY="[INFO] No microservices registered yet."

TXT_CTX_DETECT="[INFO] Detected context: %s"
TXT_CTX_USE="[INFO] Using project: %s"
TXT_CTX_ERR="[ERROR] You are not in a registered project folder. Use 'mars -o <project>' to navigate, or pass '-i <project>'."

TXT_DEL_CONFIRM="Remove project '%s' from MARS config? (Files will NOT be deleted) [y/n]: "
TXT_DEL_DONE="[SUCCESS] Project config removed."
TXT_DEL_CANCEL="[INFO] Cancelled."

TXT_OPEN_ERR="[ERROR] Project '%s' not found."
TXT_OPEN_REPO_ERR="[ERROR] Repo '%s' not found in project '%s'."
TXT_OPEN_MSG=">> Opening: %s"

TXT_LIST_TITLE="=== Service Status: %s ==="
TXT_ERR_NOT_FOUND="[ERROR] Project not found."
TXT_LANG_UPDATED="[OK] Language updated to: %s"
TXT_LANG_INVALID="[ERROR] Unsupported language '%s'. Use 'en' or 'id'."
