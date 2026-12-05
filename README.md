# MARS – Microservices Automated Repo Sync (v2.0)

MARS is a lightweight, **Pure Bash modular** CLI for teams managing multi-repo microservices. Beyond batch Git sync and inventory navigation, MARS v2.0 adds configurable `main`/`master` branch detection, a **fully local 2-layer Cross-Service Knowledge Graph** (`codegraph` + SQLite), and **multi-agent integration** with automatic convention-folder discovery (e.g., `apollo-convention`).

## Features
- **Modular Pure Bash Architecture**: Clean modules under `lib/core/`, `lib/commands/`, `lib/graph/`, `lib/agent/`, `locales/`, and `templates/agent/` (Bash 3.2+ compatible for macOS, Linux, Git Bash/WSL).
- **100% Backward Compatible CLI**: Keeps all v1.0.0 flags (`init`, `-i`, `-l`, `-o`, `-d`, `-a`, `-s`, `-lang`, `-h`) alongside modern subcommands (`config`, `graph`, `agent`, `list`, `sync`, `switch`, `open`, `delete`, `inventory`).
- **Smart Config & Branch Engine**:
  - Migrates legacy `~/.mars_config` automatically to `~/.mars/config.json` (backing up `~/.mars_config.bak`).
  - Auto-detects each repository's default branch (`origin/HEAD` → `main` → `master` → current branch) during `mars init`.
  - Switch between `auto` (per-repo detected branch), fixed project-wide `main`/`master` (`mars config branch master`), or per-repo overrides (`mars config repo-branch <repo> <branch>`).
- **Fully Local 2-Layer Knowledge Graph**:
  - **Layer 1 (Intra-Service)**: Orchestrates local `codegraph` CLI per repo (`.codegraph/`), gracefully degrading if `codegraph` is absent.
  - **Layer 2 (Cross-Service)**: Local SQLite database (`~/.mars/graphs/<project>.db`) with pluggable polyglot code-level scanners (**zero infra files required**): HTTP/REST routes & calls, gRPC/Protobuf, Event/Topic pub-sub, Shared Packages/SDKs, plus persistent manual/agent overrides (`~/.mars/graphs/<project>.overrides.json`).
  - Transitive blast-radius analysis (`mars graph impact`), dependency inspection (`mars graph deps`), search (`mars graph query`), and `mermaid` / `json` / `dot` export.
- **Multi-Agent Integration & Convention Auto-Discovery**:
  - Auto-detects project convention folders (e.g., `apollo-convention`) containing `AGENTS.md`, `GEMINI.md`, `CLAUDE.md`, `rules/*.md`, `skills/*/SKILL.md`, `.agents/`, or markdown docs.
  - Installs globally (`mars agent install`) into **Antigravity** (Native Global Plugin with `SessionStart` auto-injection hook, rule, and skill), **Claude Code**, **Cursor**, **Gemini CLI**, and **Codex CLI** — without polluting any service repository's Git tree.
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
MARS auto-detects every Git repo, each repo's default branch (`main`/`master`), and any convention folder (e.g., `apollo-convention`). Non-interactive flags are also supported:
```bash
mars init -y --name apollo --branch auto --convention apollo-convention
```

### 2. Configure Branch Strategy & Sync
```bash
mars config show                     # View project config & effective branches
mars config branch master            # Pull/switch ALL repos using 'master'
mars config branch main              # Pull/switch ALL repos using 'main'
mars config branch auto              # Use each repo's own auto-detected branch
mars config repo-branch pay-svc dev  # Override a single repo's branch

mars -l                              # Git status + resolved sync branch per repo
mars -a                              # Fetch & pull all repos using resolved branches
mars sync -r payment-service         # Sync a single repo
mars -s -b develop                   # Switch all repos to 'develop'
```

### 3. Build & Query Local Cross-Service Knowledge Graph
```bash
mars graph init                      # Index CodeGraph per service + cross-service SQLite DB
mars graph init --no-codegraph       # Cross-service SQLite DB only
mars graph sync                      # Refresh indexes
mars graph status                    # Show service/endpoint/edge stats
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
mars agent install --antigravity     # Install Native Antigravity Plugin (~/.gemini/config/plugins/mars/)
mars agent install --all             # Install into all 5 supported agents
mars agent status                    # Check installation status
mars agent context                   # Preview context injected for current directory
mars agent setup-github-mcp          # Merge GitHub MCP into ~/.gemini/config/mcp_config.json (chmod 600)
mars agent uninstall --all           # Cleanly uninstall (preserves your existing rules)
```
When an agent opens **any** service repository inside a MARS-registered project root, Antigravity's `SessionStart` hook (and the global rules for Claude/Cursor/Gemini/Codex) automatically detects the MARS project, surfaces all rules/skills/docs from your convention folder (e.g., `apollo-convention`), and supplies the active service's cross-service graph context.

#### Built-in `/solutioning`, `/make-cards` & `/review` Skills
`mars agent install` also installs `/solutioning`, `/make-cards`, and `/review` into **Antigravity**, **Claude Code**, and **Gemini CLI**:
- **`/solutioning`**: Inside any MARS-registered workspace, automatically explores `[MARS_CONTEXT]`, cross-service dependencies/blast radius (`mars graph`), project conventions, and the active codebase, runs an interactive one-question-at-a-time `/grill-me` interview, and generates a standardized 8-section **Solutioning Document** (*Metadata Header, Executive Summary, Problem Statement, Solution Architecture, Implementation Phases, Migration Strategy, Success Criteria, Risk Assessment*) saved centrally at `<Project Root>/.mars/solutioning/<YYYY-MM-DD>-<slug>.md` (plus an Antigravity Artifact).
- **`/make-cards`**: Breaks down a Solutioning Document into Jira cards (*User Story Title, 10–20 word Description, technical Definition of Done, non-technical Acceptance Criteria, and Story Point 1/2/3/5*). Requires an existing solutioning artifact in chat, a combined `/solutioning /make-cards` invocation, or an attached solutioning document file (strictly rejected otherwise).
- **`/review`**: Reviews a Pull Request (`#num`, `<service>#<num>`, GitHub PR URL) or local branch/working-tree diff (`mars review --local`) for any service registered in the active MARS project against project conventions, MARS Cross-Service Knowledge Graph blast radius, and code quality/security. Read-only by default, with opt-in atomic inline PR review posting via GitHub MCP or `mars review post` (never auto-approves or auto-merges).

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
