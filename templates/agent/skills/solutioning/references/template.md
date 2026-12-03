# Solutioning Document Blueprint (8-Section Standard)

Use this exact 8-section structure when generating a Solutioning Document via `/solutioning`. Translate headings and prose to match the user's prompt language (e.g., Indonesian or English) while preserving the exact section order and completeness.

If a sub-section does not apply to the solution, **keep the heading** and write `N/A — <concise reason>` rather than omitting it.

---

```markdown
# Solutioning: <Feature / Initiative Title>

## 1. Metadata Header

| Field | Value |
| :--- | :--- |
| **Title** | <Feature / Initiative Title> |
| **MARS Project** | `<project-name>` |
| **Primary Service** | `<active-service-repo>` |
| **Impacted Services** | `<service-a>`, `<service-b>` (from MARS Graph & interview) |
| **Author** | <User / Team> |
| **Date** | <YYYY-MM-DD> |
| **Status** | Draft — Pending Review |
| **Ticket / Ref** | <Jira / Issue ID or `N/A`> |
| **Version** | `v1.0` |

---

## 2. Executive Summary

Provide a concise 1–2 paragraph high-level summary covering:
- What is being solved and why it matters now.
- The chosen architectural approach and which MARS services are involved.
- Expected business/technical outcome and key trade-offs or assumptions.

---

## 3. Problem Statement

### 3.1 Context & Background
Briefly explain the current system behavior and relevant constraints discovered from the codebase and MARS Graph.

### 3.2 Pain Points
- Concrete technical or business limitations today.

### 3.3 Goals & Non-Goals
- **Goals**:
  - <Measurable goal 1>
- **Non-Goals (Out of Scope)**:
  - <Explicitly excluded item 1>

---

## 4. Solution Architecture

### 4.1 Architecture & Cross-Service Diagram
Visualize the proposed architecture and cross-service interactions (incorporating upstream callers and downstream dependencies from MARS Graph).

```mermaid
flowchart LR
    Client["Client / Caller"] --> SvcA["service-a (Modified)"]
    SvcA -->|"HTTP / gRPC"| SvcB["service-b (Existing)"]
    SvcA --> DB[("Primary DB")]
```

Briefly explain component responsibilities, ownership boundaries, and alignment with project conventions.

### 4.2 Database Schema
Provide DDL snippets, table/collection changes, indexes, or an `erDiagram` — or write `N/A — <reason>` if no persistence changes are required.

```sql
-- Example DDL / migration preview (or N/A)
```

### 4.3 API / gRPC / Event Contracts
Specify all new or modified contracts (REST endpoints, gRPC RPCs, Kafka/PubSub topics, shared packages), including:
- Method / Path / Topic name
- Request & Response payload schemas
- Auth, idempotency keys, and error codes (following project conventions)
- Backward compatibility notes
*(Or `N/A — <reason>` if no external/internal contracts change.)*

### 4.4 Data Flow
Show the end-to-end runtime flow for the happy path and key failure/retry paths.

```mermaid
sequenceDiagram
    participant C as Client
    participant A as service-a
    participant B as service-b
    C->>A: Request
    A->>B: Downstream Call
    B-->>A: Response
    A-->>C: Final Result
```

Summarize step-by-step execution, retry/timeout policy, and consistency model (strong vs. eventual).

---

## 5. Implementation Phases

Break delivery into ordered, verifiable phases respecting cross-service dependency order (e.g., contract/producer before consumer):

| Phase | Target Service(s) | Key Deliverables | Dependencies | Verification |
| :--- | :--- | :--- | :--- | :--- |
| **Phase 1** | `<service-a>` | <Schema / contract / core logic> | None | Unit & contract tests |
| **Phase 2** | `<service-b>` | <Consumer / integration> | Phase 1 deployed | Integration & E2E tests |

Include any important implementation notes or convention rules per phase.

---

## 6. Migration Strategy

*(If no migration/rollout risk applies, write `N/A — <reason>`.)*

- **Backward Compatibility**: How old and new versions coexist during rolling deployments (e.g., expand-and-contract).
- **Rollout Plan & Feature Flags**: Deployment order across services, canary/gradual percentage, feature flag keys.
- **Data Migration / Backfill**: Script/job approach, batching, idempotency, and verification checks (or `N/A`).
- **Rollback Plan**: Exact steps to safely revert code, flags, or schema if anomalies occur.

---

## 7. Success Criteria

- **Functional Acceptance Criteria**:
  - [ ] <Verifiable functional behavior 1>
  - [ ] <Verifiable functional behavior 2>
- **Non-Functional Requirements & SLOs**:
  - Latency, throughput, error rate, availability targets.
- **Observability & Alerting**:
  - Key metrics, structured logs, traces, and alerts to monitor post-release.

---

## 8. Risk Assessment

| Risk | Likelihood | Impact | Blast Radius / Services | Mitigation Strategy |
| :--- | :--- | :--- | :--- | :--- |
| <Risk 1> | Low / Med / High | Low / Med / High | `<service-a>`, `<service-b>` | <Concrete mitigation> |

### Documented Assumptions
- List any assumptions made during the interview (especially if the user requested early generation).
```
