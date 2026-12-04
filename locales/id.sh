#!/usr/bin/env bash
# MARS Localization: Indonesian (id)

TXT_USAGE="Penggunaan"
TXT_CMDS="Perintah"
TXT_DESC_TITLE="Deskripsi"
TXT_APP_DESC="MARS adalah tool CLI manajemen multi-microservices untuk sync repo, config branch, local cross-service knowledge graph, dan konvensi AI agent."

TXT_CMD_INIT="  init [opsi]                 : Daftarkan project microservices di folder ini (auto-detect branch & folder konvensi).\n                                  Opsi:\n                                    -n, --name <nama>       : Nama project (default: nama folder)\n                                    -b, --branch <mode>     : Strategi branch (auto | main | master | <nama>)\n                                    -c, --convention <dir>  : Folder konvensi relatif dari root (atau 'none')\n                                    -y, --yes               : Mode non-interaktif (pakai nilai default)"
TXT_CMD_INV="  -i,  -inventory, inventory  : List SEMUA project microservices yang terdaftar."
TXT_CMD_LIST="  -l,  -list, list [opsi]     : List repo/service dengan status Git & default branch.\n                                  Opsi:\n                                    -i <project>            : Cek project tertentu dari mana saja\n                                    -r <repo>               : Hanya cek repo tertentu"
TXT_CMD_OPEN="  -o,  -open, open <project>  : Buka folder root project di Finder/Explorer.\n                                  Opsi:\n                                    -r <repo>               : Langsung buka folder repo"
TXT_CMD_DEL="  -d,  -delete, delete <proj> : Hapus project dari config MARS (file tetap aman).\n                                  Opsi:\n                                    -y, --yes               : Lewati konfirmasi"
TXT_CMD_ALL="  -a,  -all, sync [opsi]      : Fetch & pull repo sesuai config branch (auto/main/master).\n                                  Opsi:\n                                    -i <project>            : Target project tertentu\n                                    -r <repo>               : Sync repo tertentu saja\n                                    -b <branch>             : Override target branch khusus run ini"
TXT_CMD_SWITCH="  -s,  -switch, switch [opsi] : Pindah branch (checkout).\n                                  Opsi:\n                                    -b <branch>             : Target branch (default mengikuti config branch)\n                                    -r <repo>               : Hanya switch repo tertentu\n                                    -i <project>            : Target project tertentu"
TXT_CMD_CONFIG="  config <subcmd>             : Atur config branch, folder konvensi, atau bahasa.\n                                  Subcommand:\n                                    show [-i <project>]                      : Lihat config & branch tiap repo\n                                    branch <auto|main|master|name> [-i <p>]  : Atur strategi branch project\n                                    repo-branch <repo> <branch|auto> [-i <p>]: Override branch untuk 1 repo\n                                    convention <dir|none> [-i <project>]     : Atur/hapus folder konvensi\n                                    rescan [-i <project>]                    : Scan ulang repo & default branch\n                                    lang <en|id>                             : Ganti bahasa CLI"
TXT_CMD_REVIEW="  review [post] [pr|url|svc#pr]: Ambil diff PR/lokal & range baris untuk service MARS, atau post inline PR review.\n                                  Opsi:\n                                    -r, --repo <service>    : Target repo sibling service\n                                    --base <branch>         : Override base branch untuk diff lokal\n                                    --local                 : Diff perubahan working-tree yang belum di-commit terhadap HEAD\n                                    --format <text|json>    : Format output (alias --json)\n                                    post --payload <file>   : Post inline comment tervalidasi + summary (tidak pernah APPROVE)"
TXT_CMD_GRAPH="  graph <subcmd>              : Local 2-layer Knowledge Graph (CodeGraph + Cross-Service SQLite).\n                                  Subcommand:\n                                    init [-i <p>] [--no-codegraph]           : Bangun CodeGraph + cross-service DB\n                                    sync [-i <p>] [--no-codegraph]           : Refresh CodeGraph & cross-service DB\n                                    status [-i <project>]                    : Lihat statistik graph & service\n                                    deps [svc] [--filter <kw>] [-t <type>]   : Lihat upstream & downstream deps\n                                    impact [svc] [--depth N] [--filter <kw>] : Lacak dampak perubahan lintas service\n                                    query <kw> [--service <svc>] [-t <type>] : Cari route, RPC, topic & edge\n                                    explore <query> [-r <repo>] [-i <p>]     : CodeGraph explore + relasi lintas service relevan\n                                    link <src> <dst> [-t <type>] [-d <det>]  : Tambah relasi manual/agent permanen\n                                    unlink <src> <dst> [-d <detail>]         : Hapus/abaikan relasi di graph\n                                    export [--format mermaid|json|dot] [-o f]: Ekspor cross-service graph"
TXT_CMD_AGENT="  agent <subcmd>              : Integrasi multi-agent & auto-discovery folder konvensi.\n                                  Subcommand:\n                                    install [--all|--antigravity|--claude|--cursor|--gemini|--codex]\n                                    uninstall [--all|--antigravity|--claude|--cursor|--gemini|--codex]\n                                    status                                   : Cek status instalasi agent\n                                    detect [--dir <path>]                    : Cek apakah folder dimanage MARS\n                                    context [--dir <path>] [--format prompt|json]\n                                                                             : Cetak konteks project + konvensi + graph\n                                    setup-github-mcp [--mode remote|stdio]   : Merge konfigurasi GitHub MCP ke ~/.gemini/config/mcp_config.json"
TXT_CMD_LANG="  -lang, --lang <en|id>       : Ganti bahasa CLI."
TXT_CMD_VERSION="  -v,  -version, --version    : Tampilkan versi MARS."
TXT_CMD_HELP="  -h,  -help, --help, help    : Tampilkan bantuan ini."

