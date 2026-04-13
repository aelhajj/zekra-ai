# Project: Zekra (ذكرة) — Alzheimer's Memory Care App

Alzheimer's care app using a Knowledge Graph of people through time + Gemma 4 multimodal vision. Patients upload a photo of someone they don't recognize → the KG + Gemma 4 identifies the person and retrieves shared memories to jog their memory. Built for the Kaggle Gemma 4 Good Hackathon (Health & Sciences track).

## Quick Reference

- **Roadmap:** see TODO.md
- **Competition:** Kaggle Gemma 4 Good Hackathon, deadline May 18 2026
- **Install deps:** `make install`
- **Run everything:** `make dev` (starts Ollama + backend + frontend)
- **Run backend only:** `make run`
- **Run frontend only:** `make dev-frontend`
- **Setup DB:** `make setup-db`
- **Reset DB:** `make reset-db`
- **Format code:** `make format`
- **Lint + typecheck:** `make check`
- **Run tests:** `make test`
- **Local LLM prerequisite:** `ollama pull gemma4:e2b && ollama pull embeddinggemma`

## Shared conventions

- **No stubs** — implement each function/node fully before moving on. Don't scaffold empty-return placeholders
- **No backward-compat shims** — pre-production project, no deployed users. Just change the code and update all call sites
- **Explicit naming (PEP 20)** — spell out identifiers: `detection_score` not `det_score`, `bounding_box` not `bbox`, `embedding` not `emb`, `config` not `cfg`. Exceptions: `id`, `url`, `api`, `json`
- **Check `docs/` before external searches** — read `docs/domain-model.md`, `docs/resources.md`, and `docs/decisions.md` before searching externally. Extensive research and conventions are already documented

### Two user roles
- **Patient** — simplified interface, uploads/takes photo → sees person profile + memories
- **Caregiver/Family** — manages KG: adds people, uploads photos, records memories, sets reminders

## Domain model — read before writing any feature that stores user data

Five top-level concepts, each with a specific role. Don't conflate them:

- **Memory** — nostalgic souvenir tied to people (optionally with photos). Reactive. E.g. "Wedding 1985".
- **Note** — short-term observation stored *in case* the patient asks. Reactive. E.g. "Keys on the counter". (Renamed from the old `MemoryEntry`.)
- **Reminder** — proactive surfacing with a trigger + `done` state. Can stand alone (freeform todo) or link to an Event / MedSchedule via `FOR_EVENT` / `FOR_MEDICATION` edges.
- **Event** — dated scheduled thing to attend. E.g. "Dr. appt Tue 3pm".
- **MedSchedule / MedLog** — medication prescription + per-dose adherence log.

**Before adding a new user-data concept, read [docs/domain-model.md](docs/domain-model.md)** — it has disambiguation examples and explains the `Reminder`-as-surfacing-layer pattern. Architectural rationale in [docs/decisions.md](docs/decisions.md) under the 2026-04-12 naming decision.

## Backend & Frontend

See `backend/CLAUDE.md` and `frontend/CLAUDE.md` for stack-specific conventions.

## Git workflow

- **Feature branches** — never push directly to `master`. Create a branch per feature/task
- **Branch naming:** `feature/`, `fix/`, `chore/` prefix (e.g. `feature/patient-ui`, `fix/embed-crash`, `chore/update-deps`)
- **Pull requests** — open a PR to `master`, get a review before merging
- **Commit messages** — concise, focus on "why" not "what". Update TODO.md + docs in the same commit
- **Don't force push** to shared branches (master)

## Progress Tracking

- **Always update `TODO.md` after completing work** — check off finished items, add new items as they emerge, update details if scope changed
- Before starting a task, read `TODO.md` to understand current priorities and what's assigned to you
- After finishing a task, update `TODO.md` in the same commit — don't leave it for later

## Documentation

- **Always update docs in the same commit as the code change** — don't leave it for later
- `docs/domain-model.md` — canonical naming guide (Memory / Note / Reminder / Event / MedSchedule). Update if you change how user data is modeled
- `docs/decisions.md` — log every architecture/tech decision with reasoning. If you chose X over Y, explain why
- `docs/resources.md` — log every URL, paper, dataset, tool, or library used. Include license info
- These feed directly into the Kaggle writeup — keeping them current saves time at submission

## Data

- Photos stored in `data/photos/{person_id}/` (gitignored)
- Person/memory/event data stored in `data/profiles/` as JSONL (gitignored)
- Kuzu DB + SQLite checkpoints in `packs/` (gitignored)
