# MARS (Microservices Automated Repo Sync) Development Rules

> **Mandatory Convention Enforcement**: Before designing, adding, or modifying any code, scanner, query, MCP tool, template, or test in this repository, read [docs/CONVENTIONS.md](docs/CONVENTIONS.md) and strictly follow every convention below. Do not deviate from these patterns.

## 1. Architecture & Runtime Constraints
- **Pure Bash Modular Architecture**: Keep all core code in Pure Bash (`manager.sh` entrypoint + modular files under `lib/core/`, `lib/commands/`, `lib/graph/`, `lib/agent/`, `locales/`, `templates/agent/`). Never introduce Node.js, Python, or compiled runtime dependencies for core MARS logic.
- **Bash 3.2 Compatibility**: macOS ships `/bin/bash` 3.2. Never use Bash 4+ syntax (`declare -A`, `${var,,}`, `${var^^}`, `mapfile`/`readarray`, `|&`, `&>>`, `local -n`). Use `jq`, `sqlite3`, `awk`, `sed`, `tr`, `to_lower`, or `while IFS= read -r` loops instead.
- **Allowed External CLI Tools**: `git`, `jq`, `sqlite3`, POSIX utilities, and optional `codegraph` (must degrade gracefully when `codegraph` is absent).
- **Portability & Safety**: Start scripts with `#!/usr/bin/env bash`, use `local` for function variables, guard optional args under `set -u` (`${1:-}`), resolve paths via `abs_dir` (no GNU `realpath -m`), clean up all `mktemp` files, and respect `NO_COLOR=1`.

## 2. Naming, Logging & Data Safety
- **Naming**: Public functions use module-prefixed `snake_case` (`run_*`, `config_*`, `git_*`, `graph_*`, `scan_*_relations`, `agent_*`); private helpers use a leading underscore (`_*`); globals/locales use `UPPER_SNAKE_CASE` (`MARS_*`, `ACTIVE_*`, `TXT_*`).
- **Logging**: Use `log_info`/`log_ok` (stdout) and `log_warn`/`log_err` (stderr).
- **Atomic Writes & SQL Escaping**: Write config/override/rule updates to `<file>.tmp.$$` then `mv`. Escape all SQLite string interpolations via `sql_escape` (or `esc()` in batched `awk` transactions).
- **State Isolation & Branches**: Store all user state under `${MARS_HOME:-$HOME/.mars}`. Never write files into user service repositories unless explicitly invoked via a dedicated command (e.g., `codegraph init` inside `mars graph init`). Never hardcode `main`; always resolve via `resolve_target_branch`.

## 3. Graph Scanners, Query Relevance & MCP Sync
- **Zero-Infra Scanners**: Scanners under `lib/graph/scanners/` must rely purely on application code/configs (no `docker-compose`/K8s required), filter boilerplate routes & noise topics, gate ambiguous HTTP routes on URL/host evidence or unique multi-segment ownership, and never self-link.
- **Relevance-First Queries**: Keep `graph_search_query` detail-first and multi-token ranked; keep `deps`/`impact`/`explore` filterable without matching a queried service's own name; keep `[MARS_CONTEXT]` (`graph_compact_summary_for_service`) high/manual-confidence and capped at 3 details per `(service, type)` pair.
- **CLI & MCP Parity**: Preserve 100% backward compatibility with v1.0.0 CLI flags (`init`, `-i`, `-l`, `-o`, `-d`, `-a`, `-s`, `-lang`, `-h`, `-v`) and v2.0 subcommands. Any new CLI flag or MCP argument must be optional. Keep `templates/agent/antigravity/mcp_server.sh` (`tools/list`, fast-path, CLI fallback, workspace isolation) in sync with `lib/graph/graph_cmd.sh`.

## 4. Localization & Mandatory Verification
- **Localization Parity**: Every user-facing `TXT_*` string and help update must exist in both `locales/en.sh` and `locales/id.sh`.
- **Idempotent Agent Install**: Preserve user rule files using `<!-- MARS_START -->` / `<!-- MARS_END -->` markers (`_upsert_marker_block` / `_remove_marker_block`).
- **Verification Gate**: Before reporting completion, always:
  1. Run `bash -n` on all modified `.sh` files.
  2. Add/update isolated tests in `tests/` (isolating `MARS_HOME` and `HOME` in temp directories with local bare git remotes) and run `bash tests/run_all.sh` until all suites pass.
