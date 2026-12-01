# MARS Microservices Agent Rule

**Strict Project Scope**: MARS tools (`mars_*` MCP tools and `mars` CLI) are ONLY for repositories belonging to the active MARS project (verified by `[MARS_CONTEXT]` at `SessionStart` or `mars agent detect` in the current workspace). If the current workspace is NOT registered in MARS, do **NOT** call `mars_*` tools or query any other MARS project.

When working in a directory managed by MARS (automatically injected at session start or verified via `mars agent detect`):
1. **Follow Project Conventions First**: Read and follow all rules, `AGENTS.md`/`GEMINI.md`/`CLAUDE.md`, and relevant skills located in the active project's configured convention folder (e.g., `apollo-convention`) before designing or editing code.
2. **Use `[MARS_CONTEXT]` & `mars_*` MCP Tools First (Avoid Cross-Repo `grep`/`rg`)**: Complete grouped upstream callers and downstream dependencies for the active service are already injected in `[MARS_CONTEXT]` at `SessionStart`. Answer cross-service caller/dependency questions directly from `[MARS_CONTEXT]`, or call the `mars_graph_deps` / `mars_graph_impact` / `mars_graph_query` MCP tools when deeper analysis is needed — do **not** run `grep`/`rg` across sibling repositories unless the user explicitly asks to inspect sibling source code.
3. **Use CodeGraph + MARS Together**: Use `codegraph` for intra-service symbol/call analysis and `mars` MCP tools (`mars_graph_*`) for cross-service relationships.
4. **Record Newly Discovered Links**: If you uncover an undocumented runtime dependency between services, persist it with the `mars_graph_link` MCP tool (or `mars graph link <src> <dst> -t <type> -d "<detail>"`).
5. **Respect Configured Branches**: Never assume `main` is the default branch; check `mars config show` or use `mars -l` / `mars -a`.
