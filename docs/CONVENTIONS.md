# MARS Engineering Conventions

This document captures the concrete engineering conventions derived from the existing MARS (`microservices-manager`) codebase. All human contributors and AI agents **must** follow these conventions when adding or modifying features.

---

## 1. Architecture & Module Boundaries

- **Pure Bash Modular Architecture**: All core runtime logic is written in Pure Bash. Never introduce Node.js, Python, Go, or compiled runtime dependencies for MARS core features.
- **Allowed External CLI Tools**: `git`, `jq`, `sqlite3`, standard POSIX utilities (`awk`, `sed`, `tr`, `find`, `xargs`, `grep`), and optional `codegraph` (must degrade gracefully when absent).
- **Entrypoint (`manager.sh`)**:
  - Resolves `MARS_ROOT` safely through symlinks (`_mars_resolve_root`).
  - Sources core modules first, then command modules, then optional graph/agent modules.
  - Raises soft FD limit (`ulimit -n 2048`) when macOS defaults to `256`.
- **Directory Ownership**:
  - `lib/core/`: Shared primitives only (`constants.sh`, `utils.sh`, `i18n.sh`, `git.sh`, `config.sh`, `context.sh`). No command-specific UI flows.
  - `lib/commands/`: Top-level CLI subcommand handlers (`run_<command>`).
  - `lib/graph/`: SQLite schema/DB layer (`schema.sql`, `db.sh`), CodeGraph wrapper (`codegraph.sh`), query/traversal engine (`query.sh`), CLI router (`graph_cmd.sh`), and polyglot scanners (`lib/graph/scanners/`).
  - `lib/agent/`: Convention discovery (`convention.sh`), prompt/JSON context builder (`context_gen.sh`), multi-agent installer (`installer.sh`), CLI router (`agent_cmd.sh`).
  - `locales/`: Internationalization strings (`en.sh`, `id.sh`).
  - `templates/agent/`: Agent rules, skills, hooks, and stdio MCP server templates rendered with `__MARS_BIN__` / `__PLUGIN_DIR__` placeholders.
  - `tests/`: Isolated Pure Bash test suites (`test_helper.sh`, `run_all.sh`, `test_*.sh`).

---

## 2. Bash 3.2 Compatibility & Portability

macOS ships `/bin/bash` 3.2. Every shell script in this repository must run cleanly on Bash 3.2 and Linux Bash.

- **Header & Strictness**:
  - Start every `.sh` file with `#!/usr/bin/env bash`.
  - Use `set -u` in entrypoints (`manager.sh`, `mcp_server.sh`, `tests/*.sh`) and always guard optional variables/arguments with default expansion (`${1:-}`, `${var:-default}`).
  - Add `# shellcheck source=...` above `source` statements.
- **Forbidden Bash 4+ Syntax**:
  - No `declare -A` (associative arrays)
  - No `${var,,}` / `${var^^}` (case modification)
  - No `mapfile` / `readarray`
  - No `|&` or `&>>`
  - No `local -n` (namerefs)
- **Approved Idioms**:
  - Lowercasing: `to_lower "$s"` or `printf '%s' "$s" | tr '[:upper:]' '[:lower:]'`.
  - Line iteration: `while IFS= read -r line || [ -n "$line" ]; do ... done`.
  - Structured data & maps: `jq` (JSON), `sqlite3` (relational/graph), `awk` (in-memory maps & batching).
  - Physical paths: `abs_dir "$path"` (never GNU-only `realpath -m`).
  - Temp files in scanners: prefer `mktemp` + `xargs -0 awk` / batched `sqlite3 < "$sql_batch"` over nested process substitutions to avoid macOS FD limits; always `rm -f` temp files before returning.
  - Colors: use constants from `lib/core/constants.sh` so `NO_COLOR=1` is respected everywhere.

---

## 3. Naming & Logging Conventions

- **Public Functions**: `snake_case` prefixed by domain/module:
  - Commands: `run_init`, `run_list_services`, `run_graph_cmd`, `run_agent_cmd`
  - Core/Config/Git: `config_*`, `git_*`, `detect_context`, `load_project_context`, `resolve_project_or_context`, `resolve_target_branch`
  - Graph: `graph_db_*`, `graph_show_*`, `graph_search_*`, `graph_export`, `graph_override_*`, `scan_*_relations`
  - Agent: `agent_*`, `discover_convention_*`
- **Private Helpers**: Prefix with a leading underscore (`_mars_*`, `_http_*`, `_pkg_*`, `_graph_*`, `_render_*`, `_install_*`, `_jsonrpc_*`).
- **Variables**:
  - Globals/constants/locales: `UPPER_SNAKE_CASE` (`MARS_*`, `ACTIVE_*`, `TXT_*`).
  - Function variables: always declare `local` (lowercase `snake_case`).
- **Logging**:
  - Informational/success messages: `log_info`, `log_ok` (stdout).
  - Warnings/errors: `log_warn`, `log_err` (stderr, `>&2`).

---

