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
> Breaks the "1 photo = 1 person" assumption. One LangGraph ingestion graph handles any batch size (1 to N photos), same code path. Face clustering is ephemeral graph state, never a KG entity. One mutation endpoint (`POST /ingest`) drives the entire flow: detect → match → auto-assign → cluster → interrupt for caregiver review → apply labels → discard unlabeled. No migration — delete `packs/` and re-seed.

### Local LLM setup (prerequisite) — [BE]
- [ ] Pull Gemma 4 E2B via Ollama (`ollama pull gemma4:e2b`) — verify the tag exists on Ollama registry first
- [ ] Document `ollama serve` as a prerequisite for running the backend
- [ ] Smoke-test: backend chat endpoint works against local Ollama

### Dependencies — [BE]
- [ ] Add `langgraph-checkpoint-sqlite` to `pyproject.toml` (SqliteSaver ships separately from langgraph)
- [ ] Add `scikit-learn` to `pyproject.toml` (DBSCAN)

### Schema rewrite — [BE]
> No migration path. `rm -rf packs/ && uv run python scripts/seed_demo.py && uv run python scripts/eval_faces.py` is the dev loop.

**Models (`backend/models/graph.py`):**
- [ ] Rewrite `Photo`: `{id, file_path, label, date_taken: date | None, uploaded_at: datetime}`. Drop `person_id`, `age_era`, and any embedding field. `uploaded_at` is server-set (distinct from EXIF `date_taken`).
- [ ] New `FaceDetection`: `{id, photo_id, detection_score: float, age_era: str | None, thumbnail_path: str}`. `embedding` and `bounding_box` live as schema extras, not model fields.
- [ ] **No `Cluster` model.** Clusters are ephemeral state inside the LangGraph run, not a persistent entity.

