# MARS – Microservices Automated Repo Sync (v2.0)

MARS is a lightweight, **Pure Bash modular** CLI for teams managing multi-repo microservices. Beyond batch Git sync and inventory navigation, MARS v2.0 adds configurable `main`/`master` branch detection, a **fully local 2-layer Cross-Service Knowledge Graph** (`codegraph` + SQLite), and **multi-agent integration** with automatic convention-folder discovery (e.g., `apollo-convention`).

## Features
- **Modular Pure Bash Architecture**: Clean modules under `lib/core/`, `lib/commands/`, `lib/graph/`, `lib/agent/`, `locales/`, and `templates/agent/` (Bash 3.2+ compatible for macOS, Linux, Git Bash/WSL).
- **100% Backward Compatible CLI**: Keeps all v1.0.0 flags (`init`, `-i`, `-l`, `-o`, `-d`, `-a`, `-s`, `-lang`, `-h`) alongside modern subcommands (`config`, `graph`, `agent`, `list`, `sync`, `switch`, `open`, `delete`, `inventory`).
- **Nested Workspaces & Domains**: Discovers repos up to 3 levels deep (`<root>/<domain>/<repo>`), stores each repo's `path`, `domain` (parent folder) and `stack` (`maven`, `gradle`, `angular`, `android`, `ios`, `flutter`, `node`, `other`), skips git worktrees, and aborts on duplicate repo names. `list`, `sync`, `switch` and `graph` accept `--domain <folder>`.
- **Safe Batch Git**: `sync` is fast-forward only and parallel (`sync.jobs`); dirty, detached, diverged or upstream-less repos are skipped untouched. Optional Markdown report of new branches and moved default branches (`sync.report_dir`), piped into `sync.insight_cmd` when something changed. `switch` requires a scope (`-r`, `--domain` or `--all`) and never creates a branch except a tracking branch from `origin`.
- **Smart Config & Branch Engine**:
  - Migrates legacy `~/.mars_config` automatically to `~/.mars/config.json` (backing up `~/.mars_config.bak`).
  - Auto-detects each repository's default branch (`origin/HEAD` → `main` → `master` → current branch) during `mars init`.
  - Switch between `auto` (per-repo detected branch), fixed project-wide `main`/`master` (`mars config branch master`), or per-repo overrides (`mars config repo-branch <repo> <branch>`).
- **Fully Local 2-Layer Knowledge Graph**:
  - **Layer 1 (Intra-Service)**: Orchestrates local `codegraph` CLI per repo (`.codegraph/`) on request (`--codegraph` with `-r` or `--domain`), gracefully degrading if `codegraph` is absent.
  - **Layer 2 (Cross-Service)**: Local SQLite database (`~/.mars/graphs/<project>.db`) with pluggable polyglot code-level scanners (**zero infra files required**): HTTP/REST routes & calls, Spring Cloud Gateway routes, gRPC/Protobuf, Event/Topic pub-sub, Shared Packages/SDKs (Maven & Gradle), plus persistent manual/agent overrides (`~/.mars/graphs/<project>.overrides.json`).
  - Optional `url_rules` resolve service URLs (gateway host aliases → first path segment → host regex patterns); internal hosts that match no repo show up as `external:<host>` under "Unresolved hosts" in `mars graph status`.
  - Transitive blast-radius analysis (`mars graph impact`), dependency inspection (`mars graph deps`), search (`mars graph query`), and `mermaid` / `json` / `dot` export.
- **Multi-Agent Integration & Convention Auto-Discovery**:
  - Auto-detects project convention folders (e.g., `apollo-convention`) containing `AGENTS.md`, `GEMINI.md`, `CLAUDE.md`, `rules/*.md`, `skills/*/SKILL.md`, `.agents/`, or markdown docs.
  - Installs globally into **Antigravity** (Native Global Plugin with `SessionStart` auto-injection hook, rule, and skill; the default of a plain `mars agent install`), plus **Claude Code**, **Cursor**, **Gemini CLI**, and **Codex CLI** on request — without polluting any service repository's Git tree.
  - Context adapts to where the agent is opened (project root, domain folder, or repo), is capped at `MARS_CONTEXT_MAX_LINES` (default 60), and points at the convention folders for the repo's stack when `stack_conventions` is set.
