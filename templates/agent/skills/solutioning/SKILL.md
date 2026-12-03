---
name: solutioning
description: >-
  Run an interactive microservices solutioning session (/grill-me interview +
  structured 8-section Solutioning Document) inside a MARS-registered workspace.
  Auto-explores MARS Graph, conventions, and codebase first, interviews the user
  one question at a time with recommended answers, and generates a design-only
  solutioning document saved to <Project Root>/.mars/solutioning/.
---

# MARS Microservices Solutioning (`/solutioning`)

Combine a thorough, codebase-aware `/grill-me` interview with an automated, consistent 8-section **Solutioning Document** tailored for MARS-managed microservices.

## Strict Rules
- **MARS-Only Scope**: This skill ONLY runs inside a repository registered in MARS. Never call `mars_*` tools or query any MARS project when outside a MARS-registered workspace.
- **Design-Only (No Code Edits)**: During `/solutioning`, you MUST NOT modify any source code, configs, or files inside any microservice repository. Only write the solutioning document to `<Project Root>/.mars/solutioning/<YYYY-MM-DD>-<slug>.md` (and an Antigravity Artifact when running in Antigravity).
- **Language Matching**: Match the language of the user's prompt (e.g., Indonesian or English) for both the interview and the generated document.
- **Zero Redundant Questions**: Never ask the user something you can already verify from `[MARS_CONTEXT]`, the MARS Cross-Service Graph, the project's convention folder, or the codebase.

---

## Phase 0: Verify Active MARS Context (Hard Gate)

1. Check if `[MARS_CONTEXT]` is already present in your session context.
2. If not present, run `mars agent context` (fallback: `__MARS_BIN__ agent context`).
3. If the current workspace is **not** registered in MARS (command exits non-zero):
   - **STOP immediately.** Do not proceed with `/solutioning` and do not query other MARS projects.
   - Inform the user that `/solutioning` requires a MARS-registered microservices workspace, and suggest running `mars init` at their microservices root first.
4. Record from the context:
   - `Project` name
   - `Project Root` (`<Project Root>` — parent folder containing all sibling service repos)
   - `Active Service Repo` (if inside a specific service) and `Sibling Repos`
   - `Convention Folder` path (if configured)

---

## Phase 1: Silent Discovery (Explore Before Grilling)

Before asking the user your first question, silently gather factual context so your interview is sharp and grounded:

1. **Cross-Service Impact & Dependencies**:
   - Start from `[MARS_CONTEXT]` (1-hop upstream callers and downstream dependencies of the active service are already injected — zero tool calls needed).
   - If the user's request mentions another sibling service (e.g., fetching from `user-service`) or requires deeper hops / keyword search across repos, call the `mars_mars` MCP tools (`mars_graph_deps`, `mars_graph_impact`, `mars_graph_query`; CLI fallback: `mars graph deps <svc>`, `mars graph impact <svc> --depth 3`, `mars graph query <keyword>`).
   - Do **not** grep across sibling repositories unless the user explicitly asks to inspect sibling source code.
2. **Project Conventions**:
   - If a convention folder exists, read only the relevant entrypoint/rules/skills for the active service's language and architectural domain (API standards, error envelopes, messaging conventions, DB guidelines). Skip unrelated stacks or archive folders.
3. **Intra-Service Codebase (MCP-First Hybrid)**:
   - Check `Intra-Service CodeGraph` in `[MARS_CONTEXT]` (or `.codegraph/` in the active repo).
   - **If CodeGraph is indexed**: you **MUST** call `codegraph_explore` (MCP server `codegraph`) **FIRST** with 1 focused query covering the relevant feature/flow symbols (e.g., schedulers, services, entities, controllers) to retrieve exact source code and call paths in one shot — **before** running `find`/`grep` or reading multiple source files.
   - Afterward, use `read_file` / targeted `grep` **only** for non-code files CodeGraph does not index (e.g., Flyway `.sql` migrations, `application.yml`, OpenAPI specs) or specific gaps not returned by `codegraph_explore`.
   - **If CodeGraph is not indexed**: use targeted `grep` + `read_file` in the active repo only.