TXT_HOW_TO="Contoh Penggunaan"
TXT_EX_1="1. Daftarkan folder microservices saat ini (auto-detect main/master & convention dir):"
TXT_EX_2="2. Paksa semua repo di project aktif sync dari master (atau balik ke auto):"
TXT_EX_3="3. Atur folder konvensi & scan ulang repo project:"
TXT_EX_4="4. Bangun local cross-service Knowledge Graph & cek dampak perubahan:"
TXT_EX_5="5. Install MARS global ke Antigravity / Claude / Cursor / Gemini / Codex:"
TXT_EX_6="6. Cek status project 'Apollo' dari folder manapun:"

TXT_INIT_ASK_NAME="Masukkan Nama Project Microservices [Default: %s]: "
TXT_INIT_ASK_BRANCH="Strategi default branch [auto/main/master] [Default: %s]: "
TXT_INIT_ASK_CONV="Folder konvensi (relatif dari root, atau 'none') [Default: %s]: "
TXT_INIT_SAVED="[SUKSES] Project '%s' berhasil didaftarkan dengan %d repositories (mode branch: %s)."
TXT_INIT_NO_REPOS="[ERROR] Tidak ada repository git ditemukan di %s"

TXT_INV_TITLE="=== Daftar Microservices (Inventory) ==="
TXT_INV_EMPTY="[INFO] Belum ada microservices yang didaftarkan."

TXT_CTX_DETECT="[INFO] Terdeteksi di project: %s"
TXT_CTX_USE="[INFO] Menggunakan project: %s"
TXT_CTX_ERR="[ERROR] Anda tidak berada di folder project terdaftar. Gunakan 'mars -o <project>' untuk pindah, atau sertakan '-i <project>'."

TXT_DEL_CONFIRM="Hapus konfigurasi project '%s' dari MARS? (File tidak akan dihapus) [y/n]: "
TXT_DEL_DONE="[SUKSES] Config project dihapus."
TXT_DEL_CANCEL="[INFO] Dibatalkan."

TXT_OPEN_ERR="[ERROR] Project '%s' tidak ditemukan."
TXT_OPEN_REPO_ERR="[ERROR] Repo '%s' tidak ditemukan di project '%s'."
TXT_OPEN_MSG=">> Membuka: %s"

TXT_LIST_TITLE="=== Status Service: %s ==="
TXT_ERR_NOT_FOUND="[ERROR] Project tidak ditemukan."
TXT_LANG_UPDATED="[OK] Bahasa diperbarui ke: %s"
TXT_LANG_INVALID="[ERROR] Bahasa '%s' tidak didukung. Gunakan 'en' atau 'id'."
