# TODO — Zekra

> **Owners:** amanie (backend, ML, KG, fine-tuning) · TBD (frontend, PWA, mobile, chat)
> **Deadline:** May 18, 2026

## Done
- ~~Phase 0: Research & Design~~ @amanie
- ~~Phase 1: Core Infrastructure~~ @amanie
- ~~Phase 2: Face Matching Pipeline~~ @amanie
- ~~Phase 2.5: Ingest Pipeline~~ @amanie
- ~~Phase 3: Memory Layer & Reminders~~ @amanie

## Phase 4: Fine-tuning Gemma 4
> Two LoRA adapters on Gemma 4 E2B via Unsloth (qualifies for Unsloth $10K track). Trains on Colab T4.

### Adapter 2: Cross-age face verification @amanie
- [ ] Download pose/occlusion datasets
  - CFP-FP (500 ids, frontal-profile), CPLFW (3K pose pairs), RMFRD (525 ids masked/unmasked), MLFW (3K masked pairs)
- [x] Add pose/occlusion pairs to `prepare_faces.py` (~2.5K new → ~7.5K total)
  - Cross-pose positives from CFP-FP/CPLFW (~1.5K), occlusion positives from RMFRD/MLFW (~1K)
  - Pose-specific and occlusion-specific response templates
  - Updated `notebooks/care_dialogue_seed.ipynb` with per-source breakdown
  - Updated `notebooks/face_recognition_finetune.ipynb` for expanded dataset
  - Renamed `KAGGLE_UPLOAD.md` → `COLAB_UPLOAD.md` (correct Colab workflow)
- [ ] Train face verification LoRA on Colab T4 (`unsloth/gemma-4-E2B-it`, r=32)

### Adapter 1: Care dialogue @amanie
- [ ] Synthetic multilingual Zekra data
  - 50 hand-crafted English seeds → expand to ~150-200/lang × 10 languages via Gemini Flash
  - Languages: en, ar, es, fr, hi, zh, pt, ja, ko, tr (cultural adaptation, not translation)
  - Triple LLM-as-judge (clinical safety, warmth, banned phrases) → ~1.5-2K judged examples
- [ ] Combine ~5K filtered therapy + ~2K Zekra synthetic → train care dialogue LoRA

### Embedding model upgrade @amanie
- [x] Upgrade InsightFace `buffalo_sc` → `buffalo_l` (ResNet50, better pose tolerance)
  - Configurable via `settings.face_model` / `FACE_MODEL` env var
  - Top-1 accuracy: 70% → 73%, scores higher across all age gaps, 3 new matches, 0 regressions
- [x] Re-run eval with `buffalo_l`, compare accuracy
- [ ] Encourage multiple reference photos per person (different angles) in caregiver UX

### Wrap-up @amanie
- [ ] Test both adapters end-to-end, document results and limitations

## Phase 4.7: Patient/Caregiver dual-mode shell (Flutter) @amanie
> Single Flutter app on the patient's phone, two modes. Patient mode default + always-on; caregiver mode gated by PIN, auto-locks back after inactivity. See [decisions.md 2026-04-26](docs/decisions.md#2026-04-26-patientcaregiver-dual-mode-in-a-single-flutter-app). All Phase 5 / Phase 8 patient + caregiver screens live inside this shell.
- [ ] `AppMode` Riverpod provider in `flutter/lib/` — `patient` (default) | `caregiver`, with `enterCaregiverMode(pin)` and `returnToPatientMode()`
- [ ] Replace `HomeScreen` tab bar in `flutter/lib/main.dart` with mode-aware router → `PatientShell` or `CaregiverShell`
- [ ] `PatientShell` — wraps navigator with `PopScope` to swallow back gestures, no settings/gear/menu icons, single-action layout, distinct warm theme
- [ ] `CaregiverShell` — bottom-nav with People · Memories · Reminders · Meds · Activity tabs, denser admin-style theme variant, top-right "Hand back to [patient name]" button
- [ ] Hidden caregiver entry point — long-press a neutral patient-home element (date corner) for 2s → PIN pad. Never a visible toggle in patient mode
- [ ] PIN gate — store hashed PIN in ObjectBox (single `Settings` entity), verify on entry, lockout after N wrong attempts
- [ ] Optional biometric shortcut — `local_auth` package, falls back to PIN if biometric unavailable / not enrolled
- [ ] Inactivity auto-lock — 5-min timer in caregiver mode, resets on every touch event, fires `returnToPatientMode()` on expiry
- [ ] Mode-transition animation — brief visible handoff when switching modes so the patient sees the phone become "their" home
- [ ] Tests: PIN verify success/fail, lockout after N attempts, auto-lock fires on inactivity, mode switch resets navigator stack, patient shell rejects back-navigation