- **Bilingual CLI**: English and Indonesian (`mars -lang en|id` or `mars config lang en|id`).

## Prerequisites
- macOS, Linux, or Windows (Git Bash / WSL)
- `git`
- `jq` (for JSON config & hook payloads)
- `sqlite3` (for `mars graph`)
- `codegraph` *(optional, recommended for Layer 1 intra-service symbol indexing)*

## Installation
```bash
git clone https://github.com/taufanAli65/microservices-manager.git microservices-manager
cd microservices-manager
chmod +x manager.sh

# Optional: symlink to PATH (symlink resolution is built-in)
ln -s "$(pwd)/manager.sh" /usr/local/bin/mars
```

## Quick Start

### 1. Register a Microservices Root (`mars init`)
```bash
cd /path/to/your-microservices-root
mars init
```
MARS auto-detects every Git repo (flat or grouped in domain folders up to 3 levels deep), each repo's default branch (`main`/`master`), and any convention folder (e.g., `apollo-convention`). Non-interactive flags are also supported; `--convention` takes a path relative to the root or an absolute path:
```bash
mars init -y --name apollo --branch auto --convention apollo-convention
```
Re-running `init` or `mars config rescan` keeps per-repo branch overrides and every setting stored with `mars config set`.

### 2. Configure Branch Strategy & Sync
```bash
mars config show                     # View project config & effective branches
mars config branch master            # Pull/switch ALL repos using 'master'
mars config branch main              # Pull/switch ALL repos using 'main'
mars config branch auto              # Use each repo's own auto-detected branch
mars config repo-branch pay-svc dev  # Override a single repo's branch

mars -l                              # Git status + resolved sync branch per repo (grouped by domain)
mars list --domain payments          # Only repos in the 'payments' folder
mars -a                              # Fast-forward all repos (parallel; unsafe repos skipped)
mars sync -r payment-service         # Sync a single repo
mars sync --domain payments          # Sync one domain folder
mars sync insight                    # Rerun sync.insight_cmd on the latest report
mars switch --domain payments -b develop   # Switch one domain to 'develop'
mars -s --all -b develop             # Switch every repo (scope is mandatory)
```

### Project Settings (`mars config set`)
Optional project keys, stored as JSON in `~/.mars/config.json` (`null` removes a key; `mars config show` lists them):

| Key | Purpose |
|-----|---------|
| `ignore` | Repo-name globs excluded from the graph |
| `stack_conventions` | Stack → convention sub-folders shown to agents |
| `url_rules` | URL → repo resolution for the HTTP and gateway scanners |
| `sync` | `jobs` (default 8), `report_dir` (relative to root), `insight_cmd` (reads the report on stdin) |
| `domain_source` | TSV (`<domain><TAB><repo>`) checked against folder domains; defaults to `<root>/team-mapping.tsv` |

```bash
mars config set ignore '["*-backup","*-example","*-test"]'
mars config set stack_conventions '{"maven":["java","spring-boot"],"angular":["typescript","angular"],"android":["kotlin","android"],"ios":["swift","ios"]}'
mars config set url_rules '{
  "internal_domain": "example.com",
  "host_aliases": { "internal*.example.com": "internal-gateway" },
  "host_patterns": [ { "match": "^(?<x>[a-z0-9-]+?)-(?:(?:dev|sit|uat)-)?api\\.example\\.com$", "repo": "{x}-service" } ]
}'
mars config set sync '{"jobs":8,"report_dir":".pull-reports","insight_cmd":""}'
```

