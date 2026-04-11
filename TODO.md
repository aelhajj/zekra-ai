# TODO — Zekra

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

## Phase 2.5: Group photo support + batch onboarding (blocks e2e test)
> Breaks the "1 photo = 1 person" assumption. Adds face clustering for caregiver bootstrap flow: dump a folder → label clusters → KG populated.

### Schema refactor — FaceDetection node
- [ ] Add `FaceDetection` Pydantic model `{id, photo_id, bbox, det_score}`
- [ ] Add `FaceDetection` node table to `graph/schema.py` with `FLOAT[512]` embedding
- [ ] Move HNSW vector index from `Photo` → `FaceDetection`
- [ ] Drop `person_id` from `Photo` model; `Photo` becomes raw-image-only
- [ ] Add `HAS_FACE` rel (`Photo` → `FaceDetection`) and `OF_PERSON` rel (`FaceDetection` → `Person`)
- [ ] Update `graph_builder.py` to produce `FaceDetection` nodes from JSONL
- [ ] Update `vision/search.py` — `search_by_vector()` queries `FaceDetection`, resolves via `OF_PERSON`
- [ ] Update `pipelines/ingest.py` persist step for new schema
- [ ] Update agent tools that query `Photo` (`get_person_profile`, `identify_person`)
- [ ] Update tests (`test_graph.py`, `test_vision.py` fixtures)

### Vision: multi-face detection + EXIF
- [ ] `FaceEmbedder.detect_all()` — return all faces with bbox, det_score, embedding (not just largest)
- [ ] `vision/exif.py` — extract `date_taken`, GPS from Pillow `_getexif()` (pre-fill metadata)
- [ ] Save cropped face thumbnails to disk for cluster preview UI

### Clustering — two-stage design
> Over-split first with tight DBSCAN, then suggest merges using non-image signals. Avoids the "sister merge" failure mode by using co-occurrence as a hard constraint.

#### Stage 1 — tight DBSCAN (over-split intentionally)
- [ ] Add `scikit-learn` to deps
- [ ] `vision/clustering.py` — DBSCAN on normalized embeddings (cosine metric, `eps=0.30`, `min_samples=2`)
- [ ] Err toward over-splitting: cross-age photos of same person may land in different clusters (fixed in stage 2)
- [ ] `pick_representatives()` — N faces closest to cluster centroid for preview

