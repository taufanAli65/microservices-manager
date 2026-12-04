---
name: review
description: >-
  Review a Pull Request or local branch diff for any microservice registered in
  the active MARS project against the project's convention folder, MARS
  Cross-Service Knowledge Graph (breaking-change blast radius), and code
  quality/security standards. Hybrid PR fetch (GitHub MCP -> mars review / gh
  CLI -> local git diff), read-only by default with opt-in GitHub PR posting.
---

# MARS Convention-Aware PR Review (`/review`)

Perform a structured, high-signal Pull Request review tailored to a **MARS-managed microservices workspace**: verifying project convention compliance, cross-service contract safety via MARS Knowledge Graph, and engineering quality/security.

## Strict Rules
- **MARS-Only Scope (Hard Gate)**: `/review` MUST ONLY review repositories registered in the active MARS project. Reject any PR URL or service name that does not belong to the active MARS project.
- **Read-Only by Default**: NEVER modify repository source code during `/review`, and NEVER post comments or reviews to GitHub unless the user explicitly approves after reading the generated report.
- **Never Auto-Approve or Auto-Merge**: Even when the user asks to post the review to GitHub, NEVER auto-approve or auto-merge a PR without explicit instruction, and never execute `gh pr merge`.
- **Language Matching**: Match the language of the user's request (e.g., Indonesian or English) for the review report and discussion.
- **Evidence-Grounded Findings**: Every finding MUST cite an exact `file:line` (from the diff or surrounding code) and, for convention violations, cite the specific convention file/rule violated. Do not fabricate issues or nitpick formatting not backed by conventions.

---

## Phase 0: Verify Active MARS Context & Resolve Target Service (Hard Gate)

1. Check if `[MARS_CONTEXT]` is already present in your session context; otherwise run:
   - `mars agent context --format json` (fallback: `__MARS_BIN__ agent context --format json`).
2. If the current workspace is **not** registered in MARS (non-zero exit):
   - **STOP immediately.** Inform the user that `/review` only runs inside a MARS-registered workspace and suggest running `mars init` at their microservices root.
3. Resolve the target service and PR reference from the user's prompt:
   - `/review` → active service repo, current branch PR (or local diff against configured target branch).
   - `/review 123` or `/review #123` → PR `#123` on the active service repo.
   - `/review <service> #123` or `/review <service>#123` → PR `#123` on sibling `<service>` (MUST be in `Sibling Repos`).
   - `/review https://github.com/<owner>/<repo>/pull/<num>` → map `<owner>/<repo>` to a registered service in `Sibling Repos` (via `mars review` or matching `git remote get-url origin`).
   - If the resolved service is **not** registered in the active MARS project, **STOP** and report that the repository is outside the active MARS project.

---

## Phase 1: Hybrid PR & Diff Retrieval

Fetch PR metadata, changed files, and unified diff using the first available channel:

1. **Channel 1 — GitHub MCP (Preferred when connected)**:
   - If GitHub MCP tools are available in this session and a GitHub PR number/URL is known (or discoverable for the active branch), fetch PR metadata, changed files, and patch/diff via GitHub MCP (avoids terminal sandbox network blocks).
2. **Channel 2 — MARS CLI Helper (`mars review`, uses `gh` CLI → local `git diff` fallback)**:
   - Run `mars review <target> --format json` (fallback: `__MARS_BIN__ review <target> --format json`).
   - `mars review` automatically validates MARS project membership, strips noisy lockfile/minified diffs, uses `gh pr view`/`gh pr diff` when authenticated, and falls back to `git diff <resolved_target_branch>...HEAD` (or working tree diff) for local branches.
   - If `mars review` reports an authentication/network block in sandbox when fetching a remote PR and GitHub MCP is not connected, inform the user they can configure GitHub MCP via `mars agent setup-github-mcp` or authenticate `gh auth login`.
3. **Empty Diff Check**:
   - If no changed files or diff lines are found, report that clearly and stop.

---

## Phase 2: Load Relevant Conventions, Cross-Service Graph & Context

1. **Stack-Matched Project Conventions**:
   - Run `mars agent context --dir "<Project Root>/<target_service>" --format json` (or reuse `[MARS_CONTEXT]` if reviewing the active service) to get the exact `convention` asset list already filtered for `<target_service>`'s language.
   - Read only the relevant convention entrypoints (`AGENTS.md`), rules, skills, and docs that apply to the changed files (e.g., API/error envelope rules for controller changes, DB/migration rules for `.sql`/entity changes, messaging rules for producer/consumer changes).
2. **Cross-Service Impact & Contract Check (MARS Knowledge Graph)**:
   - Inspect the diff for changes to externally visible contracts:
     - HTTP routes, request/response DTOs, status codes, headers
     - `.proto` gRPC service/RPC definitions or message fields
     - Event/queue topic names or payload schemas
     - Exported internal SDK/package APIs
   - Whenever any contract or external integration is touched, call `mars_graph_deps` and `mars_graph_impact` (MCP server `mars_mars`, CLI fallback: `mars graph deps <svc> --filter <kw>` / `mars graph impact <svc> --filter <kw>`) using specific `filter` / `type` arguments matching the changed endpoint, topic, or RPC — never dump unfiltered unrelated domains.
