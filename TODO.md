# TODO — Zekra

> **Parallelization legend** — tags on unfinished items mark who can pick them up:
> - **[BE]** backend (Python, FastAPI, graph, vision, pipelines)
> - **[FE]** frontend (React, Vite, components, UI)
> - **[ML]** fine-tuning / data work (Unsloth, LoRA, dataset prep)
> - **[Mobile]** Flutter / on-device
> - **[BE+FE]** needs coordination — typically an API contract freeze first
>
> Rule of thumb: FE can start any [FE] item against a mocked `lib/api.ts` as soon as the endpoint shape is agreed — no need to wait for BE implementation. Coordinate on schema in `backend/models/` + endpoint shapes before parallel work kicks off.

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

### Local LLM setup (prerequisite — unblocks e2e test) — [BE]
- [ ] Pull Gemma 4 E2B via Ollama (`ollama pull gemma4:e2b`) — verify the tag exists on Ollama registry first
- [ ] Document `ollama serve` as a prerequisite for running the backend
- [ ] Smoke-test: backend chat endpoint works against local Ollama

### Schema refactor — FaceDetection + Cluster nodes — [BE]
> Blocks FE cluster review UI: FE can build against the API contract (see `API endpoints` below) with mocked responses, but cannot smoke-test until schema lands.
- [ ] Add `FaceDetection` Pydantic model `{id, photo_id, bbox, det_score, age_era, thumbnail_path}`
- [ ] Add `FaceDetection` node table to `graph/schema.py` with `FLOAT[512]` embedding and `FLOAT[4]` bbox — requires a small special case in `_TYPE_MAP` / `NodeTable.ddl()` so bbox isn't serialized as a JSON string like other `list[float]` fields
- [ ] Move HNSW vector index from `Photo` → `FaceDetection` (one-time drop+recreate during migration; index persists normally afterward — data dir is gitignored, rebuild cost is seconds on our scale)
- [ ] Drop `person_id` and `age_era` from `Photo` model — `Photo` becomes a raw-image node (file_path, label, date_taken, EXIF metadata only). `age_era` moves to `FaceDetection` because in group photos people can be at different life stages
- [ ] Add `HAS_FACE` rel (`Photo` → `FaceDetection`) and `OF_PERSON` rel (`FaceDetection` → `Person`)
- [ ] Add `Cluster` Pydantic model `{id, created_at, date_range_start, date_range_end, representative_face_ids, status}` where `status` ∈ {unlabeled, labeled}
- [ ] Add `Cluster` node table and `IN_CLUSTER` rel (`FaceDetection` → `Cluster`)
- [ ] **Search-time filter for `identify_person`**: HNSW query over `FaceDetection` must resolve via `OF_PERSON` — unlabeled faces in the vector index must not surface as identification matches (post-filter in the Cypher query)
- [ ] Update `graph_builder.py` to produce `FaceDetection` nodes from JSONL
- [ ] Update `vision/search.py` — `search_by_vector()` queries `FaceDetection`, resolves via `OF_PERSON`, filters out unlabeled
- [ ] Update `pipelines/ingest.py` persist step for new schema
- [ ] Update agent tools that query `Photo` (`get_person_profile`, `identify_person`)
- [ ] Update tests (`test_graph.py`, `test_vision.py` fixtures) + new `tests/test_clustering.py` covering over-split behavior, co-occurrence filter correctness, merge ranking, and Cluster lifecycle (create → merge → label → delete)
- [ ] Adapt guardrail tests (`test_guardrails.py`) for new schema — tool result sanitization still scrubs correctly when `Photo` no longer carries `person_id`

### Vision: multi-face detection + EXIF — [BE]
- [ ] `FaceEmbedder.detect_all()` — return all faces with bbox, det_score, embedding (not just largest)
- [ ] `vision/exif.py` — extract `date_taken`, GPS from Pillow `_getexif()` (pre-fill metadata)
- [ ] Save cropped face thumbnails to disk for cluster preview UI

### Clustering — two-stage design — [BE]
> Over-split first with tight DBSCAN, then suggest merges using non-image signals. Avoids the "sister merge" failure mode by using co-occurrence as a hard constraint.

#### Stage 1 — tight DBSCAN (over-split intentionally)
- [ ] Add `scikit-learn` to deps
- [ ] `vision/clustering.py` — DBSCAN on **L2-normalized** embeddings (cosine metric, `eps=0.30`, `min_samples=2`); InsightFace embeddings are not normalized by default
- [ ] Err toward over-splitting: cross-age photos of same person may land in different clusters (fixed in stage 2)
- [ ] `pick_representatives()` — N faces closest to cluster centroid for preview
- [ ] Persist DBSCAN output as `Cluster` nodes with `IN_CLUSTER` edges from each `FaceDetection`; `date_range` computed from member faces' photo dates

