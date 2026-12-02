# MARS Microservices Agent Rule

**Strict Project Scope**: MARS tools (`mars_*` MCP tools and `mars` CLI) are ONLY for repositories belonging to the active MARS project (verified by `[MARS_CONTEXT]` at `SessionStart` or `mars agent detect` in the current workspace). If the current workspace is NOT registered in MARS, do **NOT** call `mars_*` tools or query any other MARS project.

When working in a directory managed by MARS (automatically injected at session start or verified via `mars agent detect`):
1. **Fast-Path for Read-Only Questions**: For read-only questions (e.g., "who calls this?", "how does X work?"), answer directly from `[MARS_CONTEXT]` or 1–2 targeted lookups. Do **not** read convention files unless designing, reviewing, or editing code.
2. **Follow Project Conventions When Designing/Editing**: Before writing or modifying code, read only the relevant instruction/skill files in the active project's configured convention folder (skip unrelated language/archive docs).
3. **Use `[MARS_CONTEXT]` & `mars_*` MCP Tools First (Avoid Cross-Repo `grep`/`rg`)**: Complete grouped upstream callers and downstream dependencies for the active service are already injected in `[MARS_CONTEXT]` at `SessionStart`. Answer cross-service caller/dependency questions directly from `[MARS_CONTEXT]`, or call `mars_graph_deps` / `mars_graph_impact` / `mars_graph_query` only when deeper hops or keyword search are needed — do **not** run `grep`/`rg` across sibling repositories unless explicitly asked to inspect sibling source code.
4. **Targeted CodeGraph Usage**: Limit `codegraph_explore` to **1 focused query** when multi-hop call paths or dynamic dispatch are needed. For simple route, annotation, or string lookups within the active repo, prefer a single `grep` + `read_file`.
5. **Record Newly Discovered Links**: If you uncover an undocumented runtime dependency between services, persist it with `mars_graph_link` (or `mars graph link <src> <dst> -t <type> -d "<detail>"`).
6. **Respect Configured Branches**: Never assume `main` is the default branch; check `mars config show` or use `mars -l` / `mars -a`.
