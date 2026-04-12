# TODO — Zekra

> **Parallelization legend** — tags on unfinished items mark who can pick them up:
> - **[BE]** backend (Python, FastAPI, graph, vision, pipelines)
> - **[FE]** frontend (React, Vite, components, UI)
> - **[ML]** fine-tuning / data work (Unsloth, LoRA, dataset prep)
> - **[Mobile]** Flutter / on-device
> - **[BE+FE]** needs coordination — full-stack smoke once both sides are in
>
> Rule of thumb: **BE-first for now.** Schemas and endpoint shapes are still in flux, so FE work follows real BE endpoints rather than mocks. Revisit when the surface stabilizes.

## Phase 0: Research & Design (done)
- [x] Project setup — pyproject.toml, directory structure, deps
- [x] Literature review — reminiscence therapy, clinical evidence, competitive landscape
- [x] Validate interaction model — "warm sharing" not "recognition testing" (clinically critical)
- [x] Research face matching approach — hybrid embedding + VLM, validated by past hackathon winners
- [x] Choose face embedding model — InsightFace ArcFace MobileFaceNet (ONNX, both runtimes)
- [x] Research JS/browser face recognition — onnxruntime-web + same ONNX model
- [x] License — CC-BY 4.0 (matches competition winner requirement)
- [x] Document architecture decisions, resources, literature review
- [x] Design agent guardrails — clinical safety rules, confidence tiers, banned phrases, content filtering
- [x] Draft system prompt with guardrails baked in
- [x] Research fine-tuning datasets — cross-age face (CACD, LAG, FG-NET), therapist-patient dialogue, empathetic dialogue

## Phase 1: Core Infrastructure
- [x] Rewrite graph schema for Zekra domain (Person, Photo, Memory, Event, Reminder)
- [x] Rewrite domain models (Pydantic)
- [x] Build graph builder for person profiles (JSONL → Kuzu)
- [x] Create system prompt for Zekra agent ("warm sharing" tone, never "do you remember?")
- [x] Implement output validation layer (banned phrase detection, confidence tier enforcement)
- [x] Tool result sanitization (scrub KG data before agent sees it — inspired by Claude Code layered guardrails)
- [x] Event logging — structured JSON logs for agent interactions (turn timing, tool calls, validation flags)
- [x] Rewrite agent tools (find person, get memories, manage reminders)
- [x] Context trimming as shared LLM utility (`backend/llm/context.py`)
- [x] Update API routes — v1 versioned: photo upload, people CRUD, chat + streaming
- [x] Global error handling (FastAPI exception handler)
- [x] Migrate KGLite → Kuzu (native HNSW, auto-persistence, no pandas)
- [x] Custom exception hierarchy (`GraphError` → `NodeNotFoundError`, `DuplicateNodeError`, `QueryError`)
- [x] `GraphStore` abstraction — typed Pydantic-aware wrapper over Kuzu

## Phase 2: Face Matching Pipeline
- [x] Vision module — face detection + alignment (InsightFace SCRFD, bundled with `insightface`)
- [x] Face embedding — InsightFace ArcFace MobileFaceNet (Python: `insightface`, Flutter: `onnxruntime` package)
- [x] Store face embeddings in graph vector search (Kuzu native HNSW)
- [x] Photo upload → embed → vector search → top candidates (`POST /api/v1/identify`)
- [x] Gemma 4 reasoning — two LangGraph graphs:
  - [x] Ingest pipeline (`backend/pipelines/ingest.py`) — batch photo upload → embed → auto-assign or Gemma verify, human-in-the-loop via `interrupt_before`
  - [x] Agent identify tool (`identify_person` in `agent/tools.py`) — face match → KG context → warm narrative
  - [x] Shared logic in `vision/search.py`: `search_by_vector()`, `get_candidate_context()`
- [x] Confidence handling — graceful fallback when no match or low confidence (thresholds in `vision/search.py`)
- [x] Seed test KG — 5 FG-NET subjects, 1 profile photo each (most recent), younger photos held out (`scripts/seed_demo.py`)
- [x] Evaluation: top-1 70% (31/44), top-3 70%, zero wrong identifications (`scripts/eval_faces.py`)
- [x] Evaluation: false positive rate 0/42 on unknown subjects — thresholds hold
- [x] Evaluation: cross-age accuracy — 100% at <15yr gap, degrades to ~50% at 25yr+, fails at 30yr+
- [x] Threshold calibration — 0.4/0.7 validated: 0.4 catches all true matches, 0.7 rarely triggers (most cross-age scores land 0.4–0.65)
- [x] `tests/test_vision.py` — embedder (path, bytes, batch, determinism), search_by_vector, get_candidate_context

