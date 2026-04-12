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

## Phase 5: Patient UI
- [ ] Patient web UI — camera capture → photo upload → person profile + memories @TBD
- [ ] Wire up `/identify` — upload photo → face match → person profile @TBD
- [ ] Dementia-friendly design — 48px+ touch targets, 4.5:1 contrast, sans-serif, linear nav @TBD
- [ ] Seed demo family — example family with photos across ages, memories, reminders @amanie [ask @amanie, she has one in local]

## Phase 6: Chat improvements
- [x] Wire up `/chat/stream` (SSE) — `Chat.tsx` uses `useChat` + `TextStreamChatTransport` @amanie
- [ ] Image upload + camera capture — identify people directly from chat @TBD
- [ ] Conversation history — browse past chats, view older identified photos @TBD

## Phase 7.1: Memory & Reminders API
> Agent tools (`note`, `lookup`, `check_meds`, `today_summary`) + med endpoints exist. Missing: REST CRUD for memories/events/reminders/relationships.
- [ ] CRUD endpoints for memories (create, list by person, delete) @TBD
- [ ] CRUD endpoints for events (create, list upcoming, delete) @TBD
- [ ] CRUD endpoints for reminders (create, list by category, delete) @TBD
- [ ] Person relationship management — set/edit/remove `RELATED_TO` edges (schema exists) @TBD

## Phase 7.2: Memory & Reminders UI
> Depends on 7.1 API endpoints.
- [ ] Today's summary view — pending meds, upcoming events, active reminders on app open @TBD
- [ ] Medication tracker — schedule display, dose confirmation button, status (taken/pending/missed) @TBD
- [ ] Memories feed — recent observations stored by agent ("keys on the counter", "Sara visited") @TBD
- [ ] Caregiver: manage med schedules — add/edit/delete via UI (endpoints exist: `POST /meds/schedules`) @TBD
- [ ] Caregiver: manage reminders — appointments, daily notes tied to people @TBD
- [ ] Caregiver: manage relationships — set how people are related (sister, doctor, neighbor) @TBD

## Phase 8: Photo management UX
- [ ] Manage Photos UX improvements — document decisions in `docs/decisions.md` @TBD
- [ ] Cluster upload validation modal — confirm before submitting unlabeled clusters @TBD

## Phase 9: PWA + Caregiver Dashboard
- [ ] PWA setup — installable web app, add-to-homescreen prompt @TBD
- [ ] Starlette-Admin mounted on FastAPI, SQLite for auth (users, roles, sessions) @TBD
- [ ] CRUD views: People, Photos, Memories, Med Schedules, Reminders @TBD
- [ ] File upload for photos through admin panel @TBD

## Phase 10: Offline / Flutter (stretch — qualifies for LiteRT $10K track)
> Kuzu exports a `.zekra` JSON pack. Flutter loads it locally. No server, no internet.
- [ ] Flutter project setup (`flutter_gemma`, `onnxruntime`, `camera`) @TBD
- [ ] ArcFace ONNX on-device via `onnxruntime` Flutter package @TBD
- [ ] Pack exporter — Kuzu → encrypted `.zekra` JSON @amanie
- [ ] `flutter_gemma` (Gemma 4 E2B via LiteRT) replaces Ollama @TBD
- [ ] Simple Dart agent loop — tool calling parser (~100 lines), replaces LangGraph @TBD

## Phase 11: Voice Output — Chirp 3 TTS (stretch)
> Narratives in a caregiver's cloned voice. Familiar voices work even in advanced dementia.
- [ ] Request Chirp 3 Instant Custom Voice allow-list access (Google Cloud) @TBD
- [ ] Caregiver voice recording flow — 10-sec clip + consent in dashboard @TBD
- [ ] Chirp 3 integration — voice cloning + storage in `.zekra` pack @TBD
- [ ] Patient app: narrative → TTS → audio playback in cloned voice @TBD

## Phase 12: Wearable (stretch)
- [ ] Flutter wearable target — Android smart glasses or BLE companion @TBD
- [ ] Bluetooth camera → phone inference flow @TBD

## Phase 13: Submission (May 18, 2026)
- [ ] Record 3-min demo video (YouTube) @both
- [ ] Kaggle writeup (max 1,500 words) @both
- [ ] Deploy live demo (publicly accessible, no login) @both
- [ ] Media gallery + cover image @TBD
- [ ] Submit @both
