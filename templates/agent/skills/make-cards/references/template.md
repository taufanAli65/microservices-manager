# Jira Cards Breakdown Template

Use this structure when generating Jira cards via `/make-cards`. Match the language of the user's conversation (Indonesian or English) for all card content.

---

```markdown
# Jira Cards: <Feature / Initiative Title>

- **Source Solutioning Doc**: `<filename or path>`
- **MARS Project**: `<project-name>` *(or `N/A`)*
- **Total Cards**: `<N>`
- **Total Story Points**: `<sum>`

## Summary Table

| ID | Phase | Service | Title (User Story) | Story Point | Depends On |
| :--- | :--- | :--- | :--- | :---: | :--- |
| `CARD-01` | Phase 1 | `<service-a>` | Sebagai ..., saya ingin ..., agar ... | 3 | - |
| `CARD-02` | Phase 2 | `<service-b>` | Sebagai ..., saya ingin ..., agar ... | 2 | `CARD-01` |

---

## CARD-01 — `<service-a>` (Phase 1)

- **Title**: Sebagai <peran>, saya ingin <kemampuan yang diinginkan>, agar <manfaat/tujuan>.
- **Description**: <Deskripsi singkat tepat 10–20 kata dalam bahasa percakapan user yang menjelaskan inti pekerjaan kartu ini.>
- **Story Point**: `3` *(must be 1, 2, 3, or 5)*

### Definition of Done (Technical)
- [ ] <Pekerjaan teknikal 1 — mis. migrasi skema / endpoint / locking logic>
- [ ] <Pekerjaan teknikal 2 — mis. unit test & integration test lulus>
- [ ] <Pekerjaan teknikal 3 — mis. structured logging, metrics, & error code sesuai konvensi>
- [ ] <Pekerjaan teknikal 4 — mis. PR direview & lulus CI/CD>

### Acceptance Criteria (Non-Technical)
- [ ] <Kriteria perilaku bisnis/user 1 — mis. aksi ditolak saat proses sedang berjalan>
- [ ] <Kriteria perilaku bisnis/user 2 — mis. pesan status yang jelas tampil ke pengguna>
- [ ] <Kriteria perilaku bisnis/user 3 — mis. aksi kembali diizinkan setelah proses selesai>

---

*(Repeat `## CARD-XX` for every card in implementation-phase order.)*
```
