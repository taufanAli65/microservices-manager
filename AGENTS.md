# MARS (Microservices Automated Repo Sync) Development Rules

## Architecture & Runtime Constraints
- **Pure Bash Modular Architecture**: Keep all source code in Pure Bash (`manager.sh` entrypoint + modular files under `lib/core/`, `lib/commands/`, `lib/graph/`, `lib/agent/`, `locales/`, `templates/agent/`). Do not introduce Node.js, Python, or compiled runtime dependencies for core MARS logic.
- **Bash 3.2 Compatibility**: macOS ships `/bin/bash` 3.2. Avoid Bash 4+ exclusive syntax (`declare -A`, `${var,,}`, `${var^^}`, `mapfile`/`readarray`, `|&`, `local -n`). Use `jq`, `sqlite3`, `awk`, `sed`, `tr`, or `while IFS= read -r` loops instead.
- **Allowed External CLI Tools**: `git`, `jq`, `sqlite3`, and optional `codegraph` (must degrade gracefully when `codegraph` is absent).

## Backward Compatibility & Config Safety
- Maintain 100% backward compatibility with v1.0.0 CLI flags (`init`, `-i`, `-l`, `-o`, `-d`, `-a`, `-s`, `-lang`, `-h`) alongside v2.0 subcommands (`config`, `graph`, `agent`, `list`, `sync`, `switch`, `open`, `delete`, `inventory`).
- Store all user state under `${MARS_HOME:-$HOME/.mars}` (`config.json` and `graphs/<project>.db`). Never hardcode `main` as the pull/switch branch; always resolve via `resolve_target_branch`.
- Never write files into user service repositories unless explicitly invoked via a dedicated command (e.g., `codegraph init` inside `mars graph init`).

## Localization & Modularity
- Every user-facing string must exist in both `locales/en.sh` and `locales/id.sh`.
- Cross-service scanners under `lib/graph/scanners/` must work purely from application code/configs without requiring infra files (`docker-compose`/K8s).

## Verification
- Run `bash -n` on modified `.sh` files and execute `bash tests/run_all.sh` before reporting completion.
- All automated tests must isolate `MARS_HOME` and `HOME` inside temporary directories so real user configs are never modified.
