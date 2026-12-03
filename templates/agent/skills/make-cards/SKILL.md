---
name: make-cards
description: >-
  Break down a Solutioning Document into structured Jira cards (User Story Title,
  10-20 word Description, technical Definition of Done, non-technical Acceptance
  Criteria, and Story Point 1/2/3/5). ONLY runs when a solutioning artifact exists
  in the current chat, when invoked alongside /solutioning, or when the user
  attaches/provides a solutioning document file.
---

# MARS Solutioning to Jira Cards (`/make-cards`)

Convert an existing **Solutioning Document** into actionable, properly-sized Jira cards ready for sprint planning.

## Strict Rules
- **Hard Prerequisite Gate**: `/make-cards` MUST ONLY run when a valid Solutioning Document input is present (see Phase 0). If not satisfied, **reject immediately** — never fabricate cards from a vague prompt alone.
- **Design/Planning Only (No Code Edits)**: Never modify source code or files inside any microservice repository.
- **Language Matching**: Match the language of the user's conversation (e.g., Indonesian or English) for all card fields (`Title`, `Description`, `Definition of Done`, `Acceptance Criteria`).
- **Story Point Discipline**: Every card MUST use only `1`, `2`, `3`, or `5`. If a scope is larger than `5` points, split it into multiple smaller, independently deliverable cards.

---

## Phase 0: Verify Input Prerequisite (Hard Gate)

Check whether **at least one** of these three valid sources is present:
1. **Solutioning Artifact in Chat**: A Solutioning Document Artifact was already generated in this conversation.
2. **Combined `/solutioning` + `/make-cards` Invocation**: The user invoked `/make-cards` together with `/solutioning` in the same request.
   - In this case, complete the `/solutioning` workflow first so the Solutioning Document exists, then immediately proceed to Phase 1 using that generated document.
3. **Attached / Referenced Solutioning File**: The user explicitly attached a file or provided a path to a solutioning document (e.g., `<Project Root>/.mars/solutioning/<YYYY-MM-DD>-<slug>.md`).

**If NONE of the three conditions above is met:**
- **REJECT immediately.** Do NOT interview the user and do NOT generate any cards.
- Reply clearly (in the user's language) explaining that `/make-cards` can only run when:
  1. There is already a Solutioning Document Artifact in this chat, OR
  2. It is run together with `/solutioning`, OR
  3. A Solutioning Document file is attached/provided.

---

## Phase 1: Analyze the Solutioning Document

Read the full Solutioning Document carefully and map out:
- **Impacted Services** (from Metadata Header & Solution Architecture)
- **Database Schema changes**, **API/gRPC/Event contracts**, and **Data Flow**
- **Implementation Phases** and cross-service dependency order (producer/schema before consumer)
- **Migration Strategy**, **Success Criteria**, and **Risk Assessment** mitigations

Plan the card breakdown so that:
- Cards follow the Implementation Phases and dependency order.
- Each card represents a cohesive, independently testable vertical or service-scoped slice sized at `1`, `2`, `3`, or `5` story points (never `8+`).
- Cross-service work clearly notes the target service/repo and any prerequisite card IDs (e.g., `CARD-01`).

---

## Phase 2: Generate Jira Cards

Read [references/template.md](./references/template.md) and generate every card strictly following these field rules:

1. **Title** *(User Story format)*:
   - Indonesian: `"Sebagai <peran/tim>, saya ingin <fitur/kemampuan>, agar <manfaat/tujuan>."`
     - *Example*: `"Sebagai tim risk, saya ingin rule tidak bisa diedit selama proses backtesting masih berjalan, agar proses backtest berjalan dengan baik."`
   - English: `"As a <role>, I want <capability>, so that <benefit>."`
2. **Description**:
   - Concise summary containing **strictly 10–20 words** (verify the word count!).
   - Written in the same language as the user's conversation.
3. **Definition of Done (DoD)**:
   - Bulleted checklist (`- [ ] ...`) of **technical** work items (e.g., DB migration/index, API/event contract implementation, validation/locking logic, unit & integration tests, error codes/logging/metrics, PR review).
4. **Acceptance Criteria (AC)**:
   - Bulleted checklist (`- [ ] ...`) of **non-technical / business & user-facing** verification items (observable behavior, business rules enforced, user feedback/messages, edge cases from stakeholder perspective).
5. **Story Point**:
   - Strictly one of: **`1`**, **`2`**, **`3`**, or **`5`**.
   - Sizing guide:
     - `1`: Trivial config, minor field/flag, or simple isolated change.
     - `2`: Straightforward single-service endpoint, validation, or small schema update.
     - `3`: Moderate logic with state transitions, cross-component wiring, or non-trivial tests.
     - `5`: Complex service capability, cross-service contract/event integration, or careful migration/backfill.

---

## Phase 3: Save & Present Output

1. **Save Centrally (when in a MARS project)**:
   - If the source document lives under `<Project Root>/.mars/solutioning/<base>.md`, save the cards alongside it at `<Project Root>/.mars/solutioning/<base>-cards.md`.
   - Never write card files into individual microservice git repositories unless the user explicitly asks.
2. **Antigravity Artifact Presentation**:
   - When running in Antigravity, also write the cards as a user-facing Artifact (`<Artifact Directory>/jira_cards_<slug>.md` with `UserFacing: true` and `RequestFeedback: false`) so the user can review and copy them cleanly.
3. **Concise Summary**:
   - Provide a link to the saved file / Artifact, total card count, total story points, and a compact summary table (Card ID, Service, Title, Story Point, Phase).
