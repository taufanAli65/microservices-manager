# MARS Microservices Agent Rule

**Strict Project Scope**: MARS tools (`mars_*` MCP tools and `mars` CLI) are ONLY for repositories belonging to the active MARS project (verified by `[MARS_CONTEXT]` at `SessionStart` or `mars agent detect` in the current workspace). If the current workspace is NOT registered in MARS, do **NOT** call `mars_*` tools or query any other MARS project.

When working in a directory managed by MARS (automatically injected at session start or verified via `mars agent detect`):
1. **Fast-Path for Read-Only Questions**: For read-only questions (e.g., "who calls this?", "how does X work?"), answer directly from `[MARS_CONTEXT]` or 1–2 targeted lookups. Do **not** read convention files unless designing, reviewing, or editing code.
2. **Follow Project Conventions When Designing/Editing**: Before writing or modifying code, read only the relevant instruction/skill files in the active project's configured convention folder (skip unrelated language/archive docs).
3. **Use `[MARS_CONTEXT]` & `mars_mars` MCP Tools First (Avoid Cross-Repo `grep`/`rg`)**: Compact high-confidence 1-hop upstream callers and downstream dependencies for the active service are already injected in `[MARS_CONTEXT]` at `SessionStart` (zero tool calls needed). Call `mars_graph_deps` / `mars_graph_impact` / `mars_graph_query` (MCP server `mars_mars`) when deeper hops, sibling service inspection, or cross-service keyword search are needed — pass optional `filter`, `service`, or `type` parameters to narrow results to the relevant endpoint, topic, or protocol, and do **not** run `grep`/`rg` across sibling repositories unless explicitly asked to inspect sibling source code.
4. **MCP-First Hybrid CodeGraph Usage**: Check `Intra-Service CodeGraph` in `[MARS_CONTEXT]` (or `.codegraph/` in the active repo):
   - **Multi-class / flow / feature exploration** (e.g., tracing call chains, understanding a feature, `/solutioning`): if CodeGraph is indexed, **MUST call `codegraph_explore` (MCP server `codegraph`) FIRST** (1 focused query) before running `find`/`grep` or reading multiple source files.
   - **Single-file / non-code lookups** (a known file, SQL migration, YAML/config, or single string/annotation): go directly to `grep` + `read_file`.
5. **Record Newly Discovered Links**: If you uncover an undocumented runtime dependency between services, persist it with `mars_graph_link` (or `mars graph link <src> <dst> -t <type> -d "<detail>"`).
6. **Respect Configured Branches**: Never assume `main` is the default branch; check `mars config show` or use `mars -l` / `mars -a`.
