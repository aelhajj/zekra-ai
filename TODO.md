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

## Phase 1: Core Infrastructure
- [ ] Rewrite graph schema for Zekra domain (Person, Photo, Memory, Event, Reminder)
- [ ] Rewrite domain models (Pydantic)
- [ ] Build graph builder for person profiles (JSONL → KGLite)
- [x] Create system prompt for Zekra agent ("warm sharing" tone, never "do you remember?")
- [ ] Implement output validation layer (banned phrase detection, confidence tier enforcement)
- [ ] Rewrite agent tools (find person, get memories, manage reminders)
- [ ] Update API routes (photo upload, person CRUD, memory CRUD)

## Phase 2: Face Matching Pipeline
- [ ] Vision module — face detection + alignment (MediaPipe)
- [ ] Face embedding — InsightFace ArcFace MobileFaceNet (Python: `insightface`, Browser: `onnxruntime-web`)
- [ ] Store face embeddings in KGLite vector search
- [ ] Photo upload → embed → vector search → top candidates
- [ ] Gemma 4 reasoning — takes photo + candidates + KG context → warm narrative
- [ ] Confidence handling — graceful fallback when no match or low confidence

## Phase 3: Memory Layer & Reminders
- [ ] Implement daily notes (keys, medication, etc.)
- [ ] Implement appointment reminders tied to person profiles
- [ ] Implement memory timeline (shared activities, events across time)
- [ ] Caregiver portal — add people, upload photos at various ages, record memories

## Phase 4: Frontend
- [ ] Patient UI — camera/upload → person profile + memories (large, accessible, warm)
- [ ] Caregiver UI — KG management (add people, photos, memories, reminders)
- [ ] Dementia-friendly design — 48px+ touch targets, 4.5:1 contrast, sans-serif, linear nav
- [ ] PWA setup for offline mode

## Phase 5: Offline PWA Runtime
- [ ] MediaPipe Gemma 4 E2B inference (WebGPU)
- [ ] onnxruntime-web face embedding pipeline
- [ ] Kuzu-WASM graph DB (import from KGLite CSV export)
- [ ] Vanilla JS agent loop (tool calling parser)
- [ ] Service Worker for offline caching (model + data pack)

## Phase 6: Fine-tuning & Polish
- [ ] Fine-tune Gemma 4 via Unsloth — care-appropriate narratives, Arabic/multilingual, tool calling
- [ ] Test cross-age face matching accuracy, document limitations
- [ ] Seed demo data — example family with photos across ages, memories, reminders

## Phase 7: Submission (deadline: May 18, 2026)
- [ ] Record 3-min demo video (YouTube)
- [ ] Write Kaggle writeup (max 1,500 words)
- [ ] Deploy live demo (publicly accessible, no login)
- [ ] Media gallery + cover image
- [ ] Submit