### 3. Build & Query Local Cross-Service Knowledge Graph
```bash
mars graph init                      # Build the cross-service SQLite DB for every repo
mars graph sync --domain payments    # Rescan one domain; edges of other repos are kept
mars graph sync -r payment-service --codegraph  # Also (re)index CodeGraph for that repo
mars graph status                    # Stats, indexed services, unresolved internal hosts
mars graph deps payment-service      # Show upstream callers & downstream dependencies
mars graph impact payment-service --depth 3   # Transitive blast radius across services
mars graph query payment.completed   # Search routes, RPCs, topics, packages, and edges
mars graph explore "charge" -r payment-service # Layer 1 CodeGraph + Layer 2 cross-service
mars graph link svc-a svc-b -t manual -d "webhook"  # Persist manual/agent edge
mars graph unlink svc-a svc-b -d "webhook"          # Remove/suppress edge
mars graph export --format mermaid   # Export diagram (mermaid | json | dot)
```

### 4. Multi-Agent Integration (Antigravity, Claude Code, Cursor, Gemini CLI, Codex)
```bash
mars agent install                   # Install the Native Antigravity Plugin (~/.gemini/config/plugins/mars/)
mars agent install --antigravity     # Same, explicitly
mars agent install --all             # Install into all 5 supported agents
mars agent status                    # Check installation status
mars agent context                   # Preview context injected for current directory
mars agent uninstall --all           # Cleanly uninstall (preserves your existing rules)
```
When an agent opens a MARS-registered project root, a domain folder, or **any** service repository inside it (Antigravity passes every `workspacePaths` entry), Antigravity's `SessionStart` hook (and the global rules for Claude/Cursor/Gemini/Codex) automatically detects the MARS project, surfaces all rules/skills/docs from your convention folder (e.g., `apollo-convention`), and supplies the active service's cross-service graph context.

#### Built-in `/solutioning` & `/make-cards` Skills
`mars agent install` also installs `/solutioning` and `/make-cards` into **Antigravity**, **Claude Code**, and **Gemini CLI**:
- **`/solutioning`**: Inside any MARS-registered workspace, automatically explores `[MARS_CONTEXT]`, cross-service dependencies/blast radius (`mars graph`), project conventions, and the active codebase, runs an interactive one-question-at-a-time `/grill-me` interview, and generates a standardized 8-section **Solutioning Document** (*Metadata Header, Executive Summary, Problem Statement, Solution Architecture, Implementation Phases, Migration Strategy, Success Criteria, Risk Assessment*) saved centrally at `<Project Root>/.mars/solutioning/<YYYY-MM-DD>-<slug>.md` (plus an Antigravity Artifact).
- **`/make-cards`**: Breaks down a Solutioning Document into Jira cards (*User Story Title, 10–20 word Description, technical Definition of Done, non-technical Acceptance Criteria, and Story Point 1/2/3/5*). Requires an existing solutioning artifact in chat, a combined `/solutioning /make-cards` invocation, or an attached solutioning document file (strictly rejected otherwise).

Panduan pemakaian lengkap (Bahasa Indonesia): [`docs/PANDUAN.md`](docs/PANDUAN.md).

## Directory Structure
```text
microservices-manager/
├── manager.sh               # Symlink-safe CLI entrypoint & command router
├── AGENTS.md                # Development rules for MARS contributors/agents
├── locales/                 # en.sh, id.sh
├── lib/
│   ├── core/                # constants, utils, i18n, git, config, context
│   ├── commands/            # init, inventory, list, open, delete, batch, config_cmd, help
│   ├── graph/               # schema.sql, db, codegraph, query, graph_cmd, scanners/*
│   └── agent/               # convention, context_gen, installer, agent_cmd
├── templates/agent/         # Antigravity plugin + Claude/Cursor/Gemini/Codex templates
└── tests/                   # Isolated automated Bash test suite
```

## Verification & Testing
Run syntax validation and all isolated functional tests (never touches your real `HOME` or `~/.mars`):
```bash
bash tests/run_all.sh
```

## License
This project is licensed under the MIT License. See [`LICENSE`](LICENSE) for details.