**Schema (`backend/graph/schema.py`):**
- [ ] Rewrite `PHOTO` `NodeTable` — no more `embedding` extra column
- [ ] New `FACE_DETECTION` `NodeTable` with `extra_columns={"embedding": "FLOAT[512]", "bounding_box": "FLOAT[4]"}` and `drop_fields=("photo_id",)` (embedding and bounding_box aren't on the Pydantic model, so only photo_id needs dropping)
- [ ] Delete `HAS_PHOTO` rel, add `HAS_FACE` (`Photo` → `FaceDetection`)
- [ ] Add `OF_PERSON` rel (`FaceDetection` → `Person`)
- [ ] Move HNSW index: `CREATE_VECTOR_INDEX('FaceDetection', 'face_embedding_index', 'embedding', metric := 'cosine')`

### Vision layer — [BE]
- [ ] `FaceEmbedder.detect_all(image) -> list[DetectedFace]` — return every face with bounding_box, detection_score, embedding (not just the largest)
- [ ] `backend/vision/exif.py` — `extract_metadata(path) -> {date_taken, gps?}` via Pillow `_getexif()`
- [ ] Save cropped face thumbnails to `data/thumbnails/{face_id}.jpg` at detect time (for caregiver review UI)
- [ ] Rewrite `backend/vision/search.py`:
  - [ ] `search_by_vector()` queries `FaceDetection` via `face_embedding_index`, resolves `OF_PERSON` → `Person`
  - [ ] `labeled_only: bool = True` parameter — unlabeled faces in the HNSW index must never surface as candidates
  - [ ] Separate thresholds as distinct constants: `CONFIDENCE_HIGH` / `CONFIDENCE_LOW` (patient `/identify` path) and `AUTO_ASSIGN_HIGH` (ingestion auto-assign — tighter, since it matches against the full labeled set rather than one profile photo per subject)

### Clustering — pure function — [BE]
> `backend/vision/clustering.py` — pure functions over in-memory dataclasses. No Kuzu queries. Called from the graph node, not from an API endpoint.

- [ ] `dbscan_with_co_occurrence(detections, eps=0.30)` — L2-normalize embeddings, DBSCAN with cosine metric and `min_samples=2`, co-occurrence mask so faces from the same `Photo` can never share a cluster, post-hoc promote noise points to singleton clusters so every detection lands in exactly one cluster
- [ ] `pick_representatives(cluster, n=3)` — N faces closest to the cluster centroid for preview thumbnails
- [ ] `propose_merges(clusters, min_cosine=0.45, temporal_bonus=0.15)` — enumerate cluster pairs, reject any pair with co-occurrence as hard filter, score remaining pairs by `cosine_sim(centroid_A, centroid_B) + temporal_bonus` (bonus applied when date ranges non-overlapping with ≥2yr gap), return top 10
- [ ] Return types carry face thumbnail paths so Phase 4 Adapter 2 (VLM verification) is a bolt-on, not a refactor

### LangGraph ingestion pipeline — [BE]
> Rewrite of `backend/pipelines/ingest.py` as the graph described below. Each KG-writing step is its own node so LangGraph checkpoints it and does not re-run it on resume (node re-run on resume is a real gotcha — see `reference_langgraph_patterns`).

**State (`IngestState` TypedDict):**
- [ ] Fields: `photos_in`, `photo_ids`, `detections`, `matches`, `auto_assigned`, `clusters`, `merge_hints`, `labels`. All JSON-serializable (no numpy arrays — convert embeddings to `list[float]` before they enter state)
- [ ] `matches` shape: `dict[face_id, list[Candidate]]` — top-k (default k=3) candidates per face sorted desc by score, so `await_review` can surface suggestions for mid-confidence clusters

**Nodes (small, single-responsibility):**
- [ ] `ingest` — save files, set `uploaded_at`, create `Photo` nodes, populate `state["photo_ids"]`
- [ ] `detect` — multi-face detection + EXIF, create `FaceDetection` nodes with thumbnails, populate `state["detections"]`; if a photo yields zero faces, delete the `Photo` + file (this node is already side-effectful, owning its own cleanup keeps responsibilities local)
- [ ] `match` — HNSW search per face against labeled KG (`labeled_only=True`, `top_k=3`), populate `state["matches"][face_id]` with the ranked candidate list (each entry: `{person_id, person_name, score}`)
- [ ] `auto_assign` — for each face whose top-1 candidate scores above `AUTO_ASSIGN_HIGH`, write `OF_PERSON` edge (use `MERGE` for idempotency), add face_id to `state["auto_assigned"]`
- [ ] `group` — compute `pending = [d for d in state["detections"] if d.face_id not in state["auto_assigned"]]`, call `dbscan_with_co_occurrence(pending)`, populate `state["clusters"]`. **Reads from state, not from the KG** — this is what scopes the run to the current batch and keeps unrelated paused sessions invisible
- [ ] `suggest` — call `propose_merges(state["clusters"])`, populate `state["merge_hints"]`
- [ ] `route_after_suggest` — conditional edge: if `len(state["clusters"]) == 0`, go straight to END; otherwise → `await_review`
- [ ] `await_review` — **pure read, no side effects**: aggregate per-cluster suggestions from `state["matches"]` (for each cluster, collect candidates across its faces, dedupe by `person_id` keeping max score, drop anything below `CONFIDENCE_LOW`, keep top 3), then call `interrupt({clusters: [{id, face_ids, thumbnails, suggested_persons: [{person_id, person_name, score}, ...]}], merge_hints: [...]})`. The resume payload (`Command(resume={"labels": [...]})`) becomes `state["labels"]`. Never wrap `interrupt()` in `try/except`
- [ ] `apply_labels` — iterate `state["labels"]`, `MERGE (f)-[:OF_PERSON]->(p)` for each face in the labeled clusters, create new `Person` nodes where the payload carries `{new: {...}}`. Idempotent — resume-safe
- [ ] `discard_unlabeled` — compute `to_discard = [c for c in state["clusters"] if c.id not in labeled_ids]`, `DETACH DELETE` those `FaceDetection` nodes, prune any `Photo` that lost all its faces, `unlink(missing_ok=True)` on file paths. Idempotent

**Compile:**
- [ ] `backend/llm/checkpointer.py` — factory that returns a `SqliteSaver` at `packs/checkpoints.sqlite`; exposes a helper to list paused threads by walking the saver's backing table (verify the exact table/column names at implementation time — see `reference_langgraph_patterns` memory for the pattern)
- [ ] `backend/pipelines/ingest.py` exports `get_ingest_graph()` — compiles the `StateGraph` with the checkpointer, caches the compiled graph (it's expensive to rebuild)

### API — [BE]
> Three endpoints total. Only `POST /ingest` mutates; the other two are reads.

- [ ] `POST /api/v1/ingest` — body: `{photos: [files], thread_id?, resume_with?}`. If `thread_id` present → resume via `Command(resume=resume_with)`; otherwise → start a new run with a fresh thread_id. Response: `{thread_id, status: "interrupted" | "done", interrupt_payload?, state}` where `status` is derived from `state.tasks and any(t.interrupts for t in state.tasks)`
- [ ] `GET /api/v1/ingest/sessions` — read over the checkpointer backing store: list thread_ids whose latest checkpoint has pending interrupts, with `{thread_id, created_at, num_photos, num_pending, preview_thumbnails}`. Frontend uses this to let the caregiver resume a session they forgot about
- [ ] `POST /api/v1/identify` — patient flow, update `search_by_vector` call site to match new signature, otherwise unchanged
- [ ] Delete `backend/api/v1/photos.py` — single-photo upload is subsumed by `/ingest` (a batch of 1 is a batch)
- [ ] Delete the old `backend/pipelines/ingest.py` body (keep the file, full rewrite)
- [ ] **No discard/abandon endpoint.** Abandoning a session is `POST /ingest` with `resume_with={"labels": []}` — `discard_unlabeled` drops every face. Same code path as partial labeling

### Agent tool updates — [BE]
- [ ] `backend/agent/tools.py:get_person_profile` — old query traversed `HAS_PHOTO->Photo` and read `age_era`, `date_taken`; rewrite either as a two-hop traversal `Person <-[:OF_PERSON]- FaceDetection -[:HAS_FACE]- Photo` or (preferred) drop photo metadata from the profile output entirely and let `identify_person` be the only vision-touching agent tool
- [ ] `backend/agent/tools.py:identify_person` — update to use the new `search_by_vector` signature; behavior unchanged from patient perspective

### Seed + eval rewrite — [BE]
- [ ] Rewrite `scripts/seed_demo.py` — emit `Photo` + `FaceDetection` + `OF_PERSON` under the new schema; keep the same FG-NET family mapping
- [ ] Rewrite `scripts/eval_faces.py` — evaluate against the new schema; target remains ≥70% top-1, 0 FP on held-out FG-NET cross-age pairs

### Tests — [BE]
- [ ] Rewrite `tests/test_graph.py` fixtures for the new schema (Photo without `person_id`, FaceDetection, HAS_FACE, OF_PERSON)
- [ ] Rewrite `tests/test_vision.py` — `search_by_vector` against FaceDetection, `labeled_only` flag behavior, `AUTO_ASSIGN_HIGH` vs `CONFIDENCE_HIGH` separation
- [ ] New `tests/test_clustering.py` — pure tests on `dbscan_with_co_occurrence` and `propose_merges` (no Kuzu): over-split behavior, co-occurrence mask correctness, singleton promotion, merge ranking
- [ ] New `tests/test_ingest_graph.py` — drive the compiled graph end-to-end with `InMemorySaver`:
  - [ ] 1 photo / empty graph (interrupt → label → END)
  - [ ] 1 photo / populated graph / confident match (no interrupt, straight to END)
  - [ ] 1 photo / populated graph / no match (interrupt → label → END)
  - [ ] Batch / mixed confidence (partial auto-assign + partial cluster-and-label + partial discard in one resume)
  - [ ] Resume after interrupt: reinvoke with `Command(resume=...)`, verify correct continuation
  - [ ] Idempotency: force `apply_labels` and `discard_unlabeled` to re-run, verify no duplicate `OF_PERSON` edges and no errors on already-deleted faces/files
- [ ] Fix the stale TODO reference to `tests/test_guardrails.py` — the actual file is `tests/test_validation.py`; verify sanitization still works under the new schema

### Frontend — [FE]
> Starts once BE `/ingest` endpoint is stable. All mutations flow through one endpoint; all validation is client-side before submit.

- [ ] Page routing in `App.tsx` (state-based toggle)
- [ ] Header nav: "Chat" / "Setup"
- [ ] `BatchUpload.tsx` — drag-drop multi-file upload (size 1 to N), POST to `/ingest`, capture returned `thread_id`
- [ ] `Review.tsx` — renders the interrupted state: cluster cards with thumbnails, label inputs (existing Person autocomplete OR new-person mini-form), merge hint suggestions
- [ ] **Local validation before submit:** diff the label draft against `state.clusters`; if any are unlabeled, modal "X of Y faces unlabeled and will be permanently deleted — continue?"; on confirm, POST to `/ingest` with `{thread_id, resume_with: {labels}}`; the backend's `discard_unlabeled` handles the rest
- [ ] `Sessions.tsx` — lists paused threads from `GET /ingest/sessions`, clicking one resumes into `Review.tsx`
- [ ] `lib/api.ts` — typed wrappers for `/ingest`, `/ingest/sessions`, `/identify`

### Acceptance gate — [BE]
- [ ] `rm -rf packs/ && uv run python scripts/seed_demo.py` runs clean
- [ ] `uv run python scripts/eval_faces.py` reports ≥70% top-1, 0 FP on FG-NET
- [ ] All ingest graph scenarios pass (`test_ingest_graph.py`)
- [ ] Manual smoke: 1 photo / batch / resume / partial-label-with-discard flows all work end-to-end through `POST /ingest`

### Docs — [BE]
- [ ] Update `docs/decisions.md` with:
  - Photo / FaceDetection split rationale
  - LangGraph as source of truth for workflow state — no `Cluster` node, no `status` fields, clusters live in the graph checkpoint
  - One-graph / one-state-per-run principle; batch size is data, not architecture
  - Co-occurrence as a hard constraint inside DBSCAN (not a stage-2 merge filter)
  - Noise promotion to singleton clusters (rationale over `min_samples=1`)
  - `labeled_only=True` on every vector search; stranded faces from paused sessions must not surface as candidates
  - `AUTO_ASSIGN_HIGH` vs `CONFIDENCE_HIGH` threshold separation
  - bounding_box as `FLOAT[4]` not JSON string
  - Discard-via-absence in resume payload (no separate abandon endpoint)
  - SqliteSaver checkpointer location and why one graph beats endpoint splitting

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