3. **Intra-Service Context & Solutioning Alignment**:
   - If the diff alone lacks surrounding context (e.g., callers, entity definitions, transactions), inspect only the relevant files in `<Project Root>/<target_service>` (using `codegraph_explore` first if `.codegraph/` is indexed, otherwise targeted `read_file`).
   - Check `<Project Root>/.mars/solutioning/` for a recent solutioning document matching the PR topic/service (or any doc referenced by the user) to verify implementation alignment.

---

## Phase 3: 3-Pillar MARS-Aware Analysis

Evaluate every changed file across three structured pillars and classify each concrete issue by severity:
- **`Blocker`**: Convention violation with high operational/contract risk, breaking cross-service contract change without backward compatibility, security vulnerability, data corruption/race condition, or broken logic.
- **`Warning`**: Non-critical convention deviation, missing error handling/idempotency edge case, missing unit/contract tests for new logic, or performance concern.
- **`Nit`**: Minor readability, naming, or maintainability improvement (keep brief and optional).

### Pillar 1 — MARS Convention Compliance
- Check adherence to the project's discovered convention files (`AGENTS.md`, `rules/`, `skills/`, `docs/`): naming, layering, API/error envelope, idempotency keys, logging, migration conventions, and language-specific rules.

### Pillar 2 — Cross-Service Impact & Contract Safety
- Verify whether changed HTTP routes, gRPC RPCs, event payloads, or shared packages remain backward-compatible for impacted sibling services identified by `mars_graph_impact` / `mars_graph_deps`.
- Flag undocumented new cross-service dependencies (and note that they can be recorded with `mars_graph_link`).

### Pillar 3 — Correctness, Security, Tests & Solutioning Alignment
- Check business logic correctness, null/error handling, concurrency/idempotency, input validation & injection risks, secret leakage, and test coverage for new/changed behavior.
- If a matching `.mars/solutioning/` document exists, call out any intentional or accidental deviations from the agreed design.

---

## Phase 4: Save Report & Opt-In GitHub Posting

1. Read [references/template.md](./references/template.md) and render the complete structured Review Report.
2. Determine the **Verdict**:
   - `REQUEST CHANGES`: 1 or more `Blocker` findings.
   - `COMMENT`: 0 `Blocker` findings, with `Warning` / `Nit` suggestions.
   - `APPROVE` *(recommendation only — never auto-submitted)*: 0 `Blocker` and 0 significant `Warning` findings.
3. **Save Centrally Without Polluting Service Repos**:
   - Filename: `<YYYY-MM-DD>-<target_service>-pr-<pr_number_or_local>.md`
   - Target path: `<Project Root>/.mars/reviews/<filename>` (create `<Project Root>/.mars/reviews/` if missing).
   - Never write review files inside individual service git repositories.
4. **Antigravity Artifact Presentation**:
   - When running in Antigravity, also write the report as a user-facing Artifact (`<Artifact Directory>/review_<target_service>_<pr_number_or_local>.md` with `UserFacing: true`).
   - If the reviewed target is a **GitHub PR**, set **`RequestFeedback: true`** so Antigravity displays a **Proceed** button — clicking **Proceed** confirms posting the review (structured summary + human-style inline comments) to GitHub PR (and the user can comment on the Artifact first to tweak/drop findings before posting). For local-only branch diffs with no GitHub PR, set `RequestFeedback: false`.
5. **Concise Handoff & Opt-In GitHub Action**:
   - Provide a clickable link to the saved report (and Artifact), the **Verdict**, finding counts (`Blocker` / `Warning` / `Nit`), and top 2–3 highlights.
   - If the reviewed target is a GitHub PR, ask the user if they want you to **post the review to GitHub** (either as **inline line-by-line review comments + summary** on the diff lines, or as a summary-only comment). **Wait for explicit user confirmation before posting anything to GitHub.**
   - Once the user explicitly confirms, format the review `body` using the structured **GitHub PR Comment Template** (concise, straight to the point, no filler praise, no watermark) and write every inline line comment in a **natural, human teammate tone** following the **Inline Code Comment Template** in [references/template.md](./references/template.md) (no `**[Blocker]**` badges or rigid `Rule/Issue/Suggested Fix` labels, no watermark):
     - **Via GitHub MCP**: submit a single review (`event: "COMMENT"`, or `"REQUEST_CHANGES"` only if requested; never `"APPROVE"`) attaching inline comments (`path`, `line`, `side: "RIGHT"`) for findings within diff hunks and summary `body`.
     - **Via MARS CLI helper (`mars review post`)**: write the JSON payload `{event, body, comments}` to a scratch file and run `mars review post <target> --payload <file.json>` (fallback: `__MARS_BIN__ review post <target> --payload <file.json>`), which automatically validates every inline `(path, line)` against diff hunks, moves out-of-diff notes into `body`, and blocks `APPROVE`.
