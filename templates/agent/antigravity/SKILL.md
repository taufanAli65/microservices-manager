---
name: mars
description: >-
  Manage MARS-registered microservices workspaces, discover project convention
  folders (such as apollo-convention), query local cross-service knowledge
  graphs, analyze blast radius across repos, and run multi-repo git sync/branch
  operations. Use when working inside any repository registered in MARS.
---

# MARS Microservices Workflow

> **Speed Tip**: For read-only questions, answer directly from `[MARS_CONTEXT]` (already injected at `SessionStart`) or call `mars_graph_deps`/`mars_graph_impact` once — skip reading convention files unless designing or editing code, and limit `codegraph_explore` to at most 1 focused query.

## 1. Load Project & Convention Context
Run `mars agent context` to inspect:
- Active MARS project root, sibling repositories, and default branch strategy
- Convention folder path and all discovered rules, skills (`SKILL.md`), and markdown standards
- Immediate upstream callers and downstream dependencies for the current service

Read the convention folder's entrypoint (`AGENTS.md`/`GEMINI.md`/`README.md`) and any skill relevant to the current task before writing code.

## 2. Cross-Service Knowledge Graph
- Initialize / refresh local graph: `mars graph init` or `mars graph sync`
- Inspect direct dependencies: `mars graph deps <service>`
- Trace transitive blast radius: `mars graph impact <service> --depth 3`
- Search endpoints/topics/RPCs across all repos: `mars graph query <keyword>`
- Combine intra-service + cross-service exploration: `mars graph explore <query>`
- Record a newly discovered cross-service link: `mars graph link <src> <dst> -t <http_call|grpc_call|event_flow|package_dep|manual> -d "<detail>"`
- Export architecture diagram: `mars graph export --format mermaid`

## 3. Multi-Repo Git & Branch Operations
- Check all repo statuses: `mars -l`
- Sync repos using configured `auto`/`main`/`master` branch rules: `mars -a` (or `mars sync -r <repo>`)
- Configure default branch policy: `mars config branch <auto|main|master>`
- Configure convention folder: `mars config convention <folder>`
