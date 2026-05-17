# Project: Zekra (ذكرة) — Alzheimer's Memory Care App

Alzheimer's care app: a caregiver builds a knowledge graph of the family (people, relationships, photos, shared memories, medication schedule, events), and the patient uses an on-device Gemma 4 agent + ArcFace face recognition to recognize loved ones and recall the stories behind their faces. Everything runs on the phone. Built for the Kaggle Gemma 4 Good Hackathon (Health & Sciences track).

## Quick Reference

- **Roadmap:** see TODO.md
- **Competition:** Kaggle Gemma 4 Good Hackathon, deadline May 18 2026
- **Shipping app:** `flutter/` — Flutter for Android (Pixel) + macOS (dev)
- **Training pipeline:** `notebooks/` — Kaggle T4 / Colab A100 for LoRA SFT + LiteRT-LM bundle export
- **Run the app:** `make flutter-run` (sources `.env` for build-time secrets)
- **Static analysis:** `make flutter-analyze`
- **Tests:** `make flutter-test`
- **Deploy to Pixel:** `make deploy-pixel`
- **Lint notebooks:** `make lint`

## Shared conventions

- **No stubs** — implement each function/node fully before moving on. Don't scaffold empty-return placeholders
- **No backward-compat shims** — pre-production project, no deployed users. Just change the code and update all call sites
- **Explicit naming (PEP 20 / equivalent in Dart)** — spell out identifiers: `detection_score` not `det_score`, `bounding_box` not `bbox`, `embedding` not `emb`, `config` not `cfg`. Exceptions: `id`, `url`, `api`, `json`
- **Check `docs/` before external searches** — read `docs/domain-model.md`, `docs/resources.md`, and `docs/decisions.md` before searching externally. Extensive research and conventions are already documented

### Two user roles
- **Patient** — simplified interface, large fonts, two tabs (Today + Stories), chat one tap away. Never quizzed.
- **Caregiver/Family** — hidden behind a long-press + PIN. Manages the KG: adds people, uploads photos, records memories, sets reminders, edits the medication schedule.

## Domain model — read before writing any feature that stores user data

Five top-level concepts, each with a specific role. Don't conflate them:

- **Memory** — nostalgic souvenir tied to people (optionally with photos). Reactive. E.g. "Wedding 1985".
- **Note** — short-term observation stored *in case* the patient asks. Reactive. E.g. "Keys on the counter".
- **Reminder** — proactive surfacing with a trigger + `done` state. Can stand alone (freeform todo) or link to an Event / MedSchedule via `FOR_EVENT` / `FOR_MEDICATION` edges.
- **Event** — dated scheduled thing to attend. E.g. "Dr. appt Tue 3pm".
- **MedSchedule / MedLog** — medication prescription + per-dose adherence log.

**Before adding a new user-data concept, read [docs/domain-model.md](docs/domain-model.md)** — it has disambiguation examples and explains the `Reminder`-as-surfacing-layer pattern. Architectural rationale in [docs/decisions.md](docs/decisions.md) under the 2026-04-12 naming decision.

## Stack at a glance

- **App:** Flutter + Riverpod, ObjectBox (embedded DB with HNSW vector search)
- **LLM:** Gemma 4 E2B / E4B via `flutter_gemma` on a `.litertlm` bundle (LiteRT-LM, GPU)
- **Vision:** Google ML Kit face detection + InsightFace ArcFace (ONNX, 512-dim) via `onnxruntime`
- **Speech:** `speech_to_text` + `flutter_tts`
- **Fine-tuning:** Unsloth LoRA → merge → LiteRT-LM export with tokenizer splice. See `notebooks/` and `docs/litertlm-text-finetune-recipe.md`.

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
- `docs/dart-conventions.md` — Flutter/Dart code conventions for this project
- These feed directly into the Kaggle writeup — keeping them current saves time at submission

## Data

- Photos and the family graph live in the app's private storage on-device (ObjectBox under `<documents>/zekra-objectbox/`). Nothing is synced to a server.
- Training corpora and intermediate datasets sit in `data/` (gitignored).