## Phase 2.5: LangGraph photo ingestion pipeline
> Breaks the "1 photo = 1 person" assumption. One LangGraph graph, one state per run, one `POST /ingest` endpoint — batch size is data, not architecture. Clustering is ephemeral graph state, never a KG entity.
>
> **Detailed plan:** see `~/.claude/plans/elegant-brewing-umbrella.md` — layered build order (Layer 0 plumbing → Layer 1 pure vision helpers → Layer 2 KG read rewrite → Layer 3 state + 10 nodes → Layer 4 API + downstream → Layer 5 tests), critical files, reused utilities, and acceptance checks.

- [x] Schema layout — `Photo` slimmed, `FaceDetection` added, `HAS_FACE` + `OF_PERSON` rels, `face_embedding_index` on FaceDetection (`backend/models/graph.py`, `backend/graph/schema.py`)
- [x] Layer 0 — plumbing: deps (`langgraph-checkpoint-sqlite`, `scikit-learn`), `backend/llm/checkpointer.py`, `AUTO_ASSIGN_HIGH` constant
- [x] Layer 1 — pure vision helpers: `FaceEmbedder.detect_all` + `DetectedFace`, `backend/vision/exif.py`, `backend/vision/clustering.py`
- [x] Layer 2 — rewrite `search_by_vector` against `FaceDetection` with `labeled_only` flag
- [ ] Layer 3 — `IngestState` TypedDict + 10 nodes (`ingest` → `discard_unlabeled`) + `build_ingest_graph()` factory.
  - [x] `ingest` node — creates `Photo` nodes from `photos_in`
  - [x] `detect` node — EXIF + `FaceEmbedder.detect_all` → `FaceDetection` nodes + `HAS_FACE` edges; deletes zero-face photos
  - [x] `match` node — `search_by_vector(labeled_only=True)` per face → `matches`
  - [x] `auto_assign` node — `AUTO_ASSIGN_HIGH` threshold → `OF_PERSON` edges (idempotent via `MERGE`)
  - [x] `group` node — `dbscan_with_co_occurrence` on `detections − auto_assigned`; fetches photo `date_taken` for cluster `date_range`; dehydrates via `model_dump(mode="json")`
  - [x] `suggest` node — `propose_merges` on clusters → `merge_hints` (pure compute, no KG)
  - [x] `route_after_suggest` conditional edge + `await_review` interrupt node
  - [x] `apply_labels` + `discard_unlabeled` (resume path)
- [ ] Layer 4 — `POST /ingest`, `GET /ingest/sessions`, `/identify` call site; agent tool fixes; seed + eval rewrite; delete `backend/api/v1/photos.py`
  - [x] `POST /api/v1/ingest` — upload photos, start graph, return review payload or done
  - [x] `POST /api/v1/ingest/review` — resume with caregiver labels
  - [x] `GET /api/v1/ingest/sessions` — list recent sessions
  - [x] `get_ingest_graph` dependency + `thumbnails_dir` config
  - [x] Delete `backend/api/v1/photos.py` (replaced by ingest)
  - [x] Agent tool fixes (`get_person_profile` HAS_PHOTO→OF_PERSON/HAS_FACE, `identify_person` reuse embedder)
  - [x] Seed + eval script rewrite for new schema (Photo→HAS_FACE→FaceDetection→OF_PERSON→Person)
- [x] Layer 5 — tests (`test_ingest_graph` 7 tests, schema-fix `test_graph` + `test_vision` + `test_models`; 95/95 passing)
- [x] Local LLM setup: `gemma4:e2b` + `embeddinggemma` already pulled, documented in CLAUDE.md
- [x] Update `docs/decisions.md` with Phase 2.5 design rationale (Photo/FaceDetection split, one-graph-one-state, co-occurrence in DBSCAN, noise promotion, `labeled_only=True`, `AUTO_ASSIGN_HIGH` vs `CONFIDENCE_HIGH`, discard-via-absence, SqliteSaver location)