## Phase 5: Patient UI (lives inside `PatientShell` from Phase 4.7)
- [ ] Patient orientation home — large date/time, today's reminders (meds + events via Phase 7 endpoints), "who's coming today," single warm "Who's with me?" button @TBD
- [ ] "Who's with me?" flow — camera capture → on-device face match → warm narrative ("This is your daughter Sarah, you went to her wedding in 1985…"). Never asks "do you know who this is?" @TBD
- [ ] Dementia-friendly design — 48px+ touch targets, 4.5:1 contrast, sans-serif, no auto-play, no carousels, persistent labels (per AbilityNet guidelines in `docs/research-literature-review.md`) @TBD
- [ ] Seed demo family — example family with photos across ages, memories, reminders @amanie [ask @amanie, she has one in local]

## Phase 6: Chat improvements
- [x] Wire up `/chat/stream` (SSE) — `Chat.tsx` uses `useChat` + `TextStreamChatTransport` @amanie
- [x] Langfuse tracing — full agent traces (prompts, tool calls, decisions, timing) via `CallbackHandler` on both chat endpoints. Enables debugging small-model tool-call failures. See [docs/decisions.md](docs/decisions.md#2026-04-12-langfuse-for-agent-observability) @amanie
- [ ] Investigate why Gemma 4 E2B skips the `note` tool on declarative observations (e.g. "I put my keys on the counter") — diagnose via Langfuse traces once populated. Options: dedicated extraction node, stronger system prompt examples, or Gemma fine-tune signal @amanie
- [ ] Self-host Langfuse (docker compose) before any real patient data flows — cloud tier ok for hackathon synthetic data only @amanie
- [ ] Image upload + camera capture — identify people directly from chat @TBD
- [ ] Conversation history — browse past chats, view older identified photos @TBD

## Phase 7: Domain API — Memory / Note / Reminder / Event @amanie
> REST CRUD for the four top-level concepts + Relationships. Naming and relationships defined in [docs/domain-model.md](docs/domain-model.md) — read first. Step-by-step breakdown lives in a separate plan.
- [x] Rename + restructure graph models (`MemoryEntry` → `Note`; `Reminder` gains `trigger_at` / `recurrence` / `done`; new `FOR_EVENT` and `FOR_MEDICATION` edges)
- [x] Memories CRUD — nostalgic souvenirs, caregiver-authored
- [x] Notes CRUD — reactive lookup layer (`note` agent tool writes via same store method)
- [x] Reminders CRUD — proactive surfacing; can link to Event or MedSchedule via edge, or stand alone
- [x] Events CRUD — scheduled attended things
- [x] Relationships — `RELATED_TO` edges between People (now with `relation_type` property)
- [x] Wire-up in `backend/api/v1/__init__.py`, tests for each bucket, refactor `today_summary` to single-query `Reminder` joins

## Phase 7.5: Background jobs — APScheduler @amanie
> Standalone scheduler step. `AsyncIOScheduler` runs inside the FastAPI process via `lifespan`, persists jobs to `packs/checkpoints.sqlite` so missed fires recover across restarts. PWA-only / Phase 11 offline modes won't have this (no Python process) — materialization logic has to move into Dart there. Full breakdown to live in a separate plan doc.
- [ ] Add `apscheduler` to `pyproject.toml`, wire `AsyncIOScheduler` into a FastAPI `lifespan` hook
- [ ] Job: materialize Reminders from active `MedSchedule` dose times (daily, creates `FOR_MEDICATION`-linked Reminders for the next 24h)
- [ ] Job: prune stale `Note` rows per `DecayCategory` (volatile >24h, slow_decay >7d — delete, don't just mark)
- [ ] Tests: inject a fake clock, assert the materialize-from-MedSchedule job produces the expected Reminders

## Typed Frontend API Client @amanie
> Replace the hand-written interfaces in [frontend/src/lib/api.ts](frontend/src/lib/api.ts) with generated types from FastAPI's OpenAPI spec. Runs after Phase 7 so all new endpoints are captured.
- [ ] Install `openapi-typescript` + `openapi-fetch` in `frontend/` (devDependencies)
- [ ] Add `npm run generate:api` script that reads `http://localhost:8000/openapi.json` → `src/lib/api-types.ts`
- [ ] Replace hand-written interfaces in `src/lib/api.ts` with `createClient<paths>()` + re-exports from generated types
- [ ] Update callers in `src/components/**` to use the typed client (`api.POST("/v1/...")` instead of raw `fetch`)
- [ ] Add codegen step to `make check` (or a pre-commit hook) so stale types fail CI

## Phase 8: Patient & Caregiver UI for the domain model
> Patient screens live in `PatientShell`, caregiver screens in `CaregiverShell` (Phase 4.7). Depends on Phase 7 API endpoints. Naming reference: [docs/domain-model.md](docs/domain-model.md).
- [ ] Today's summary view — due reminders (incl. meds + events via edges) on app open @TBD
- [ ] Medication tracker — MedSchedule display, dose confirmation → writes MedLog, status (taken/pending/missed) @TBD
- [ ] Notes feed — recent `Note` entries ("keys on the counter", "wallet in drawer"), grouped by topic @TBD
- [ ] Memories feed — nostalgic `Memory` entries (souvenirs tied to people, with optional photos) @TBD
- [ ] Caregiver: manage med schedules — add/edit/delete via UI (endpoints exist: `POST /meds/schedules`) @TBD
- [ ] Caregiver: manage reminders + events — create freeform todos or event-linked reminders @TBD
- [ ] Caregiver: manage relationships — set how people are related (sister, doctor, neighbor) @TBD

## Phase 9: Photo management UX
- [ ] Manage Photos UX improvements — document decisions in `docs/decisions.md` @TBD
- [ ] Cluster upload validation modal — confirm before submitting unlabeled clusters @TBD

## Phase 10: PWA + Caregiver Dashboard
- [ ] PWA setup — installable web app, add-to-homescreen prompt @TBD
- [ ] Starlette-Admin mounted on FastAPI, SQLite for auth (users, roles, sessions) @TBD
- [ ] CRUD views: People, Photos, Memories, Med Schedules, Reminders @TBD
- [ ] File upload for photos through admin panel @TBD

## Phase 11: Offline / Flutter (stretch — qualifies for LiteRT $10K track)
> Kuzu exports a `.zekra` JSON pack. Flutter loads it locally. No server, no internet.
- [ ] Flutter project setup (`flutter_gemma`, `onnxruntime`, `camera`) @TBD
- [ ] ArcFace ONNX on-device via `onnxruntime` Flutter package @TBD
- [ ] Pack exporter — Kuzu → encrypted `.zekra` JSON @amanie
- [ ] `flutter_gemma` (Gemma 4 E2B via LiteRT) replaces Ollama @TBD
- [ ] Simple Dart agent loop — tool calling parser (~100 lines), replaces LangGraph @TBD

## Phase 12: Voice Output — Chirp 3 TTS (stretch)
> Narratives in a caregiver's cloned voice. Familiar voices work even in advanced dementia.
- [ ] Request Chirp 3 Instant Custom Voice allow-list access (Google Cloud) @TBD
- [ ] Caregiver voice recording flow — 10-sec clip + consent in dashboard @TBD
- [ ] Chirp 3 integration — voice cloning + storage in `.zekra` pack @TBD
- [ ] Patient app: narrative → TTS → audio playback in cloned voice @TBD

## Phase 13: Wearable (stretch)
- [ ] Flutter wearable target — Android smart glasses or BLE companion @TBD
- [ ] Bluetooth camera → phone inference flow @TBD

## Phase 14: Submission (May 18, 2026)
- [ ] Record 3-min demo video (YouTube) @both
- [ ] Kaggle writeup (max 1,500 words) @both
- [ ] Deploy live demo (publicly accessible, no login) @both
- [ ] Media gallery + cover image @TBD
- [ ] Submit @both