#### Stage 2 — merge suggestions with non-image signals
- [ ] Co-occurrence as hard constraint: **any two clusters with faces in the same Photo cannot merge** (one group photo proves they're different people — solves sister ambiguity)
- [ ] Temporal signal: non-overlapping photo date ranges are evidence for "same person, different ages"
- [ ] Centroid distance scoring: closer clusters ranked higher as merge candidates
- [ ] `propose_merges()` — for each cluster pair, apply co-occurrence filter, then rank by combined score
- [ ] Future (Phase 4 Adapter 2): add VLM verification for borderline pairs — currently stubbed out

### API endpoints
- [ ] `POST /photos/batch` — multi-file upload → detect all faces → store `Photo` + `FaceDetection` nodes
- [ ] `POST /faces/cluster` — tight DBSCAN on unassigned detections → return cluster previews with sample crops
- [ ] `GET /clusters/merge-suggestions` — returns ranked merge candidates with confidence + reason ("same time period", "no co-occurrence", etc.)
- [ ] `POST /clusters/{cluster_id}/merge` — merge two clusters (caregiver confirms or triggers)
- [ ] `POST /clusters/{cluster_id}/label` — create `Person` + assign all faces in cluster
- [ ] `GET /faces/unclustered` — faces classified as noise (one-off appearances)
- [ ] `GET /clusters/{cluster_id}/faces` — full face list for a cluster

### Frontend: batch onboarding page
- [ ] Add page routing to `App.tsx` (state-based toggle, no react-router needed)
- [ ] Header nav: "Chat" / "Setup" buttons
- [ ] `BatchUpload.tsx` — drag-drop multi-file upload, progress bar
- [ ] `Clusters.tsx` — grid of cluster cards (3 sample crops each, name + relationship inputs)
- [ ] `lib/api.ts` — typed fetch wrappers for new endpoints

### Local LLM setup
- [ ] Pull Gemma 4 E2B via Ollama (`ollama pull gemma4:e2b`)
- [ ] Document `ollama serve` as a prerequisite for running the backend
- [ ] Smoke-test: backend chat endpoint works against local Ollama

### End-to-end validation
- [ ] Tune DBSCAN `eps` on 29 personal photos
- [ ] Verify group photos yield multiple face detections
- [ ] Verify cross-age clustering (2012 vs 2025 photos of same person)
- [ ] Test agent `/chat` with populated KG on real family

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

## Phase 4: Fine-tuning Gemma 4 (HIGH PRIORITY — core differentiator)
> Two LoRA adapters on one base model via Unsloth. Qualifies for Unsloth $10K track.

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
- [ ] Train face verification LoRA adapter via Unsloth

### Shared training infrastructure
- [x] `scripts/finetune/train.py` — unified Unsloth LoRA training script (configurable for either adapter)
- [x] `scripts/finetune/export.py` — export adapter to Ollama/GGUF format + Ollama Modelfile
- [ ] Test both adapters, document results and limitations

## Phase 5: Patient Demo App
> Web-first for hackathon demo. Flutter stretch goal.
- [ ] Patient web UI (React) — camera capture → photo upload → person profile + memories
- [ ] Dementia-friendly design — 48px+ touch targets, 4.5:1 contrast, sans-serif, linear nav
- [ ] Calls FastAPI `/api/v1/identify` and `/api/v1/chat/stream` (streaming SSE)
- [ ] Seed demo data — example family with photos across ages, memories, reminders

## Phase 6: Caregiver Dashboard (Starlette-Admin)
> Starlette-Admin mounted on FastAPI, SQLite for admin users/auth.
- [ ] Caregiver portal routes — add people, upload photos, record memories, set med schedules
- [ ] Starlette-Admin setup with SQLite auth (users, roles, sessions)
- [ ] CRUD views: People, Photos, Memories, Med Schedules, Reminders
- [ ] File upload for photos through admin panel

## Phase 7: Offline / Flutter (stretch — qualifies for LiteRT $10K track)
> Kuzu exports a `.zekra` JSON pack. Flutter loads it locally. No server, no internet.
- [ ] Flutter project setup (`flutter/`) — `flutter_gemma`, `onnxruntime`, `camera`, `http`
- [ ] ArcFace ONNX on-device via `onnxruntime` Flutter package
- [ ] Pack exporter — Python script: Kuzu → encrypted `.zekra` JSON
- [ ] `flutter_gemma` (Gemma 4 E2B via LiteRT) replaces Ollama — always on-device
- [ ] Simple Dart agent loop — tool calling parser (~100 lines), replaces LangGraph

## Phase 8: Voice Output — Familiar-Voice TTS (Google Chirp 3)
> Narratives spoken aloud in a caregiver/family member's cloned voice. Research-backed: familiar voices work even in advanced dementia.
- [ ] Request Chirp 3 Instant Custom Voice allow-list access (Google Cloud)
- [ ] Caregiver voice recording flow — 10-sec clip + consent statement in dashboard
- [ ] Chirp 3 integration — voice cloning key generation + storage in `.zekra` pack
- [ ] Patient app: Gemma narrative → Chirp 3 TTS → audio playback in cloned voice
- [ ] Offline fallback: Android built-in Google TTS (generic voice)
- [ ] Daily push notification — gentle prompt to open app ("Good morning! Would you like to see who's visiting today?")

## Phase 9: Stretch — Wearable (if time permits)
- [ ] Flutter wearable target — Android-based smart glasses or BLE companion device
- [ ] Bluetooth camera → phone inference flow
- [ ] Note: LiteRT track and Cactus track are mutually exclusive — pick one at submission

## Phase 10: Submission (deadline: May 18, 2026)
- [ ] Record 3-min demo video (YouTube)
- [ ] Write Kaggle writeup (max 1,500 words)
- [ ] Deploy live demo (publicly accessible, no login)
- [ ] Media gallery + cover image
- [ ] Submit