### Frontend — [FE]
> Starts once BE `/ingest` endpoint is stable. All mutations flow through one endpoint; all validation is client-side before submit.

- [x] Tab nav in `App.tsx` — "Chat" / "Manage Photos" (shadcn Tabs)
- [x] `lib/api.ts` — typed wrappers for `/ingest`, `/ingest/sessions`, `/identify`, `/photos`
- [x] `UploadArea.tsx` — drag-drop multi-file upload + batch label input
- [x] `ReviewPanel.tsx` — cluster cards with thumbnails, label inputs (existing Person / new / skip), merge hint suggestions
- [x] `ClusterCard.tsx` — thumbnails + candidate suggestions + 3-mode label control
- [x] `MergeHint.tsx` — "these might be the same person" alert with score
- [x] `IngestPage.tsx` — state machine: idle → uploading → review → submitting → done → detail
- [x] `SessionList.tsx` — clickable past sessions, done sessions open detail view
- [x] `SessionDetail.tsx` — cluster results (read-only) + photo grid with annotations
- [x] `PhotoCard.tsx` — photo with editable caption/location/occasion + detected face badges
- [x] BE: `session_clusters` SQLite table persists cluster results at session completion
- [x] BE: `GET /ingest/sessions/{thread_id}` returns clusters (SQLite) + photos (Kuzu)
- [x] BE: `PUT /photos/{photo_id}` updates photo annotations (caption, location, occasion) in Kuzu
- [x] BE: Photo model extended with caption, location, occasion fields
- [x] BE: StaticFiles mounts for `/thumbnails` and `/photos`
- [ ] **Local validation before submit:** if any clusters unlabeled, confirmation modal before submitting

## Phase 3: Memory Layer & Reminders

### Memory entries — topic-based with occurrence tracking
- [x] `MemoryEntry` model — topic (slug), content, category, observed_at
- [x] Categories with passive decay: `volatile` (<24h), `slow_decay` (<7d), `permanent`, `event` (expires after date)
- [x] Each observation is its own node, grouped by topic — e.g. multiple `keys_location` entries
- [x] Freshness tiers at query time: fresh / hedge / stale (based on age + category)
- [x] Frequency-weighted recency ranking: `score = count * recency_factor` for alternative suggestions

### Medication tracking
- [x] `MedSchedule` model — medication name, dosage, times per day (caregiver sets)
- [x] `MedLog` model — confirmation that a dose was taken (timestamp, confirmed_by)
- [x] Relationship: `MED_LOG_FOR` (MedLog → MedSchedule) — standalone, no Person link (single-patient app)

### Agent tools
- [x] `note` — silently store observations from conversation ("keys on counter") as MemoryEntry
- [x] `lookup` — search by topic, return current + frequency-ranked alternatives
- [x] `check_meds` — compare today's MedSchedule vs MedLog, return pending doses
- [x] `today_summary` — aggregate tool: pending meds + today's events + active reminders

### API & system prompt
- [x] `POST /api/v1/meds/schedules` — caregiver creates med schedule
- [x] `POST /api/v1/meds/confirm` — patient/caregiver confirms a dose
- [x] `GET /api/v1/meds/pending` — pending doses for today (frontend polls)
- [x] Update system prompt — agent proactively calls `note`, uses `today_summary` for greetings

## Phase 4: Fine-tuning Gemma 4 (HIGH PRIORITY — core differentiator) — [ML]
> Two LoRA adapters on one base model via Unsloth. Qualifies for Unsloth $10K track. Entire phase is ML/BE — runs fully in parallel with FE work on Phases 2.5 and 5.

### Data acquisition
- [x] Download care dialogue datasets (Kaggle + HuggingFace):
  - [x] Empathetic Dialogues LLM-ready 19.5K (HF: Estwld, Apache-2.0)
  - [x] MentalChat16K (HF: ShenLab, MIT) — 16K counselor-client conversations
  - [x] Mental Health Counseling 3.5K (HF: Amod) — real licensed professionals
  - [x] Synthetic Therapy 99K (Kaggle, CC0) — volume for therapeutic patterns
  - [x] Mental Health Chatbot: Friend & Expert (Kaggle, CC0) — warmth calibration
- [x] Download face verification datasets:
  - [x] FG-NET — 1,002 images, 82 subjects, cross-age pairs (positives)
  - [x] FIW (Families in the Wild) — 58K images, 980 families, 8 relationship types (hard negatives)
