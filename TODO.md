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
- [x] `tests/test_vision.py` — 14 tests: embedder (path, bytes, batch, determinism), search_by_vector, get_candidate_context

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
- [ ] Caregiver portal routes — add people, upload photos, record memories, set med schedules

## Phase 4: Caregiver Dashboard (React frontend)
- [ ] Caregiver UI — KG management (add people, photos, memories, reminders)
- [ ] Dementia-friendly design guidelines applied to caregiver views too

## Phase 5: Flutter Patient App — Hub Mode (online first)
> Flutter calls FastAPI over local WiFi. KGLite stays on server. Full pipeline, no offline complexity yet.
- [ ] Flutter project setup (`flutter/`) — dependencies: `flutter_gemma`, `onnxruntime`, `camera`, `http`
- [ ] Patient UI — camera capture → photo upload → person profile + memories (large, accessible, warm)
- [ ] Dementia-friendly design — 48px+ touch targets, 4.5:1 contrast, sans-serif, linear nav
- [ ] ArcFace ONNX on-device via `onnxruntime` Flutter package
- [ ] Calls FastAPI `/api/v1/photo/upload` and `/api/v1/chat` (streaming SSE)

## Phase 6: Flutter Patient App — Offline Mode (qualifies for LiteRT $10K track)
> KGLite exports a `.zekra` JSON pack. Flutter loads it locally. No server, no internet.
- [ ] Pack exporter — Python script: KGLite → encrypted `.zekra` JSON (persons, memories, embeddings, reminders)
- [ ] Flutter loads `.zekra` pack on startup → in-memory cosine similarity for face search (top 3)
- [ ] `flutter_gemma` (Gemma 4 E2B via LiteRT) replaces Ollama — always on-device
- [ ] Simple Dart agent loop — tool calling parser (~100 lines), replaces LangGraph
- [ ] Transfer flow — QR code / AirDrop / USB to load pack onto patient device
- [ ] Service Worker / app-level offline caching (model + pack downloaded once on WiFi)

## Phase 7: Fine-tuning & Polish
- [ ] Download + prepare training data:
  - [ ] Empathetic Dialogues 25K (Kaggle) — base warmth/empathy tone
  - [ ] Therapist-Patient Conversation Dataset (Kaggle) — patient, non-judgmental style
  - [ ] CACD + LAG + FG-NET — cross-age face pairs for visual verification
- [ ] Generate synthetic Zekra care dialogues using Gemini (seeded with system prompt + clinical guidelines + KG scenarios)
- [ ] Triple LLM-as-judge quality filter (clinical safety, warmth, factual grounding)
- [ ] Fine-tune Gemma 4 via Unsloth (qualifies for Unsloth $10K track):
  - [ ] Care dialogue — warm tone, banned phrase avoidance, emotional safety
  - [ ] Face verification — "are these the same person across ages?" visual QA
  - [ ] Arabic/multilingual care responses
- [ ] Test cross-age face matching accuracy, document limitations
- [ ] Seed demo data — example family with photos across ages, memories, reminders

## Phase 8: Stretch — Wearable (if time permits)
- [ ] Flutter wearable target — Android-based smart glasses or BLE companion device
- [ ] Bluetooth camera → phone inference flow
- [ ] Note: LiteRT track and Cactus track are mutually exclusive — pick one at submission

## Phase 9: Submission (deadline: May 18, 2026)
- [ ] Record 3-min demo video (YouTube)
- [ ] Write Kaggle writeup (max 1,500 words)
- [ ] Deploy live demo (publicly accessible, no login)
- [ ] Media gallery + cover image
- [ ] Submit