## 4. Config, State & Database Safety

- **State Directory**: Store all user state under `${MARS_HOME:-$HOME/.mars}` (`config.json`, `graphs/<slug>.db`, `graphs/<slug>.overrides.json`). Never pollute user service repositories unless explicitly invoked by a dedicated command (e.g. `codegraph init` inside `mars graph init`).
- **Atomic File Writes**: Whenever mutating `config.json`, `overrides.json`, or user agent rule files, write to a sibling temp file (`${file}.tmp.$$`) and atomically `mv` it into place (see `config_jq_update`, `graph_override_add_link`, `_upsert_marker_block`).
- **SQLite Hygiene**:
  - Always escape interpolated strings with `sql_escape` (or `esc()` inside `awk` batch generators).
  - Wrap bulk inserts inside `BEGIN TRANSACTION; ... COMMIT;`.
  - Never create self-referencing edges (`[ "$src" = "$dst" ] && return 0`).
- **Branch Resolution**: Never hardcode `main` or `master` for sync/switch operations; always resolve via `resolve_target_branch "$project" "$repo"`.
- **Idempotent Agent Rules**: Modify user markdown rule files only inside `<!-- MARS_START -->` ... `<!-- MARS_END -->` markers via `_upsert_marker_block` / `_remove_marker_block` so existing user rules remain intact.

---

## 5. Cross-Service Graph Scanners & Query Relevance

- **Zero-Infra Polyglot Scanners (`lib/graph/scanners/`)**:
  - Must work purely from application code, `.proto`, OpenAPI/Swagger specs, env/config files, and package manifests — never require `docker-compose.yml` or Kubernetes manifests.
- **False-Positive Prevention**:
  - Filter generic/boilerplate HTTP routes (`/health*`, `/ready*`, `/live*`, `/metrics`, `/status`, `/swagger*`, `/api/v1`, generic single-segment CRUD paths) and non-topic event strings (`content-type`, `x-*`, `utf-8`, file extensions, generic DOM/error literals).
  - Gate HTTP route edge creation on either explicit target URL/host/env/FeignClient evidence **or** a unique multi-segment route owned by only one service.
  - Use boundary-aware regex matching for route detection to avoid prefix collisions.
- **Query & Traversal Relevance (`lib/graph/query.sh`)**:
  - `graph_search_query`: Multi-token matching with detail-first relevance scoring. Service/type-only matches are allowed only as a capped fallback (`LIMIT 10`) when no detail-level match exists.
  - `graph_show_deps`: Optional `filter` must match against `detail`, `relation_type`, and the **peer** service (never the queried service's own name).
  - `graph_show_impact`: Optional hop-1 `filter` and cross-hop `type` filters scope blast-radius traversal to the relevant endpoint, topic, or protocol.
  - `mars graph explore <query> -r <repo>`: Layer 2 must filter cross-service context by `<query>` instead of dumping all dependencies.
  - `graph_compact_summary_for_service` (`[MARS_CONTEXT]`): Include `high`/`manual` confidence edges only, and cap displayed details at 3 examples per `(service, relation_type)` pair with `(+N more)`.

---

## 6. CLI & MCP Backward Compatibility

- **CLI Flags**: Maintain 100% compatibility with v1.0.0 flags (`init`, `-i`, `-l`, `-o`, `-d`, `-a`, `-s`, `-lang`, `-h`, `-v`) alongside v2.0 subcommands (`config`, `graph`, `agent`, `list`, `sync`, `switch`, `open`, `delete`, `inventory`).
- **Additive Evolution**: New CLI flags and MCP tool arguments must be **optional** with backward-compatible defaults.
- **MCP Server (`templates/agent/antigravity/mcp_server.sh`)**:
  - Always enforce `_validate_workspace_isolation` before executing any tool.
  - Keep `tools/list` JSON schemas, `_handle_tool_call` fast-path (`FAST_PATH_READY=1`), CLI fallback args, and `lib/graph/graph_cmd.sh` strictly in sync.
  - Set `export NO_COLOR=1` so JSON-RPC responses never contain ANSI escape codes.

---

## 7. Localization & Testing Requirements

- **Localization Parity**: Every user-facing `TXT_*` string must exist in both `locales/en.sh` and `locales/id.sh`. Update help text in both files whenever adding or modifying commands/flags.
- **Test Isolation**:
  - Put tests in `tests/test_*.sh` using `tests/test_helper.sh` (`setup_isolated_env` + `trap teardown_isolated_env EXIT`).
  - Isolate `HOME`, `MARS_HOME`, and `MARS_LEGACY_CONFIG_FILE` inside `TEST_TMP_BASE` so real user configs are never touched.
  - Use local bare git remotes (`create_git_repo_with_origin`) so tests run offline and deterministically.
  - Register any new test suite in `tests/run_all.sh`.
- **Mandatory Verification Gate**:
  1. Run `bash -n` on all modified `.sh` files.
  2. Run `bash tests/run_all.sh` and verify 0 failures before completing work.