- [ ] **[ML]** Download pose/occlusion face datasets:
  - [ ] CFP-FP (Celebrities in Frontal-Profile) — 500 identities, 7K images, frontal-profile pairs
  - [ ] CPLFW (Cross-Pose LFW) — 3K positive pairs with deliberate pose variation
  - [ ] RMFRD (Real-World Masked Face Recognition) — 525 identities, 5K masked + 90K unmasked
  - [ ] MLFW (Masked LFW) — 3K pairs with synthetic mask augmentation
  - [ ] WebFace-OCC — 804K images, 10K subjects, paired clean/occluded (request access)
  - [ ] Kaggle combined pack: AgeDB-30 + CALFW + CPLFW + LFW (aligned 112x112, one download)
- [x] Document all datasets with sources, licenses, local paths in `docs/resources.md`

### Adapter 1: Care dialogue
- [x] `scripts/finetune/prepare_dialogue.py` — filter + format generic therapy data:
  - [x] Loaders for all 5 datasets (Empathetic Dialogues, MentalChat16K, Counseling 3.5K, Synthetic 99K, Chatbot 202)
  - [x] Filters: banned phrases, clinical content, quality (length, completeness), relevance scoring
  - [x] Source-capped sampling (25% empathetic, 20% mentalchat, 15% counseling, 35% synthetic, 5% chatbot)
  - [x] Format into ShareGPT JSONL with Zekra system prompt (8K balanced, 7.2K train + 800 val)
  - [x] `notebooks/prepare_data.ipynb` — interactive exploration, filter stats, sample inspection
- [ ] Zekra-specific multilingual synthetic data (seed + expand + triple-judge):
  - [ ] Hand-craft ~50 English seed examples covering all system prompt scenarios
  - [ ] Expand seeds → ~150-200 per language × 10 languages via Gemini Flash
  - [ ] Languages: English, Arabic, Spanish, French, Hindi, Mandarin, Portuguese, Japanese, Korean, Turkish
  - [ ] Cultural adaptation per language (local names, traditions, family dynamics — not translation)
  - [ ] Triple LLM-as-judge (Gemini, Claude, third TBD) — score clinical safety, warmth, banned phrase avoidance
  - [ ] Majority-vote filter → ~1.5-2K judged multilingual Zekra examples
- [ ] Combine: ~5K filtered therapy + ~2K judged multilingual Zekra = ~7-8K total, train/val split
- [ ] Train care dialogue LoRA adapter via Unsloth

### Adapter 2: Cross-age face verification
- [x] `scripts/finetune/prepare_faces.py` — construct image pairs:
  - [x] Positive pairs: same person, different ages (FG-NET) — 2,500 (prioritized large age gaps)
  - [x] Hard negatives: family members who look alike (FIW) — 2,000
  - [x] Easy negatives: unrelated people (cross-subject) — 500
  - [x] Format as visual QA: image pair + "are these the same person?" (5K pairs, 4.5K train + 500 val)
- [ ] **[ML]** Add pose/occlusion pairs to `prepare_faces.py`:
  - [ ] Cross-pose positives: same person frontal vs profile (CFP-FP, CPLFW) — ~2K pairs
  - [ ] Occlusion positives: same person with/without mask (RMFRD, MLFW) — ~1K pairs
  - [ ] Expand total dataset: ~5K existing + ~3K pose/occlusion = ~8K pairs
- [ ] Train face verification LoRA adapter via Unsloth on Kaggle T4 (base: `unsloth/gemma-4-E2B-it`)

### Embedding model upgrade
- [ ] **[BE]** Upgrade InsightFace model: `buffalo_sc` (MobileFaceNet) → `buffalo_l` (ResNet100) for better pose tolerance
- [ ] **[BE]** Re-run face eval (`scripts/eval_faces.py`) with `buffalo_l` and compare accuracy
- [ ] **[BE]** Encourage multiple reference photos per person in caregiver UX (different angles)