#### Stage 2 — merge suggestions with non-image signals
- [ ] Co-occurrence as hard constraint: **any two clusters with faces in the same Photo cannot merge** (one group photo proves they're different people — solves sister ambiguity)
- [ ] Concrete merge scoring formula (starting point, calibrate on FG-NET cross-age pairs):
  - Hard filter: reject pair entirely if co-occurrence detected
  - Base score: `cosine_sim(centroid_A, centroid_B)`, must be ≥ 0.45 to surface
  - Temporal bonus: +0.15 if date ranges non-overlapping with ≥ 2yr gap (else 0)
  - Final rank: `base + bonus`, return top 10 pairs for caregiver review
- [ ] `propose_merges()` — enumerate cluster pairs, apply filter, rank by formula above
- [ ] Return type carries face thumbnail pairs so Phase 4 Adapter 2 (VLM verification) is a bolt-on, not a refactor
- [ ] Re-cluster strategy: on `POST /faces/cluster`, delete all `Cluster` nodes with `status=unlabeled` and rerun DBSCAN over all `FaceDetection`s not linked via `OF_PERSON`. Labeled clusters (if kept) and assigned faces are untouched. Cluster IDs are ephemeral between runs — frontend treats them as session-scoped.

### API endpoints — [BE] (contract freeze first, then FE unblocks)
> **FE can start Batch Onboarding page as soon as request/response shapes are agreed.** Lock the JSON shape in `lib/api.ts` first, BE implements against it. Put draft Pydantic schemas in `backend/api/routes/` as a contract even before the endpoints work.
- [ ] `POST /photos/batch` — multi-file upload → detect all faces → store `Photo` + `FaceDetection` nodes
- [ ] `POST /faces/cluster` — drop existing unlabeled `Cluster` nodes, tight DBSCAN on unassigned detections, persist new `Cluster` nodes + `IN_CLUSTER` edges → return cluster previews with sample crops
- [ ] `GET /clusters/merge-suggestions` — returns ranked merge candidates with score breakdown + reason ("same time period", "no co-occurrence", cosine sim, temporal bonus)
- [ ] `POST /clusters/{cluster_id}/merge` — body: `{target_cluster_id}`; rewrites `IN_CLUSTER` edges from source to target, recomputes `date_range` and `representative_face_ids` on target, deletes source cluster
- [ ] `POST /clusters/{cluster_id}/label` — body: `{name, relationship, ...}`; creates `Person`, adds `OF_PERSON` edges from all member `FaceDetection`s to the new `Person`, marks cluster `status=labeled` (or deletes it — decide during impl)
- [ ] `GET /faces/unclustered` — faces classified as noise (one-off appearances)
- [ ] `GET /clusters/{cluster_id}/faces` — full face list for a cluster
- [ ] `DELETE /clusters/{cluster_id}/faces/{face_id}` — remove a misclustered face back to noise pool (recovery for DBSCAN false-merges of strangers into family clusters); drops the `IN_CLUSTER` edge, recomputes cluster stats

### Frontend: batch onboarding page — [FE]
> Unblocked as soon as the API contract above is frozen. Build against mocked responses in `lib/api.ts`; swap to real endpoints once BE ships them.
- [ ] Add page routing to `App.tsx` (state-based toggle, no react-router needed)
- [ ] Header nav: "Chat" / "Setup" buttons
- [ ] `BatchUpload.tsx` — drag-drop multi-file upload, progress bar
- [ ] `Clusters.tsx` — grid of cluster cards (3 sample crops each, name + relationship inputs)
- [ ] `lib/api.ts` — typed fetch wrappers for new endpoints

### End-to-end validation — [BE+FE]
- [ ] **[BE]** Tune DBSCAN `eps` on 29 personal photos + FG-NET cross-age pairs as sanity check
- [ ] **[BE]** Verify group photos yield multiple face detections
- [ ] **[BE]** Verify cross-age clustering (2012 vs 2025 photos of same person)
- [ ] **[BE]** **Re-run `scripts/eval_faces.py` under new schema** — confirm no regression from the 70% top-1 baseline after FaceDetection split
- [ ] **[BE+FE]** Test agent `/chat` with populated KG on real family (full stack smoke)
- [ ] **[BE]** Update `docs/decisions.md` with: (a) Photo/FaceDetection split rationale, (b) Cluster node vs `cluster_id` column (graph-native merge, date_range + representatives have a home on the node), (c) co-occurrence-as-hard-constraint for merge, (d) merge scoring formula + starting thresholds, (e) bbox as `FLOAT[4]` not JSON string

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