---

## Phase 2: Iterative Interview (`/grill-me` Style)

Walk down each unresolved branch of the design tree until you and the user reach a shared understanding across all 8 sections of the solutioning document:

1. **One Question Per Turn**:
   - Ask **exactly one focused question at a time** — do not batch multiple questions.
   - In Antigravity, use the `ask_question` tool with 2–4 concrete options, putting your recommended option first prefixed with `(Recommended)`.
   - In CLI agents without `ask_question` (Claude Code / Gemini CLI), present one clear question with numbered options and mark your recommendation with `(Recommended)`.
   - Ground every recommendation in what you found during Phase 1 (existing conventions, MARS Graph neighbors, current codebase patterns).
2. **Design Tree Coverage** (skip any branch already answered by the prompt, codebase, or conventions):
   - **Problem & Scope**: Core business/technical problem, goals vs. non-goals, affected users/services.
   - **Cross-Service Architecture**: Which sibling services change, communication pattern (sync HTTP/gRPC vs. async event/queue), ownership boundaries, failure handling & idempotency.
   - **Data & Contracts**: Database schema/index changes, API/gRPC/event payload contracts, backward compatibility.
   - **Implementation & Migration**: Phased rollout order across services, feature flags, data backfill, rollback strategy.
   - **Success Criteria & Risks**: Measurable SLOs/metrics, blast radius mitigation, security/performance trade-offs.
3. **Early Exit Support**:
   - If the user says `"cukup"`, `"lanjut"`, `"generate"`, or similar at any point, stop interviewing immediately, clearly note any remaining assumptions you are making, and proceed to Phase 3.

---

## Phase 3: Generate & Save the Solutioning Document

1. Read the full 8-section blueprint in [references/template.md](./references/template.md).
2. Draft the complete Solutioning Document following these rules:
   - **All 8 top-level sections MUST be present** in exact order:
     1. Metadata Header
     2. Executive Summary
     3. Problem Statement
     4. Solution Architecture (Architecture Diagram, Database Schema, API/gRPC/Event Contracts, Data Flow)
     5. Implementation Phases
     6. Migration Strategy
     7. Success Criteria
     8. Risk Assessment
   - If a sub-section does not apply (e.g., no database changes or no data migration needed), keep its heading and write `N/A — <concise reason>` so the structure remains 100% consistent.
   - Include Mermaid diagrams (`flowchart LR`/`TD` for cross-service architecture reflecting MARS Graph neighbors, and `sequenceDiagram` for data flow). Quote labels containing parentheses or brackets to avoid Mermaid syntax errors.
   - Reflect discovered MARS project conventions (e.g., API envelopes, error codes, branch strategy) accurately.
3. **Save Centrally Without Polluting Service Repos**:
   - Compute filename: `<YYYY-MM-DD>-<kebab-case-slug>.md` (using today's local date and a concise topic slug).
   - Target path: `<Project Root>/.mars/solutioning/<YYYY-MM-DD>-<slug>.md` (create `<Project Root>/.mars/solutioning/` if it does not exist).
   - Do **not** write into any individual microservice git repository unless the user explicitly asks you to copy/move it there.
4. **Antigravity Artifact Presentation**:
   - When running in Antigravity, also write the same document as a user-facing Artifact (`<Artifact Directory>/solutioning_<slug>.md` with `UserFacing: true` and `RequestFeedback: true`) so the user can review and comment inline.

---

## Phase 4: Design-Only Handoff

After saving the document:
- Do **not** re-dump the entire document in chat if it was already presented as an Artifact; instead, provide:
  1. Clickable link to the saved file at `<Project Root>/.mars/solutioning/<YYYY-MM-DD>-<slug>.md` (and Artifact link if in Antigravity).
  2. A concise 3–5 bullet highlight of key architectural decisions, impacted MARS services, and any documented assumptions.
  3. Ask the user to review and approve (or request revisions) before any implementation work begins.
- **Never** start editing repository code until the user explicitly approves and instructs you to implement.