### Training infrastructure (per-adapter Kaggle notebooks)
> Why not local: Unsloth is CUDA-only (Triton, bitsandbytes). Unsloth's own MLX training support is "coming soon" as of April 2026. Community `mlx-tune` is unofficial, risky for hackathon timeline. Kaggle T4 x1 (16 GB) runs E2B VLM LoRA comfortably via stock Unsloth.
- [x] `scripts/finetune/kaggle_face_verify.ipynb` — Kaggle notebook, Unsloth's official Gemma 4 E2B Vision pattern (`FastVisionModel`, `UnslothVisionDataCollator`, `finetune_vision_layers=True`, `r=32`)
- [x] `scripts/finetune/KAGGLE_UPLOAD.md` — dataset staging + upload steps, hardware matrix, run expectations
- [ ] `scripts/finetune/kaggle_care_dialogue.ipynb` — (deferred to after Adapter 2 lands)
- [x] `scripts/finetune/export.py` — export adapter to Ollama/GGUF format + Ollama Modelfile (dialogue only; face verify adapter export happens inside the Kaggle notebook)
- [ ] Test both adapters, document results and limitations

## Phase 5: Patient Demo App
> Web-first for hackathon demo. Flutter stretch goal. FE-heavy — runs in parallel with Phase 4 ML work.
- [ ] **[FE]** Patient web UI (React) — camera capture → photo upload → person profile + memories
- [ ] **[FE]** Dementia-friendly design — 48px+ touch targets, 4.5:1 contrast, sans-serif, linear nav
- [ ] **[FE]** Calls FastAPI `/api/v1/identify` and `/api/v1/chat/stream` (streaming SSE) — endpoints already exist
- [ ] **[BE]** Seed demo data — example family with photos across ages, memories, reminders

## Phase 6: Caregiver Dashboard (Starlette-Admin) — [BE]
> Starlette-Admin mounted on FastAPI, SQLite for admin users/auth. Server-rendered admin UI — no React work here. Independent of Phase 5 FE work.
- [ ] Caregiver portal routes — add people, upload photos, record memories, set med schedules
- [ ] Starlette-Admin setup with SQLite auth (users, roles, sessions)
- [ ] CRUD views: People, Photos, Memories, Med Schedules, Reminders
- [ ] File upload for photos through admin panel

## Phase 7: Offline / Flutter (stretch — qualifies for LiteRT $10K track) — [Mobile]
> Kuzu exports a `.zekra` JSON pack. Flutter loads it locally. No server, no internet.
- [ ] **[Mobile]** Flutter project setup (`flutter/`) — `flutter_gemma`, `onnxruntime`, `camera`, `http`
- [ ] **[Mobile]** ArcFace ONNX on-device via `onnxruntime` Flutter package
- [ ] **[BE]** Pack exporter — Python script: Kuzu → encrypted `.zekra` JSON
- [ ] **[Mobile]** `flutter_gemma` (Gemma 4 E2B via LiteRT) replaces Ollama — always on-device
- [ ] **[Mobile]** Simple Dart agent loop — tool calling parser (~100 lines), replaces LangGraph

## Phase 8: Voice Output — Familiar-Voice TTS (Google Chirp 3)
> Narratives spoken aloud in a caregiver/family member's cloned voice. Research-backed: familiar voices work even in advanced dementia.
- [ ] **[BE]** Request Chirp 3 Instant Custom Voice allow-list access (Google Cloud)
- [ ] **[BE+FE]** Caregiver voice recording flow — 10-sec clip + consent statement in dashboard
- [ ] **[BE]** Chirp 3 integration — voice cloning key generation + storage in `.zekra` pack
- [ ] **[BE+FE]** Patient app: Gemma narrative → Chirp 3 TTS → audio playback in cloned voice
- [ ] **[Mobile]** Offline fallback: Android built-in Google TTS (generic voice)
- [ ] **[BE+FE]** Daily push notification — gentle prompt to open app ("Good morning! Would you like to see who's visiting today?")

## Phase 9: Stretch — Wearable (if time permits) — [Mobile]
- [ ] **[Mobile]** Flutter wearable target — Android-based smart glasses or BLE companion device
- [ ] **[Mobile]** Bluetooth camera → phone inference flow
- [ ] Note: LiteRT track and Cactus track are mutually exclusive — pick one at submission

## Phase 10: Submission (deadline: May 18, 2026)
- [ ] **[BE+FE]** Record 3-min demo video (YouTube)
- [ ] **[BE+FE]** Write Kaggle writeup (max 1,500 words)
- [ ] **[BE+FE]** Deploy live demo (publicly accessible, no login)
- [ ] **[FE]** Media gallery + cover image
- [ ] **[BE+FE]** Submit
