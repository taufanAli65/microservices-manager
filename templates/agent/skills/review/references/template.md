# MARS PR Review Report Blueprint

Use this exact structure when generating a review report via `/review`. Match headings and prose to the user's language (Indonesian or English) while keeping every section present and concise.

```markdown
# PR Review: <service-name> — <PR #num & Title or Branch Name>

## 1. Review Metadata

| Field | Value |
| :--- | :--- |
| **MARS Project** | `<project-name>` |
| **Service** | `<service-name>` (`<language>`) |
| **Target** | PR `#<num>` (<PR URL>) or Local Branch `<head> -> <base>` |
| **Source** | `GitHub MCP` / `gh CLI` / `git diff` |
| **Conventions Checked** | `<list of convention files actually read, or None configured>` |
| **Solutioning Ref** | `<path to .mars/solutioning/...md or N/A>` |
| **Date** | `<YYYY-MM-DD>` |
| **Verdict** | `APPROVE` / `COMMENT` / `REQUEST CHANGES` |

---

## 2. Executive Summary

- **Overall Assessment**: 2–3 sentence summary of what the PR changes and its readiness.
- **Finding Counts**: `Blocker: <N>` | `Warning: <N>` | `Nit: <N>`

---

## 3. Findings

*(If a severity group has no findings, write `None`.)*

### Blockers
- **[B1] `<path/to/file>:<line>`** — *(Pillar: Convention / Cross-Service / Correctness / Security)*
  - **Rule / Reference**: `<convention file or impacted service>`
  - **Issue**: Concise explanation of the problem and concrete risk.
  - **Suggested Fix**: Specific actionable fix or code snippet.

### Warnings
- **[W1] `<path/to/file>:<line>`** — *(Pillar: ...)*
  - **Rule / Reference**: `<...>`
  - **Issue**: ...
  - **Suggested Fix**: ...

### Nits
- **[N1] `<path/to/file>:<line>`** — Brief optional improvement.

---

## 4. Convention Compliance Matrix

| Convention File / Rule | Status | Notes |
| :--- | :--- | :--- |
| `<e.g. apollo-convention/AGENTS.md>` | Pass / Fail / N/A | `<concise evidence>` |

---

## 5. Cross-Service Impact (MARS Knowledge Graph)

| Changed Contract | Relation Type | Impacted Sibling Service(s) | Compatibility Risk |
| :--- | :--- | :--- | :--- |
| `<e.g. POST /api/v1/payments/charge>` | `http_call` | `api-gateway` | Compatible / Breaking — `<note>` |

*(If no external routes, RPCs, event topics, or shared packages were modified, write: `No cross-service contracts modified in this diff.`)*

---

## 6. Verification Checklist

- [ ] Changed logic covered by unit/integration tests
- [ ] All convention blockers resolved
- [ ] Backward compatibility confirmed for impacted sibling services
```

---

## GitHub PR Comment Template (Opt-In Post)

When the user approves posting to GitHub, use a **structured summary** for the review `body` (no filler praise, no tool watermark) paired with **natural, human-style inline comments** on the diff lines.

### Review Summary (`body`) — Structured Template
Keep the summary concise and straight to the point (no filler praise like "Nice work" / "Great job", no watermark):

```markdown
## PR Review Summary

| Field | Value |
| :--- | :--- |
| **Verdict** | `APPROVE` / `COMMENT` / `REQUEST CHANGES` |
| **Findings** | `Blocker: <N>` · `Warning: <N>` · `Nit: <N>` |
| **Conventions Checked** | `<comma-separated convention files, or None>` |
| **Cross-Service Impact** | `<impacted sibling services & risk, or No cross-service contracts modified>` |

### Summary
<1–2 concise sentences directly stating what needs to be addressed before merge (or confirming readiness).>
```

*(If posting a summary-only comment without inline comments, also include concise bulleted lists under `### Blockers`, `### Warnings`, and `### Nits`.)*

---

## Inline Code Comment Template (Line-by-Line PR Review)

Write each inline comment in **1–3 natural sentences**, just like a teammate leaving a review comment on GitHub:
- State the concrete issue/risk directly and suggest how to fix it (mentioning the relevant convention naturally only when helpful, e.g. *"sesuai konvensi kita di `docs/CONVENTIONS.md`..."*).
- Only use a lowercase `nit:` prefix for optional minor polish.
- Never use `**[Blocker]**`, `- **Rule / Impact:**`, `- **Issue:**`, `- **Suggested Fix:**`, or any tool watermark.
- Include a GitHub ```` ```suggestion ```` block when the fix is a clean drop-in line replacement.

**Examples**:
```markdown
Di sini `svc` sama `k` belum di-escape sebelum masuk ke literal SQL `'...'`. Kalau nama repo/folder ada tanda petik tunggal, query-nya bakal pecah — mending pakai helper `esc()` yang sama kayak di `packages.sh`.
```

````markdown
`graph_db_path "AP"` manggil `slugify`, jadi file yang kebentuk itu `ap.db` (lowercase). Di macOS kebetulan lolos karena case-insensitive, tapi di Linux bakal fail.

```suggestion
DB="$MARS_HOME/graphs/ap.db"
```
````

```markdown
nit: di atasnya udah ada `_any_path_exists`, bisa dipakai di sini juga biar gak perlu spawn `ls`.
```

### `mars review post` Payload Schema

```json
{
  "event": "COMMENT",
  "body": "## PR Review Summary\n...",
  "comments": [
    {
      "path": "path/to/file.ext",
      "line": 42,
      "side": "RIGHT",
      "body": "Di sini `svc` belum di-escape sebelum masuk ke SQL..."
    }
  ]
}
```
*(Any comment whose `(path, line)` falls outside the PR diff hunks is automatically moved into `body` under `Additional Notes (Lines Outside Diff)` by `mars review post`, preventing GitHub API `422` errors. Allowed `event` values: `COMMENT` or `REQUEST_CHANGES`; `APPROVE` is always rejected.)*
