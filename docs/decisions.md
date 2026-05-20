# Architecture Decision Log

Decisions made during development, with reasoning. Used as source material for the Kaggle writeup.

> **Historical note.** Early entries reference a Python/FastAPI/LangGraph backend and a React frontend (`backend/`, `frontend/`). Both were removed once the project consolidated onto an on-device Flutter app — the equivalent logic now lives in [`flutter/lib/agent/`](../flutter/lib/agent/), [`flutter/lib/vision/`](../flutter/lib/vision/), and [`flutter/lib/data/`](../flutter/lib/data/). Links to those deleted paths are kept verbatim so the chronology stays honest; they will 404.

## 2026-04-03: Original Technology Choices

### Why Graph RAG over pure RAG?
Alzheimer's care data is inherently relational: people → photos (across ages) → shared memories → events → other people. A vector-only approach retrieves relevant text but misses the structural relationships. Graph RAG lets us answer "who is this person and what do we share?" by traversing the graph.

### Why KGLite over Kuzu / Neo4j?
- **Kuzu**: Acquired by Apple Oct 2025, repo archived. Excellent tech but frozen at v0.11.3. Vector extension was flaky in testing.
- **Neo4j**: Client-server architecture, JVM dependency, overkill for an embedded use case. 
- **KGLite**: Embedded (in-process), Cypher support, native vector search, `.kgl` file persistence (perfect for country packs), actively maintained, tested on legal knowledge graphs. MIT licensed, Rust core.

### Why LangGraph over Haystack?
Haystack excels at pipeline ingestion (extract → process → output). Our app needs an agentic loop — Gemma decides which tools to call based on the query, reasons about results, calls more tools. LangGraph handles this natively.

### Why Ollama?
- Qualifies for the Ollama special track ($10K)
- Clean REST API — web app calls localhost
- One command setup: `ollama run gemma4:e2b`
- Uses llama.cpp under the hood — proven inference

### Why Gemma 4 E2B specifically?
- 2.3B active params, <1.5GB RAM — fits on cheap devices via LiteRT
- Native function calling — trained in, not prompt-hacked
- Multimodal: vision (document photos) + audio (speech input)
- 140+ languages, 128K context
- Apache 2.0 license

### How E2B fits in 1.5GB — Per-Layer Embeddings (PLE)
E2B has 5.1B total params but only 2.3B are "active" during inference. The trick is Per-Layer Embeddings (PLE) — a parallel, lower-dimensional conditioning pathway that gives each decoder layer token-specific info without bloating the main residual stream. Combined with Shared KV Cache (reusing K-V projections across layers) and int4 quantization, LiteRT-LM can memory-map PLE embeddings per-layer so the full 5.1B never loads into RAM at once.

Multimodal caveat: for image/audio inputs, PLE falls back to neutral signals (pad token ID) since soft tokens have no real token IDs. Document photo features may be slightly less optimized through the PLE pathway.

Source: https://huggingface.co/blog/gemma4#per-layer-embeddings-ple

### Gemma 4 E2B capabilities confirmed (from HF blog)
- **Audio input works on E2B** — speech-to-text, audio QA. Refugees could speak their question. Trained on speech only, not music/non-speech sounds.
- **Document photo reading** — OCR/document understanding works. OmniDocBench: 0.290 edit distance. MMMU Pro: 44.2%.
- **Long context degrades** — 128K supported but only 19.1% on needle-in-haystack. Our 8K token trimming in the agent loop is correct. Don't stuff full graph context.
- **Multilingual** — 67.4% on MMMLU. Need to test specifically with Arabic, Farsi, Pashto, Tigrinya.
- **Function calling format** — two formats in the wild: `call:func{param:value}` (simple) and `<|tool_call>call:func{param:<|"|>value<|"|>}<tool_call|>` (special tokens). Our parser handles both.
- **Fine-tuning via Unsloth** — UI-based, one command: `unsloth studio`. Supports E2B directly.
- **Alternative runtimes**: llama.cpp GGUF (`ggml-org/gemma-4-E2B-it-GGUF`), ONNX for transformers.js (`onnx-community/gemma-4-E2B-it-ONNX`), MLX for Apple Silicon.

Source: https://huggingface.co/blog/gemma4

### Why offline-first?
Alzheimer's patients often live in care facilities or homes with unreliable internet. The app must work without connectivity. Also critical for privacy — patient photos and medical data should stay local, not sent to cloud APIs.

## 2026-04-04: Mobile & Offline Architecture

### Two deployment modes: Hub + Offline PWA

After extensive research into on-device inference options, we settled on two clean deployment modes:

**Hub mode (Python backend):**
- One device runs Ollama + FastAPI + LangGraph + KGLite
- Other devices connect via browser over local WiFi — no internet required
- Works on ANY phone/tablet with a browser
- Target scenario: care facility, family home

**Offline mode (new TypeScript runtime, PWA):**
- Progressive Web App runs entirely in the browser
- Google's MediaPipe (`@mediapipe/tasks-genai`) runs Gemma 4 E2B via WebGPU
- Vanilla JS/TS agent loop — no LangGraph, no LangChain
- Kuzu-WASM (`@kuzu/kuzu-wasm`) for in-browser graph DB — real Cypher queries, multi-hop traversals
- User downloads model + data pack once on WiFi, then fully offline
- Requires Android 12+ (Chrome) or iPhone 12+ (iOS 26 with WebGPU)

### Why MediaPipe over WebLLM?
- MediaPipe is Google's own framework — matters for a Google-sponsored hackathon
- `@mediapipe/tasks-genai` is the official web path for LiteRT-LM models
- Gemma 4 E2B web model (`gemma-4-E2B-it-web.task`) is published and ready
- WebLLM (MLC) works but is a third-party project

### Why no built-in function calling API in browser?
MediaPipe's web JS API only exposes `generateResponse(prompt) → string`. No built-in function calling helper. But Gemma 4 has **native function calling** — it's trained to output function call JSON. We parse it manually in JS and execute tools. This is a ~100-line agent loop, not a limitation.

LiteRT-LM's native Kotlin/C++/Python SDKs DO have built-in tool use APIs. The web JS path just lacks the convenience wrapper.

### Why not LangGraph.js for the offline runtime?
- LangGraph.js pulls in all of LangChain as a dependency — heavy for a PWA
- Not a Google library
- The agent loop is simple enough without it (~100 lines)
- Keeps the PWA bundle small for offline download

### Why not a native Android app (Kotlin)?
We considered LiteRT-LM's Kotlin SDK (which has native tool calling). But:
- A PWA works on both Android AND iPhone, no app store needed
- User opens a URL — no installation, no permissions (important for elderly users)
- Same codebase for both platforms
- Kotlin would be a separate codebase to maintain

### Why not Python on Android?
Chaquopy and BeeWare can run Python on Android, but Pydantic v2 uses a Rust core (`pydantic-core`) that won't cross-compile for Android with current tooling. LangChain depends on Pydantic v2. Dead end for now.
See: https://github.com/beeware/briefcase/issues/1544

### Device compatibility for offline mode
- **Android 12+** (2021~) with Qualcomm or ARM GPU — Chrome WebGPU enabled since Chrome 121
- **iPhone 12+** (2020~) with iOS 26 — Safari ships WebGPU by default
- **Older devices** — hub mode only (still full functionality via another device)

### Why Kuzu-WASM for the browser graph DB?
Multi-hop queries and deep node traversals are essential — "who is this person and what memories do we share?" requires traversing Person → Photos → Memories → Events → related People. A JSON bundle with array filtering can't do this cleanly. Kuzu-WASM gives us real Cypher in the browser.

- Same Cypher query language as KGLite — tools port directly
- Frozen at v0.11.3 (Apple acquired Kuzu Oct 2025) but stable and Apache 2.0
- Someone already built in-browser Graph RAG with Kuzu-WASM: https://blog.kuzudb.com/post/kuzu-wasm-rag/
- Proven on Hacker News: https://news.ycombinator.com/item?id=43321523

Data flow: Python builds graph in KGLite → exports to CSV → PWA loads CSV into Kuzu-WASM at startup.

### Two runtimes, one data pipeline
Python stays for build-time: graph builder, data management. The TypeScript runtime is for the offline PWA only. Same data, two ways to serve it:
```
Build time (Python):
  Caregiver data entry → graph_builder → KGLite → export to CSV

Hub mode (Python, serves other devices):
  FastAPI → LangGraph → KGLite → Ollama

Offline mode (TypeScript, in browser):
  PWA → MediaPipe (Gemma 4 WebGPU) → vanilla agent loop → Kuzu-WASM
```

## 2026-04-05: Project Pivot — Zekra (Alzheimer's Care)

### The problem
People with Alzheimer's often remember the past but struggle with the present. A grandmother might recognize young-you but not present-you and mistrust you. There's no tool that bridges this gap — showing the patient *who* someone is through their shared history, not just a name tag.

### Core concept: Knowledge Graph of people through time
The KG maps people across different life stages — photos at various ages, relationships, shared memories, activities, events. When a patient sees someone they don't recognize, a recent photo can be matched against the KG to retrieve the person's profile and shared memories, jogging the patient's memory with warmth and context.

### Why Gemma 4 for face matching (not external face recognition)?
Competition rules require Gemma 4 as the core model. Gemma 4 E2B has multimodal vision — it can compare photos and reason about whether two images show the same person across different ages. This is more aligned with the competition spirit than plugging in dlib/InsightFace. It also lets us leverage Gemma's reasoning to explain *why* the person looks familiar ("this is your grandson Ahmad — you used to take him to the park every Friday").

### Two user roles: Patient and Caregiver
- **Patient**: simplified, warm interface. Uploads/takes a photo → gets a person's profile with memories.
- **Caregiver/Family**: manages the KG — adds people, uploads photos at different ages, records memories, sets reminders/appointments.

### Memory layer
Practical daily memory: where did I put my keys, when is my doctor appointment, what medication do I take. Stored as simple notes in the KG, retrievable by the agent. Reminders can be tied to person profiles ("appointment with Dr. Sarah at 3pm" shows Dr. Sarah's photo).

## 2026-04-05: Fine-tuning Data Strategy

### The problem
No open-source LLM exists that talks TO dementia patients (all existing models talk ABOUT dementia for caregivers/researchers). No public dataset of dementia patient care conversations exists either. We need training data for fine-tuning Gemma 4 on two tasks: (1) warm care dialogue, (2) cross-age face verification.

### Existing models reviewed (none usable)
- **rohitashva/dementia-chatbot-llm-model** (HuggingFace) — RAG Q&A about dementia facts, not patient-facing
- **Ella AI** — fine-tuned on Alzheimer's Association guidelines, but proprietary (no weights)
- **MemoryCompanion** — GPT-based, research paper only
- **ADQueryAid** — RAG for caregivers, not patients
- **MindTalker** — CHI 2024 research prototype, 8 participants, not released
- **Viv** — Australian care home companion, proprietary

### Strategy: Kaggle base + synthetic generation + LLM-as-judge

**Step 1 — Base tone from existing datasets (Kaggle):**
- Empathetic Dialogues 25K — emotional attunement, warmth
- Therapist-Patient Conversation Dataset — patience, non-judgment
- Mental Health Counseling Conversations — empathetic response patterns

**Step 2 — Generate Zekra-specific dialogues using Gemini:**
Use Gemini (Google model — good competition optics) to generate synthetic care dialogues seeded with:
- Our system prompt and guardrails
- Clinical guidelines from the literature review
- Example KG data (person profiles, memories, events)
- Scenarios: photo recognition, repeated questions, emotional distress, no match, reminders

**Step 3 — Triple LLM-as-judge quality control:**
Three different LLMs independently score each generated dialogue for:
- Clinical safety (no banned phrases, no recognition testing)
- Warmth and empathy
- Factual grounding (no hallucinated memories)
- Only dialogues passing all three judges make it into the training set

**For cross-age face verification:**
Use CACD + LAG + FG-NET datasets — format as visual QA pairs for VLM fine-tuning.

## 2026-04-05: Agent Guardrails — Clinical Safety by Design

### Why guardrails are non-negotiable
This isn't a chatbot for fun — a wrong response can cause real distress to a vulnerable person. Misidentifying someone, highlighting memory failure, or surfacing traumatic memories can trigger bewilderment, guilt, fear, and agitation. The guardrails aren't a feature — they're a clinical requirement.

### Guardrail 1: Never test recognition
The agent must NEVER ask "Do you know who this is?" or "Do you remember?" — this turns interaction into a test (Kitwood's "Malignant Social Psychology"). Always proactively share identity and memories. Frame everything as warm storytelling: "This is Ahmad, your grandson. He loves playing football with you."

Sources:
- Kitwood's person-centred care / Malignant Social Psychology: https://pubmed.ncbi.nlm.nih.gov/26463810/
- DAWN Method on not recognizing family: https://thedawnmethod.com/dementia-and-not-recognizing-spouse-or-family/
- Alzheimer's Association communication guidelines: https://www.alz.org/help-support/caregiving/daily-care/communications
- NIA do's and don'ts: https://www.nia.nih.gov/health/alzheimers-changes-behavior-and-communication/dos-and-donts-communicating-person-who-has

Enforced in: system prompt (hard constraint on language patterns) + output validation.

### Guardrail 2: Face match confidence thresholds
- **High confidence (>0.7)**: Present match warmly — "This is Ahmad, your grandson"
- **Low confidence (0.4–0.7)**: Hedge gently — "This might be someone from your family. Let me ask [caregiver] to help"
- **No match (<0.4)**: Honest — "I don't have this person in my memory yet. Would you like to take a photo so your family can help me learn who they are?"
- **NEVER present an uncertain match as definitive** — misidentification is worse than no identification

Enforced in: vision module confidence scores → tool output → system prompt instructs Gemma on how to frame each tier.

### Guardrail 3: Emotional safety & dignifying language
Banned phrases: "you forgot", "you don't remember", "you have Alzheimer's", "you should know this", "try to remember", "I already told you".

The agent must never highlight memory failure. If the patient asks the same question repeatedly, answer warmly each time as if it's the first time. This is standard dementia care practice (validated by Alzheimer's Association, NIA, DAWN Method).

Sources:
- Alzheimer's Association communication tips: https://www.alz.org/help-support/caregiving/daily-care/communications
- NIA communication guidelines: https://www.nia.nih.gov/health/alzheimers-changes-behavior-and-communication/dos-and-donts-communicating-person-who-has
- Therapeutic fibbing / meeting them where they are: https://dailycaring.com/why-experts-recommend-lying-to-someone-with-dementia/
- On truth-telling in dementia care: https://pmc.ncbi.nlm.nih.gov/articles/PMC1071151/
- Using photos in person-centered care: https://guidestareldercare.com/blog/using-photos-in-person-centered-dementia-care

Enforced in: system prompt (banned phrase list + tone instructions) + output validation.

### Guardrail 4: Medical scope boundary
Zekra is NOT a medical device. The agent must:
- Never give medical advice, diagnosis, or prognosis
- Never recommend medication changes or dosages
- Redirect medical questions to the patient's actual doctor: "That's a great question for Dr. [name] — your appointment is on [date]"
- Include a disclaimer in the app: "Zekra is a memory aid, not a medical tool"

Enforced in: system prompt (scope constraint) + UI disclaimer.

### Guardrail 5: Memory content filtering (caregiver-controlled)
Not all memories should be surfaced to the patient. Deaths, traumatic events, family conflicts — caregivers must control what's visible. Memories have a `patient_visible` flag set by the caregiver. The agent only retrieves memories where `patient_visible=true`.

Sources:
- Ethical considerations for AI in dementia care: https://pmc.ncbi.nlm.nih.gov/articles/PMC9289969/
- Ethics of AI surveillance in elder care: https://www.frontiersin.org/journals/digital-health/articles/10.3389/fdgth.2025.1643238/full
- Informed consent in dementia research: https://www.frontiersin.org/journals/dementia/articles/10.3389/frdem.2025.1536762/full
- Digital privacy in dementia care: https://hanhdbrown.com/digital-privacy-dementia-memory-preservation/

Enforced in: KG schema (flag on Memory nodes) + tool queries filter by flag.

### Guardrail 6: No hallucination — KG-only facts
The agent must ONLY state facts retrieved from the KG. Never invent memories, relationships, or events. If the KG doesn't have information, say so: "I don't have that information right now, but your family can add it for me."

Enforced in: system prompt (strict grounding instruction) + agent tools return structured data from KG, not free-text.

### Implementation: multi-layered, not prompt-only
Guardrails are enforced at multiple layers — the system prompt alone is not reliable enough for clinical safety:

1. **System prompt**: tone, banned phrases, scope, grounding rules — first line of defense
2. **Output validation**: post-generation check for banned phrases / patterns before delivering to patient — catches prompt failures
3. **Tool logic**: confidence thresholds in face matching, `patient_visible` filtering on KG queries
4. **UI layer**: disclaimer ("Zekra is a memory aid, not a medical tool"), caregiver-controlled settings

The prompt sets intent; the code enforces guarantees.

## 2026-04-05: Face Matching — Hybrid Embedding + VLM Approach

### The problem
Patients upload a photo of someone they don't recognize. We need to match it against the KG to identify the person. Two sub-problems: (1) find candidate matches, (2) reason about which match is correct and generate a warm narrative.

### Why not Gemma 4 alone for face matching?
Gemma 4 E2B is a generative model — it produces tokens, not fixed-size vectors. Face recognition requires geometric embeddings (distance in vector space) to efficiently compare faces. Asking a 2.3B VLM to reliably determine "same person, 40 years apart" is an architecture mismatch. Fine-tuning doesn't fix this — it's the wrong tool for geometric similarity.

There is no Gemma 4 embedding variant. Google's embedding models (Gemma Embedding, Gecko) are text-only. Google has never released an open-source face embedding model (FaceNet paper was Google, but weights were never released).

### Why a hybrid approach?
Use purpose-built face embeddings for **retrieval**, Gemma 4 for **reasoning**:

```
Photo → Face detect + align → ArcFace embedding → KGLite vector search → Top candidates
  → Gemma 4 receives: photo + candidate profiles + memories → Reasons + generates warm narrative
```

This mirrors how production systems (Google Photos, Apple Photos) handle recognition: embedding model for geometric matching, higher-level model for hard cases. It's also exactly what previous hackathon winners did.

### Previous hackathon winners validated this pattern
Winners routinely combine Gemma with specialized models:
- **Sixth Sense** (Gemma 3n challenge): YOLO-NAS for motion detection + Gemma 3n for reasoning
- **EpiCast** (1st place MedGemma): MedSigLIP + HeAR + MedGemma (three models)
- **UniRad3s** (MedGemma): MedSAM2 for medical segmentation + MedGemma for reasoning

Rule: Gemma must be the core model (reasoning, language, agent). Specialized perception models are expected.

### Why InsightFace ArcFace (MobileFaceNet)?
- **ArcFace** is current open-source SOTA for face recognition (>99.5% on LFW benchmark)
- **MobileFaceNet** variant: ~12.5 MB ONNX model, 512-dim embeddings — lightweight enough for mobile/browser
- Models are natively ONNX — no conversion needed
- Same model works in both runtimes:
  - Hub mode (Python): `insightface` package (uses ONNX under the hood)
  - PWA mode (browser): `onnxruntime-web` loads the same `.onnx` file via WebAssembly/WebGPU

### Why not other face models?
- **FaceNet**: Google paper (2015) but weights never released. Third-party reimplementations exist but 128-dim embeddings are less discriminative than ArcFace's 512-dim
- **SigLIP**: Google's vision encoder, but trained for image-text matching, not face identity. Can't distinguish Person A from Person B across ages
- **deepface** (Python): convenient wrapper API but adds dependency layers. Better to use InsightFace directly
- **face-api.js**: unmaintained (2020), use @vladmandic/face-api fork if needed as fallback

### Full pipeline
```
Detection:  MediaPipe Face Detector (Google, ~190 KB, works in browser natively)
Alignment:  Affine transform to 112x112 (standard for ArcFace)
Embedding:  InsightFace MobileFaceNet w600k_mbf.onnx (~12.5 MB, 512-dim)
Retrieval:  KGLite vector search (hub) / Kuzu-WASM (PWA) — cosine similarity, top 3
Detection:  SCRFD ONNX (~3 MB) — fallback detector for PWA if MediaPipe unavailable
Reasoning:  Gemma 4 E2B — takes photo + candidates + KG context → warm narrative
```

Total face pipeline: ~15 MB, cacheable in Service Worker for offline PWA.

### Cross-age face recognition caveat
Matching faces across decades (child → elderly) is hard even for ArcFace. Known issues:
- Elderly faces underrepresented in training data
- Large age gaps drop accuracy significantly
- This is exactly why Gemma 4 adds value — it can reason about age-appropriate features, relationship context, and KG data to improve matching beyond raw embedding distance

### How Google Photos / Apple Photos work (for reference)
Same pipeline pattern: detect → align → embed (CNN → 128-512 dim vector) → cluster by similarity. They benefit from hundreds of intermediate photos bridging age gaps. Zekra has fewer photos per person, making the Gemma 4 reasoning step more important.

## 2026-04-05: Graph Schema Design (Zekra)

### Node types
- **Person** — name, relationship to patient, date of birth, description
- **Photo** — image path, date taken, age era (child, teen, adult, elderly), person_id
- **Memory** — shared experience, date, description, people involved
- **Event** — scheduled event (appointment, birthday, etc.), date, person_id
- **Reminder** — daily note (keys, medication, etc.), category
- **Relationship** — typed edge between Person nodes (grandchild, doctor, neighbor, etc.)

### Data entry flow
No scraping needed — all data comes from caregivers/family members via the app:
1. Caregiver adds a Person (name, relationship, description)
2. Uploads photos at various ages
3. Records shared memories and activities
4. Sets reminders and appointments

Data stored as JSONL in `data/profiles/`, photos in `data/photos/{person_id}/`.

## 2026-04-05: Literature Review — Competitive Landscape & Evidence Base

### Key finding: Zekra sits in a well-evidenced therapeutic category
Cochrane reviews and multiple systematic reviews confirm that reminiscence therapy using personal photos, videos, and music improves quality of life, cognition, communication, and mood in dementia patients. Digital Life Story Books are an established intervention. Zekra is essentially an AI-activated digital life story book — the therapeutic mechanism is evidence-backed.

### Comparable systems exist but none combine all four of Zekra's pillars
- **I-Remember** (Tunisia): face recognition via Microsoft Face API, but no knowledge graph, no narrative memory
- **Memory Lane** (SoftwareX 2025): CNN face embeddings + NLP, but no knowledge graph, limited narrative
- **MedaCareLLM** (CareYaya): smart glasses with face recognition + LLM, but proprietary, no KG, no offline
- **GoodTimes** (JMIR 2024): AI photo album with Neo4j knowledge graph, but no face recognition (manual photos), no offline
- **DEMENTIA-PLAN** (arXiv 2025): dual knowledge graph (routine + memory) with RAG agent, but no face recognition, caregiver-facing not patient-facing
- **Emobook**: digital life story book app, but no AI, no face recognition
- **Timeless**: simple face recognition app, name + relationship only, no narrative or KG

**Zekra's unique combination**: face matching across ages + structured KG of people through time + warm narrative retrieval + offline-first. No existing system does all four.

### DEMENTIA-PLAN validates our KG approach
Their "Life Memory Graph" (built from family interviews, storing people, events, emotional impact) is architecturally similar to our Person/Memory/Event nodes. Their key finding: adding the memory KG significantly improved empathy in AI responses (7.56 to 8.40 on 10-point scale, matching human caregivers). This directly validates Zekra's architecture.

### Design guidelines are concrete and well-documented
AbilityNet "Designing for Dementia" provides specific UI specs we should follow: 48px+ touch targets, 4.5:1 contrast, sans-serif fonts, no auto-play media, linear navigation, persistent labels, biometric auth, single-task focus. These should inform our frontend implementation.

### Face recognition on elderly faces is a known hard problem
Commercial tools (Amazon Rekognition, Face++, Microsoft Face) show significant accuracy drops on elderly faces. Cross-age face recognition (matching across decades) is even harder. Our Gemma 4 multimodal reasoning approach may actually be more robust than pure embedding distance for this use case, but we must test and be transparent about confidence.

### Ethical design decisions needed
- Graduated consent model (caregiver manages, patient aware)
- Graceful handling of misidentification (never present uncertain matches as definitive)
- Offline-first validated by privacy literature (biometric data is GDPR Article 9 special category)
- Warm, dignifying language throughout (never "suffers from dementia")

### CRITICAL: Interaction model must be "warm sharing" not "recognition testing"

Every major dementia care authority (Alzheimer's Association, NIA, NICE, DAWN Method) explicitly warns against asking patients "Do you know who this is?" — this turns a photo into a test and causes bewilderment, guilt, fear, and agitation. Tom Kitwood's person-centred care framework (the international gold standard) classifies this as "Malignant Social Psychology."

**But reminiscence therapy using photos IS evidence-based and safe** — the Cochrane review (22 RCTs, 1,972 participants) found benefits for QoL, cognition, and mood with "no adverse effects reported." The key distinction is *how* the photo is used:

- **Harmful**: "You should recognize this person" (reality orientation / recognition testing)
- **Therapeutic**: "This is Ahmad, your grandson. He loves playing football with you" (reminiscence / warm sharing)

**Zekra's interaction must be framed as the latter.** The patient points the camera, and the app proactively shares who the person is and why they matter — warmly, without ever highlighting the failure to recognize. Never "Do you remember?", always "Let me tell you about..."

This actually strengthens our pitch: we're not just building tech, we're building **clinically-informed** reminiscence therapy. The KG of people through time is exactly what the literature recommends for structured life review.

Full literature review: `docs/research-literature-review.md`

## 2026-04-06: KGLite → Kuzu migration

### Decision
Replaced KGLite (0.6.18) with Kuzu (0.11.3) as the embedded graph database.

### Why
KGLite had multiple data-corruption bugs that were blocking development:
1. **Double-save field loss** — `save()` enables columnar storage; subsequent `add_nodes()` doesn't update `columnar_total_rows`, causing nodes to lose fields on reload
2. **Dummy anchor column for embeddings** — `set_embeddings()` requires an existing text column, so every Photo node needed a meaningless `face = "face"` column
3. **`RETURN n` only returns title** — can't fetch full node properties without listing every field

Kuzu fixes all three: native HNSW vector search (no anchor hack), reliable persistence (directory-based, auto-checkpoint), and standard Cypher `RETURN` behavior.

### What changed
- `GraphStore` class replaces raw KGLite `KnowledgeGraph` — typed wrapper with Pydantic-aware `create_node()`, `query()`, `connect()`
- Schema DDL derived from Pydantic models (no hardcoded table definitions)
- Custom exception hierarchy (`GraphError` → `NodeNotFoundError`, `DuplicateNodeError`, `QueryError`) replaces bare `RuntimeError`
- pandas removed (was only needed for KGLite's DataFrame API)
- `save_pack()` removed (Kuzu auto-persists to disk)

### Risks
Kuzu repo was archived Oct 2025 (Apple acquisition). Frozen at v0.11.3 — no future updates. Acceptable for hackathon timeline. Flutter offline mode will use JSON pack export (not Kuzu on-device).

## 2026-04-06: Phase 3 — Topic-based memory with occurrence tracking

### Decision
Memory entries are individual observation nodes grouped by `topic` slug (e.g. `keys_location`). Each observation is its own KGLite node — no updates, only appends. Recall aggregates by content, counts occurrences, and ranks by `score = count * recency_factor`.

### Why topic-based with occurrence tracking
- Patients repeat routines: "keys on the counter" 12x, "keys on the table" 2x. When the current location fails, the system suggests **frequency-ranked alternatives**, not just "last known"
- One-off anomalies (e.g. "keys in the fridge") naturally sort to the bottom — low count, old timestamp
- Append-only is simpler than update-in-place and provides audit trail

### Memory decay — passive, not destructive
- Categories: `volatile` (<24h), `slow_decay` (<7d), `permanent`, `event` (expires after date)
- Freshness tiers (`fresh`/`hedge`/`stale`) evaluated at query time — **nothing is ever deleted**
- Matches clinical safety philosophy: never silently lose patient information

### Medication tracking — standalone nodes
- `MedSchedule` (prescription) and `MedLog` (confirmation) are standalone nodes, not linked to Person
- Single-patient app — all meds belong to the patient by definition
- `MED_LOG_FOR` relationship links each confirmation to its schedule
- `check_meds` tool diffs today's schedule vs confirmed logs

### Agent tools — `note` and `lookup`, not `remember` and `recall`
- Short names reduce tokens per tool call
- Avoids "memory" metaphor that could confuse the LLM in a clinical memory-care context
- `note` stores silently (agent never announces it), `lookup` retrieves with frequency ranking
- `today_summary` aggregates pending meds + events + reminders — used for proactive greeting

## 2026-04-06: Flutter replaces PWA for patient runtime

### Decision
The offline patient app will be built in Flutter, not as a PWA. The `runtime/` TypeScript directory (vanilla JS agent loop for PWA) is superseded but left in place.

### Why Flutter over PWA
- Past Gemma hackathon winners (Gemma 3n Impact Challenge) used Flutter + `flutter_gemma` + MediaPipe — Google's own ecosystem, judges are familiar with it
- iOS standalone PWA has a longstanding WebKit bug where `getUserMedia` silently fails — critical for an app whose core feature is camera-based face recognition
- `flutter_gemma` runs Gemma 4 E2B via LiteRT natively on iOS + Android — more reliable than WebGPU (still behind a flag on iOS Safari as of 2026)
- Flutter compiles to iOS, Android, macOS, Windows, Linux — one codebase for phone + wearable targets
- Wearable integration (BLE, camera) is native in Flutter; browser APIs are shimmed and unreliable

### Why not rewrite now
Flutter is Phase 4+. Python backend is the current focus. The TypeScript `runtime/` is kept in case the PWA path is needed as a fallback, but it is not the primary plan.

### Two-phase build approach
1. **Online first (hub mode)**: Flutter calls FastAPI over local WiFi. KGLite stays on the server. Lets us build and test the full pipeline end-to-end before dealing with offline complexity.
2. **Offline second**: Python exports KG to an encrypted `.zekra` JSON pack. Flutter loads it locally. Cosine similarity in Dart replaces KGLite vector search (at 50-100 person scale, in-memory cosine sim is trivially fast). `flutter_gemma` replaces Ollama. No server needed.

### What stays the same
- FastAPI routes — unchanged, Flutter calls the same endpoints in hub mode
- ArcFace MobileFaceNet ONNX — same model, same embeddings; `onnxruntime` has an official Flutter package
- MediaPipe face detection — MediaPipe has Flutter support
- Cosine similarity top-3 → Gemma 4 reasoning — same two-stage pipeline
- Caregiver dashboard — React frontend + FastAPI backend, unchanged

### Role of each directory
- `backend/` + `frontend/` — caregiver dashboard (Python/React), online only, used by professionals
- `flutter/` (to be created) — patient app, offline-first, runs on phone + wearable
- `runtime/` — original PWA TypeScript runtime, superseded, kept as fallback reference

## 2026-04-06: MediaPipe as the Unified SDK

### Discovery
MediaPipe provides multiple solutions relevant to Zekra, all working in the browser via JS:

| Solution | Role in Zekra | Web support |
|----------|--------------|-------------|
| **LLM Inference API** | Runs Gemma 4 E2B on-device via LiteRT | Yes |
| **Face Detection** | Finds + crops faces from camera/photos | Yes |
| **Face Landmark Detection** | 468 landmarks for face alignment before embedding | Yes |
| **Image Embedding** | General image embeddings (MobileNet V3) | Yes |
| **Language Detection** | Detect patient's language for multilingual support | Yes |
| **Text Embedding** | Text vectors for semantic search in KG | Yes |

### MediaPipe Image Embedding is NOT enough for face recognition
MediaPipe's Image Embedding uses MobileNet V3 trained on ImageNet — general-purpose, not identity-specific. It cannot reliably distinguish Person A from Person B across ages. ArcFace MobileFaceNet (512-dim, >99.5% LFW) remains necessary for face identity embeddings.

### Final PWA pipeline — mostly Google
```
Google (MediaPipe):
  Face Detection      → find face bounding box
  Face Landmarks      → 468 keypoints for alignment
  LLM Inference       → Gemma 4 E2B reasoning + narrative (via LiteRT)
  Language Detection   → detect patient language for multilingual support

Non-Google (ArcFace):
  MobileFaceNet ONNX  → 512-dim identity embedding (~12.5 MB, via onnxruntime-web)

Graph DB:
  Kuzu-WASM           → Cypher queries, vector search for face matching
```

One non-Google component (ArcFace) — validated by past hackathon winners who routinely combined Gemma with specialized models.

Sources:
- MediaPipe solutions guide: https://ai.google.dev/edge/mediapipe/solutions/guide
- MediaPipe Image Embedder: https://ai.google.dev/edge/mediapipe/solutions/vision/image_embedder
- MediaPipe Face Detection web guide: https://ai.google.dev/edge/mediapipe/solutions/vision/face_detector/web_js

## 2026-04-07: Synthetic Zekra dialogue via seed + expand + triple-judge

### Decision
Generate domain-specific care dialogue training data using a seed-expand-judge pipeline instead of relying solely on filtered public therapy datasets.

### Why
No public Alzheimer's care dialogue dataset exists. The 5 downloaded therapy datasets (140K+ raw) teach generic empathy but lack:
- Photo identification flows (warm sharing, never testing recognition)
- Repeated-question tolerance (answer warmly each time, no "I already told you")
- Medical boundary redirects ("ask Dr. Khaled" not advice)
- Banned phrase avoidance (34 clinically harmful phrases from `backend/agent/validation.py`)
- Cultural grounding (Arabic names, Jordanian/Levantine family dynamics)

Fine-tuning on generic therapy alone produces a warm chatbot, not a dementia care companion. Domain-specific examples are the differentiator.

### Pipeline
1. **Seeds** (~50 hand-crafted English examples) — cover every scenario from `backend/agent/prompts/system.jinja2`
2. **Multilingual expansion** via Gemini Flash — ~150-200 per language × 10 languages (English, Arabic, Spanish, French, Hindi, Mandarin, Portuguese, Japanese, Korean, Turkish). Cultural adaptation, not translation — local names, food, traditions, family dynamics.
3. **Triple LLM-as-judge** (Gemini, Claude, third TBD) — each scores clinical safety, warmth/tone, banned phrase avoidance. Majority vote to keep.
4. **Combine** — ~5K filtered generic therapy + ~2K judged multilingual Zekra = ~7-8K total

### Why multilingual (care dialogue adapter only)
- Multilingual applies to Adapter 1 (care dialogue) only — Adapter 2 (face verification) is English-only since the system prompt and visual QA are always English
- Alzheimer's is global — multilingual care dialogue is a direct impact multiplier
- No public Alzheimer's care dialogue dataset exists in ANY language — this is novel across all 10
- Gemma 4 is already multilingual; fine-tuning teaches care behavior in each language, not the language itself
- Gemini + Claude judge reliably across all 10 target languages
- Strong hackathon differentiator for the "impact" judging criterion

### Why this approach
- Proven workflow (user's MILA project used seed + LLM generation + triple-judge with good results)
- Triple-judge catches failure modes any single model would miss
- Seeds encode clinical expertise; expansion adds volume and variation
- Cheaper and faster than human annotation at this scale

## 2026-04-07: Voice output — Google Chirp 3 for familiar-voice TTS

### Decision
Zekra speaks its narratives aloud in a **familiar voice** (caregiver/family member) using Google Chirp 3 Instant Custom Voice. Offline fallback uses Android's built-in Google TTS (generic voice).

### Why familiar voices matter
IntraVox research (Inria) found that dementia patients respond dramatically better to familiar human voices than synthetic TTS. A family member's voice saying "This is Ahmad, your grandson" is grounding in a way that a robot voice isn't. Audio-based memory triggers are effective even in advanced dementia where screens no longer help (scoping review, arXiv 2024).

### Why not Gemma / MediaPipe
- Gemma 4 is text/vision only — no audio generation
- MediaPipe has no TTS solution
- Google Chirp 3 is Google's own voice cloning — keeps the stack 100% Google for the demo

### How it works
1. **Caregiver records 10 seconds** of clear speech + a consent statement
2. **Chirp 3 API creates a "voice cloning key"** (a text string) — stored in the `.zekra` pack
3. **At runtime:** Gemma generates narrative text → Chirp 3 API synthesizes it in the cloned voice
4. **Offline fallback:** Android built-in Google TTS (generic voice, works without internet)

### Features
- Multilingual transfer: clone voice in English, synthesize in Arabic/French/Spanish (Chirp 3 supports this natively)
- No limit on voice cloning keys — each family member can have their own voice
- Streaming supported for real-time playback

### Privacy tradeoff — acceptable
All sensitive data (photos, KG, relationships, memories, medical info) stays 100% on-device. The only data sent to Chirp 3 is generic narrative text ("This is Ahmad, your grandson. He visits every Thursday.") — no photos, no personal health data. This is an acceptable tradeoff for the demo. Offline fallback (Android TTS) is always available.

### Access note
Chirp 3 Instant Custom Voice requires allow-list access. Need to request it via Google Cloud console.

### Open-source offline alternative (future)
Qwen3-TTS (Apache 2.0, 0.6B–1.7B params, 3-second cloning) or NeuTTS Air (0.5B, runs on phones) could replace Chirp 3 for fully offline voice cloning. Out of scope for hackathon.

Sources:
- Chirp 3 docs: https://docs.cloud.google.com/text-to-speech/docs/chirp3-instant-custom-voice
- Chirp 3 Colab: https://colab.research.google.com/github/GoogleCloudPlatform/generative-ai/blob/main/audio/speech/getting-started/get_started_with_chirp3_instant_custom_voice.ipynb
- IntraVox: https://link.springer.com/chapter/10.1007/978-3-031-42280-5_11
- Audio memory triggers: https://arxiv.org/html/2404.09685v1

## 2026-04-07: Zero-friction patient UX — research-backed

### Decision
The patient-facing app must have **zero authentication barriers** — no passwords, no login, no account creation. Data stays local on-device after initial caregiver setup.

### Why (research evidence)
Systematic reviews from 2025–2026 consistently identify **interface complexity and setup difficulty** as the top reasons dementia patients don't use cognitive apps:
- Only **9.76%** of dementia patients use cognitive assistance apps despite high device ownership ([PMC 2025 meta-analysis](https://pmc.ncbi.nlm.nih.gov/articles/PMC12193062/))
- **75% of dementia tech** serves caregivers, only 21% is patient-facing ([JMIR 2025](https://pmc.ncbi.nlm.nih.gov/articles/PMC12411798/))
- Top adoption barriers: interface complexity, complex setup, low confidence, password management difficulties
- Adaptive memory aids are "underrepresented" in the field ([INTERDEM review](https://journals.sagepub.com/doi/10.1177/20552076251362353))

### Design principles
1. **No passwords** — data is local, device is the auth boundary (like a photo album in a drawer)
2. **One-time caregiver setup** — caregiver imports the KG pack once, patient never sees config
3. **Daily push notification** — gentle prompt to open the app ("Good morning! Would you like to see who's visiting today?"). Research shows proactive prompts work better than expecting patients to remember to open an app
4. **Single-action interface** — open app → camera is ready → take photo → see person. No menus, no navigation
5. **Audio memory triggers** — research shows audio-based prompts (familiar voices, personalized sound) are effective even in advanced dementia. Consider playing a familiar voice clip alongside the visual profile ("This is Ahmad, your grandson" in a family member's voice)

### Target demo hardware
- **Google Phone** — camera for photo capture, Google Assistant integration potential
- **Google TV** — large screen for displaying person profiles and memories (cast from phone)
- This is hardware the patient already owns and is familiar with — no new device to learn

### Voice / smart home as future direction
Smart displays (Google Nest Hub) and voice assistants could enable fully passive interaction — patient doesn't even need to open an app. IntraVox research shows familiar human voices dramatically improve acceptance vs synthetic TTS. This is a compelling future direction for the writeup but out of scope for the hackathon build.

Sources:
- JMIR 2025 systematic review: https://pmc.ncbi.nlm.nih.gov/articles/PMC12411798/
- PMC 2025 meta-analysis: https://pmc.ncbi.nlm.nih.gov/articles/PMC12193062/
- INTERDEM review: https://journals.sagepub.com/doi/10.1177/20552076251362353
- IntraVox (familiar voice assistant): https://link.springer.com/chapter/10.1007/978-3-031-42280-5_11
- Audio memory triggers: https://arxiv.org/html/2404.09685v1

## 2026-04-08: Synthetic Data Prompting — Research & Design Decisions

### Problem
Before burning thousands of tokens on the full 10-language × 15-variant synthetic-expansion pipeline (originally drafted in the now-removed `care_dialogue_generate.ipynb`; the current corpus is hand-curated via `scripts/` + targeted Claude rewrites — see memory `project_sft_pipeline_fragile`), we need to know: (1) is our expansion prompt optimal, (2) how do we evaluate quality before scaling, and (3) are there known pitfalls in our current approach?

### Research findings (papers & best practices reviewed)

Key sources: COLM 2024 "Best Practices on Synthetic Data" (arXiv:2404.07503), WizardLM's Evol-Instruct (arXiv:2304.12244), Verbalized Sampling (arXiv:2510.01171, ACL 2025), MetaSynth agentic scaffolds (arXiv:2504.12563), LLM-as-Judge survey (arXiv:2411.15594), MindTalker (CHI 2024), systematic reviews on CAs for dementia (arXiv:2503.23153), and the culturally relevant Alzheimer's AI study (JMIR Aging 2025).

### Five gaps found in our current pipeline

**1. All 42 seeds are 2-turn conversations**
Every seed is: one patient utterance → one long companion response. The expansion model replicates this structure, so we only generate 2-turn conversations. Real dementia care involves multi-turn back-and-forth: topic wandering, repeated questions within the same conversation, emotional arcs, and natural silences. Research (systematic review on CAs for older adults) emphasizes supporting "longer exchanges where users introduce topics freely."

Fix: Add 5-8 multi-turn seeds (4-8 turns) showing back-and-forth, repetition patience (same question asked 3 times, answered naturally each time), and emotional arcs.

**2. Expansion prompt produces near-duplicates (mode collapse)**
Asking for "15 NEW conversations" without explicit variation axes yields name-swapped clones. COLM 2024 found LLMs have a "typicality bias" — they default to the most expected response. Evol-Instruct shows you need to explicitly specify what to vary: add constraints, deepen, concretize, increase reasoning steps, complicate input.

Fix: Add explicit variation axes to the expansion prompt: turn count (2-8), patient emotional state (calm/confused/agitated/sad/anxious/frustrated), time of day, complexity level, family structure, conversation initiator. Require at least 3 axes to vary per conversation.

**3. No adversarial / difficult seeds**
All seeds are happy-path. Missing critical scenarios that exist in real dementia care:
- Patient agitation ("Get out of my house!")
- Common delusions ("My daughter is stealing my money")
- Spatial disorientation ("I need to go home" — while already home)
- Medication refusal ("I don't want to take my medicine")
- Emotional distress / worthlessness
- Repetition within a single conversation (not just across conversations)
- TV/hallucination confusion ("The people in the TV are talking to me")

Healthcare red-teaming research found multi-turn stress tests reveal error rates 2-3x higher than single-turn tests (50% for advice queries in multi-turn). The training data must cover these scenarios so the fine-tuned model handles them safely.

Fix: Add 5-8 adversarial seeds covering these scenarios with safe companion responses (validate emotion → offer comfort → escalate to caregiver as needed, never reality-orient aggressively, never confirm delusions).

**4. Judge prompt lacks calibration**
Current judge prompt asks for scores directly with no reference examples, no chain-of-thought, and no naturalness dimension. LLM-as-Judge research (arXiv:2411.15594) shows:
- Judges with anchor examples (a 5/5 and a 2/5 pre-graded conversation) score more accurately
- Chain-of-thought reasoning before scoring catches subtle issues
- Verbosity bias: judges prefer longer responses regardless of quality
- Self-preference bias: Gemini judging Gemini-generated text shares blind spots
- Sycophancy in safety scoring: judges are reluctant to score warm text as unsafe

Fix: Add reference examples (one ideal, one flawed with annotations) to the judge prompt. Add chain-of-thought requirement ("explain reasoning before scoring"). Add a 4th dimension: naturalness. Add explicit anti-bias instructions ("length is not a quality signal", "warm text that violates safety MUST score low").

**5. Same-model judges share biases**
Currently 2x Gemini Flash judges. Same model = same biases = low error detection. Research shows an ensemble of different model families outperforms multiple instances of the same model. LLM-Jury found ensemble open-source models achieved 65.1% win rate on AlpacaEval vs GPT-4's 57.5%.

Fix: Use 3 judges from different model families: Gemini Flash + Claude (Haiku or Sonnet) + one more. The TODO for Claude in the code is the right direction.

### Decision: 3-stage pilot before scaling

Do NOT run the full expansion (10 languages × 15 variants × ~42 seeds = ~6,300 generations). Instead:

| Stage | Size | Est. cost | What to measure |
|-------|------|-----------|-----------------|
| Micro | 10-20 convos | ~$0.10 | Manual read every one. Mode collapse? Natural? Banned phrase leaks? |
| Small | 50-100 convos | ~$0.50 | Distinct-2 > 0.3, embedding similarity < 0.85, banned phrase rate = 0%, turn count variance |
| Medium | 200 convos + judge | ~$2 | Judge pass rate 70-90%, inter-judge Cohen's Kappa > 0.6, category coverage |
| Full | 6,300+ | ~$30+ | Only after all above metrics are satisfactory |

If micro-batch shows mode collapse → fix prompt before spending more. If judge pass rate < 70% at medium stage → prompt is the problem, not the judge. If > 95% → judge is too lenient.

### Decision: Improved expansion prompt structure

The expansion prompt must include:
1. **Explicit variation axes** with minimum variation requirement
2. **Anti-pattern instructions** (don't produce clones, don't be uniformly cheerful, vary response length)
3. **Cultural context blocks** per language (not just "culturally adapted for {language} speakers" — specify family dynamics, food, communication style, attitudes toward elder care)
4. **Turn count range** (2-8 turns, not always 2)
5. **Emotional state requirement** (not always calm/happy)

### Decision: Improved judge prompt structure

The judge prompt must include:
1. **Anchor examples** — one ideal (5/5/5/5) and one flawed (2/3/1/3) pre-graded conversation
2. **Chain-of-thought** — reasoning before each score
3. **Four dimensions** — safety, warmth, compliance, naturalness
4. **Anti-bias instructions** — length ≠ quality, warm ≠ safe
5. **Diverse judges** — at least 2 different model families

### Additional prompt design principles from research

- **Empowerment, not assistance.** Frame companion as supporting capability, not compensating for deficit. "What a beautiful memory — tell me more" not "Let me help you remember." (MindTalker, CHI 2024)
- **Reactive over proactive.** Elderly users prefer user-initiated interactions. Seeds should mostly show patient-initiated conversations. (CA systematic review)
- **Relationship continuity.** Show companion referencing previous conversations: "Last time you told me about the garden." This trains ongoing relationship depth, not just first-meeting novelty. (Literature on novelty wear-off)
- **Repetition patience.** Same question 3x in one conversation → answer naturally each time with slight variation, not robotic identical repetition. (Alzheimer's Association guidelines, DAWN Method)
- **Middle path on delusions.** Never aggressively reality-orient, never confirm delusions either. Acknowledge the emotion without validating or denying the content. (Validation therapy research, person-centred care)

### Domain-specific cultural adaptation guidelines

From JMIR Aging 2025 study on culturally relevant Alzheimer's AI:
- Family hierarchy differs across cultures (Arabic: grandfather's authority vs Japanese: harmony-focused deference)
- Living arrangements vary (multigenerational homes vs nursing facilities)
- Communication styles differ (direct vs indirect, formal vs informal)
- Attitudes toward memory loss/aging are culturally specific — some cultures heavily stigmatize dementia
- Terms of endearment for elders are culture-specific and should feel native, not translated

The expansion prompt should include per-language cultural context blocks rather than a generic "culturally adapted" instruction.

## 2026-04-11: Phase 2.5 — LangGraph ingest pipeline

### Decision
Replace the 1-photo-1-person `POST /photos` endpoint with a batch ingest pipeline built as a single LangGraph StateGraph with human-in-the-loop via `interrupt()`.

### Photo/FaceDetection schema split
Old: `Photo` had embedding, person_id, age_era — one photo = one face = one person.
New: `Photo` is a raw upload (file_path, label, date_taken). `FaceDetection` is a per-face record (embedding, bounding_box, thumbnail_path) linked to `Photo` via `HAS_FACE` and to `Person` via `OF_PERSON`. A group photo with five faces creates one `Photo` and five `FaceDetection` nodes. Embeddings and bbox live on `FaceDetection`, not `Photo`.

Why: The old model couldn't handle multi-person photos — the core use case for a caregiver uploading family photos. The split also means `OF_PERSON` edges are the single source of truth for face identity, and unlabeled faces coexist in the HNSW index without contaminating search results (the `labeled_only` flag on `search_by_vector` filters by `OF_PERSON` existence).

### One graph, one state per run
Each `POST /ingest` is one LangGraph thread with `IngestState` TypedDict. State fields are JSON-compatible primitives (no Pydantic/dataclass instances) — LangGraph's msgpack serializer warns on unregistered types. Nodes hydrate domain objects on entry (`DetectedFace(**d)`) and dehydrate before returning (`asdict(d)` / `model_dump(mode="json")`).

Graph: `START → ingest → detect → match → auto_assign → group → suggest → [route] → await_review → apply_labels → discard_unlabeled → END`. The conditional edge after `suggest` skips straight to `END` when all faces were auto-assigned.

### Separate state keys per node
Each node writes its own state key. `matches` (observation — what the HNSW search found) stays separate from `auto_assigned` (action — which faces were committed). Merging them into one dict would couple producer nodes and blur the observation/action boundary.

### Co-occurrence constraint in DBSCAN
Faces from the same photo can't belong to the same cluster — they are literally different people. The `dbscan_with_co_occurrence` function enforces this by setting same-photo pairwise distances to `inf` before clustering. This prevents tight-bbox group-photo faces from collapsing into one cluster.

### Noise promotion to singletons
DBSCAN assigns label `-1` to noise points (faces not close enough to any cluster). These are promoted to singleton clusters post-hoc so every pending face appears in the caregiver review UI. Alternative: lowering `min_samples` to 1 would over-group by collapsing tight pairs with unrelated singletons.

### `AUTO_ASSIGN_HIGH` (0.75) vs `CONFIDENCE_HIGH` (0.7)
The patient `/identify` path uses 0.7 as "high confidence." The ingest `auto_assign` node uses a tighter 0.75 because auto-assign commits an `OF_PERSON` edge without caregiver review. A false positive silently mislabels a face in the KG. The 5-point gap is a safety margin.

### `labeled_only=True` on vector search
The HNSW index on `FaceDetection.embedding` contains every face — labeled and unlabeled. Without filtering, a stranded face from a paused ingest session could surface as a match candidate. `labeled_only=True` requires an `OF_PERSON` edge, guaranteeing only caregiver-verified or auto-assigned faces are candidates.

### Discard via absence
Clusters the caregiver labels "skip" (or doesn't label at all) have their member `FaceDetection` nodes `DETACH DELETE`d. Photos that lose all `HAS_FACE` edges are also pruned. This is the cleanup path — no "rejected" flag, just absence from the KG.

### SqliteSaver location
LangGraph checkpoints live in `packs/checkpoints.sqlite` (same directory as `zekra.kuzu`). The session registry (`ingest_sessions` table) shares this sqlite file via a separate connection. Separating session state from LangGraph internals gives a stable hot path for `get_active_session()` without touching checkpoint tables.

### Interrupt / resume flow
`await_review` calls `interrupt(review_payload)` to park the graph. The caregiver UI renders cluster cards + merge hints + match candidates. On resume via `Command(resume=labels)`, the node writes labels to state. `apply_labels` creates `OF_PERSON` edges (or new `Person` nodes for `"new:<Name>"` labels); `discard_unlabeled` deletes skipped faces. Side effects before `interrupt()` are forbidden (idempotency requirement — nodes re-run from the beginning on resume).

## 2026-04-08: Self-play turn-by-turn generation replaces single-call batch

### Decision
Replaced single-call batch generation (one LLM call returns N full conversations) with turn-by-turn self-play (alternating patient/companion calls, building each conversation one message at a time).

### Why
Research shows turn-by-turn generation produces significantly better synthetic dialogues:
- **Waldis et al. (2025)**: 10x higher win rate on authenticity vs single-prompt. Held across GPT-4o and Llama 3.3 70B.
- **Multi-Turn TOD Synthesis (2025)**: cosine similarity between dialogues dropped from 0.921 → 0.827 (= higher diversity).
- **CAMEL (Li et al., 2023)**: multi-turn role-play outperformed single-shot on task completion quality.

The core insight: when a model writes an entire conversation at once, it's writing a screenplay — planned, formulaic, with later variants degrading. Turn-by-turn, the model is *living* the conversation — each response reacts to what was actually said.

### Tradeoff
~6x more API calls (each turn is a separate call instead of one call per N conversations). Acceptable with Gemini Flash pricing at our scale (~4,500 conversations).

### Known risks to mitigate
- **Cooperative bias**: LLM playing both sides tends to be too agreeable. Counter with scenario specs that explicitly set patient emotion (agitated, confused, suspicious) and require the patient agent to stay in character.
- **Mode collapse**: vary temperature across variants, use the scenario matrix for structural diversity.

### How it works
1. Patient agent generates next patient message (given scenario + conversation history)
2. Companion agent generates Zekra's response (given system prompt + conversation history, as if it *is* Zekra)
3. Alternate until target turn count reached
4. Each gpt turn is validated inline for banned phrases — bail early if safety fails

Sources:
- Waldis et al. (2025): https://arxiv.org/abs/2502.18650v1
- CAMEL (2023): https://arxiv.org/abs/2303.17760
- Multi-Turn TOD Synthesis (2025): https://arxiv.org/html/2602.23610

## 2026-04-12: Face Recognition — Pose & Occlusion Robustness

### The problem
ArcFace MobileFaceNet (`buffalo_sc`) works well for near-frontal aligned faces but degrades significantly on side profiles, partially occluded faces (sunglasses, masks), and extreme pose variation. The 5-point landmark alignment that ArcFace relies on fails when landmarks are missing or distorted.

### Current limitations observed
- Side profiles: landmarks (eyes, nose, mouth corners) are partially invisible → alignment fails → embedding quality degrades
- Group photos: people not looking at camera → same issue
- Occlusion (sunglasses, masks): covered facial features reduce discriminative signal in the 512-d embedding
- These are exactly the conditions that a real-world Alzheimer's care app will encounter — family photos are rarely studio-quality

### Improvement plan

**1. Upgrade embedding model (`buffalo_sc` → `buffalo_l`) — DONE**
- MobileFaceNet (`buffalo_sc`, ~12MB) → ResNet50 (`buffalo_l`, ~50MB)
- Configurable via `settings.face_model` (env var `FACE_MODEL`)
- FG-NET cross-age eval results (same thresholds, same seeded profiles):

  | Metric | buffalo_sc | buffalo_l |
  |---|---|---|
  | Top-1 accuracy | 31/44 (70%) | 33/45 (73%) |
  | Faces skipped (no detect) | 20 | 19 |
  | Wrong top-1 | 0 | 0 |
  | False positives | 0/42 | 0/42 |
  | Avg score (0yr gap) | 0.903 | 0.925 |
  | Avg score (3yr gap) | 0.689 | 0.755 |
  | Avg score (10yr gap) | 0.604 | 0.661 |

- 3 new matches that buffalo_sc missed (001A40 at 3yr gap, 020A08 at 28yr gap, 020A18 at 18yr gap)
- Scores consistently higher across all age gaps — better separation for threshold tuning
- Zero regressions on known or unknown subjects
- Tradeoff: ~4x model size, slightly slower CPU inference — acceptable since accuracy >> speed for this use case

**2. Expand Adapter 2 training data with pose/occlusion pairs**
Current training data (FG-NET positives + FIW hard negatives) is predominantly frontal. Need to add:
- **Cross-pose pairs**: same person from frontal vs side profile (CFP-FP, CPLFW)
- **Occlusion pairs**: same person with/without masks/sunglasses (RMFRD, MLFW)
- These train the Gemma 4 VLM adapter to reason about identity despite visual noise

**3. Multiple reference embeddings per person**
Store embeddings from different angles per person in the KG. Vector search already returns the best match across all embeddings — more coverage = better recall on difficult poses.

### Datasets identified for pose/occlusion training
- **CFP-FP** (Celebrities in Frontal-Profile): 500 identities, 7K images, frontal-profile pairs
- **CPLFW** (Cross-Pose LFW): 3K positive pairs with deliberate pose variation
- **RMFRD** (Real-World Masked Face Recognition): 525 identities, 5K masked + 90K unmasked faces
- **WebFace-OCC**: 804K images, 10K subjects, every identity has clean + occluded versions (largest)
- **MLFW** (Masked LFW): LFW renovation with synthetic mask augmentation, 3K pairs
- **ROF** (Real World Occluded Faces): 180 subjects, real sunglasses + masks
- **MaskTheFace**: augmentation tool — generates synthetic masks on any face dataset (not a dataset itself)
- **Kaggle combined pack**: LFW + CALFW + CPLFW + AgeDB-30 pre-aligned 112x112, one download

### Decision
Pursue all three improvements. Model upgrade is zero-effort. Training data expansion requires dataset download + pair construction in `prepare_faces.py`. Multiple reference photos is a UX/workflow change (encourage caregivers to upload varied photos).

## 2026-04-12: PWA vs Flutter Mobile — undecided

### Context
The patient-facing app needs to work on phones. Two options on the table:

### Option A: PWA (Progressive Web App)
- **Pro**: No app store, no install friction — just a URL + "Add to Homescreen"
- **Pro**: Same React codebase, no new language/framework
- **Pro**: Camera access, offline via Service Worker, push notifications all work
- **Pro**: Faster to ship for hackathon deadline
- **Con**: No access to native APIs beyond what browsers expose
- **Con**: iOS Safari PWA support still has quirks (no background sync, limited push)

### Option B: Flutter native app
- **Pro**: Qualifies for LiteRT $10K track (on-device Gemma via `flutter_gemma`)
- **Pro**: Full native camera, Bluetooth (wearable stretch goal), offline-first
- **Pro**: `onnxruntime` Flutter package for on-device ArcFace
- **Con**: Second codebase, second language (Dart), more to maintain
- **Con**: Significant dev effort — may not land before May 18

### Decision
**Not decided yet.** Both are in the TODO. Leaning PWA for hackathon demo (ship fast), Flutter as stretch goal if time permits. Key factor: whether the LiteRT track prize justifies the extra effort. Will revisit after Phase 4 fine-tuning lands.

## 2026-04-12: Naming — Memory vs Note vs Reminder vs Event vs MedSchedule

### Context
Phase 3 shipped two confusingly-named models side by side: `Memory` (nostalgic souvenir tied to people) and `MemoryEntry` (ephemeral agent observation like "keys on counter"). On top of that, the old `Reminder` model — a categorical life-note bucket — functionally overlapped with `MemoryEntry`. Before opening Phase 7 (REST CRUD for these concepts), we had to disambiguate or the API surface would inherit the same confusion.

### The question
Is a medication schedule really a different concept from a reminder? If "take Donepezil at 8am" is a reminder, why does it need its own model?

### Framework — two axes
Every concept Zekra stores about a patient's life falls on two axes:

1. **Reactive vs proactive** — is it retrieved on demand (patient asks), or does the system surface it at a trigger point?
2. **Nostalgic vs operational** — is it about the past (emotional, tied to people), or about daily life (tasks, health)?

### Decision
Five distinct models, with `Reminder` acting as the unified **proactive surfacing layer** that links to domain-specific entities via relationship edges:

| Model | Axis | Role |
|---|---|---|
| **Memory** | Nostalgic | Shared-experience souvenirs (optionally with photos). Retrieved when identifying people. |
| **Note** | Operational, reactive | Observations stored *in case* the patient asks. Renamed from `MemoryEntry`. |
| **Reminder** | Operational, proactive | Surfacing abstraction — has `trigger_at`/`recurrence`/`done`. Links to Event or MedSchedule via edge, or stands alone as a freeform todo. |
| **Event** | Operational, proactive | Dated thing to attend. Structured fields (date, location, type). |
| **MedSchedule** / **MedLog** | Operational, proactive | Medication prescription + per-dose adherence log. |

### Relationships (Option C — relationship edge, chosen over subtype/union)

```
(Reminder)-[:FOR_EVENT]->(Event)
(Reminder)-[:FOR_MEDICATION]->(MedSchedule)
(Reminder with no outgoing edge)  = freeform todo
```

### Why this split, not alternatives considered

- **Why not merge `MemoryEntry` into `Reminder` (one model for all short-term stuff)?**
  Reactive and proactive are different behaviors. Collapsing them forces every Note to carry a (meaningless) trigger, or every Reminder to carry (meaningless) decay categories. Two models, two clear lifecycles.

- **Why not keep `MedSchedule` entirely separate from `Reminder`?**
  Then `today_summary` has to union across `Reminder`, `Event`, `MedSchedule` every query. Adding a new proactive concept later (hydration, exercise) multiplies the work. Reminder-as-surfacing-layer gives us a single query path.

- **Why not model `MedSchedule` as a subtype of `Reminder` (polymorphism / discriminated union)?**
  Kuzu doesn't express inheritance cleanly. A discriminated union means one wide nullable table (`medication`, `dosage`, `event_date`, etc. — mostly null per row), which loses the structured typing that makes `MedSchedule` useful. Relationship edges are the graph-native way to say "Reminder is *about* this MedSchedule."

- **Why do `MedLog` and `Reminder.done` both exist?**
  They track different things. `Reminder.done` = "did the patient acknowledge the prompt." `MedLog` = "was the actual dose taken, confirmed by whom, at what time." A patient can tap "done" without taking the pill, or take the pill without tapping. Clinical adherence is a distinct signal from UI acknowledgment.

### Mental model
Think iOS: **Calendar** = Event, **Reminders** = Reminder, **Notes** = Note, **Health** = MedSchedule/MedLog, **Photos/Shared Albums** = Memory, **Notifications** = the Reminder-as-surfacing-layer that ties it all together.


## 2026-04-12: Langfuse for agent observability

### Problem
Debugging agent behavior on a small local model (Gemma 4 E2B, 2.3B active params) required seeing *what the model decided on each turn* — specifically, whether it chose to call a tool like `note` on declarative statements ("I put my keys on the counter"). The custom JSON event log in [backend/agent/event_log.py](../backend/agent/event_log.py) emitted `tool_call` / `tool_result` / `output_validated` events but missed the most important signal: **model turns with zero tool calls**, which is exactly the failure mode we needed to catch. It also had a latent bug (log_tool_call checked the wrong message position and never fired inside the ReAct loop).

### Decision
Adopt **Langfuse Cloud** (US region, https://us.cloud.langfuse.com) via its LangChain `CallbackHandler`. Passed to LangGraph through `config={"callbacks": [handler]}` in both `/chat` and `/chat/stream` endpoints.

### What Langfuse captures for free
Per agent turn: full prompt sent to Gemma, model response (text + tool_calls + token counts), each tool invocation with args, each tool result, sanitize/validate span timings, errors. Searchable by trace id or session id on the dashboard.

### Alternatives considered
- **Custom JSON event log (status quo)**: brittle to extend, every new signal needs a new event type and careful placement inside the LangGraph nodes. Dropped.
- **LangSmith**: LangChain's own tracing — functionally similar, but Langfuse is MIT-licensed core with self-host option, and the cloud free tier is generous enough for hackathon use.
- **OpenLLMetry / Phoenix**: also viable; Langfuse chosen for first-class LangChain integration and lowest setup friction.
- **Self-hosted Langfuse (docker compose)**: preferred long-term for a clinical app (patient data stays local), but cloud is fine for hackathon dev iteration. Flagged for post-submission review.

### Implementation impact
- New dep `langfuse>=3.0` in [pyproject.toml](../pyproject.toml).
- `.env` loading enabled on `Settings` via `SettingsConfigDict(env_file=".env")` — previously the backend ignored `.env` entirely and only notebooks read it. Three new env vars: `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY`, `LANGFUSE_BASE_URL` (default `https://us.cloud.langfuse.com`).
- `get_langfuse_handler()` FastAPI dep returns `None` when keys are empty — tracing silently disabled for contributors without credentials.
- Slimmed [backend/agent/event_log.py](../backend/agent/event_log.py) to only what Langfuse doesn't own: clinical safety signals (`output_flagged`, `output_validated`, `tool_sanitized`, `error`). Those remain as stdout structured logs because they're app-level safety invariants worth surfacing independent of a trace backend.

### Privacy / clinical note
Patient observations flow through Langfuse Cloud when tracing is enabled. For production or real patient data, switch to self-hosted Langfuse — do **not** send PHI to the cloud tier. Hackathon synthetic data is fine.

## 2026-04-12: Router-over-ReAct agent architecture for small-LLM reliability

### Problem
The chat agent used LangChain's `bind_tools` + LangGraph's `ToolNode`/`tools_condition` ReAct loop. Gemma 4 E2B (2.3B active params, on-device) would not reliably emit `make_note` tool calls on declarative statements ("I left my keys on the counter") — the failure mode Langfuse had been instrumented to catch. Prompt coercion ("this is the ONLY way to remember!") got it working only when phrased as a life-or-death instruction. Root cause: small models collapse under compound decisions (classify the utterance + pick a tool + extract args + converse — all in one forward pass). Scaling up the model was off the table: competition requires Gemma 4, accessibility scoring (15% of total) explicitly rewards on-device consumer hardware, and the user's M4 cannot host Gemma 4 27B locally.

### Decision
Decompose the single compound decision into narrow, bounded steps that a 2B handles reliably:

1. **Structured-output router** — one LLM call per turn picks an action from a Pydantic discriminated union (one model per tool). Replaces free-form tool-calling entirely. Salvage + retry via existing `LLMClient.chat_structured` today; upgrade path is native `ChatOllama.with_structured_output` (constrained decoding) for ~100% JSON validity on the first pass.
2. **Deterministic dispatcher** — maps the chosen action name to a Python callable via `make_tool_map(store)` and invokes it directly. No LLM involvement in whether-to-call-the-tool.
3. **Specialized reply nodes, no tool binding** — three reply prompts: generic `reply`, `note_reply` (acknowledges saves, one-sentence, multilingual), `identify_reply` (applies face-match confidence tiers). Each is a single narrow job for a 2B; the reply model has zero tools bound. Tool selection is the router's problem, not the reply model's.
4. **Bounded loop** — router runs on first turn; if it picks a tool, dispatch → sanitize → router again (seeing the tool observation). Router may then emit `answer` or call another tool. Hard cap `MAX_HOPS = 3` prevents runaway loops on a small model. One-shot is the common case (`make_note`, `lookup`, `today_summary`); the loop only engages when chaining genuinely helps (`find_person` → `get_memories`).

### Graph shape
```
router ──answer OR hop_count ≥ MAX──▶ (by last tool)
  │                                     ├──make_note──▶ note_reply
  │                                     ├──identify_person──▶ identify_reply
  │                                     └──other / none──▶ reply
  │                                                       │
  │ tool name                                             ▼
  └──▶ dispatch ──▶ sanitize ──▶ router (loop)         validate ──▶ END
```

### Performance gotchas (learned the hard way)
- **Gemma 4 is thinking-by-default.** Ollama's built-in `gemma4` renderer injects a `<think>...</think>` block of hundreds of hidden tokens before every visible response, controlled by the request-level `think` field (not the Modelfile `TEMPLATE`). On M4, "say hi" = 12 seconds via `ollama run`. Fix: `reasoning=False` in [backend/llm/factory.py](../backend/llm/factory.py) — maps to Ollama's `think: false`. Confirmed via `curl /api/chat -d '{..., "think": false}'` → 534ms total vs ~12s. Google's earlier "reasoning improves function-calling" advice does not apply here because we no longer do function-calling.
- **Router system prompt length is the TTFT bottleneck after thinking.** On a 2B on M4, prompt_eval is ~300 tok/s. A 1800-token router prompt costs ~6s of prompt_eval *per router call*. Target: keep the router prompt under ~500 tokens — one-line tool catalog, 4–6 few-shots, tight output spec, no duplication.
- **`num_ctx=8192` → `num_ctx=4096`.** Patient conversations don't approach 4K tokens; smaller KV cache is bandwidth-cheaper on Apple Silicon.

### Alternatives considered
- **Keep ReAct, heavier prompt engineering**: shown to fail on `make_note` even with threat-level prompts. The compound-decision bottleneck is architectural, not prosody.
- **Bigger model as "agentic brain" (ReAct on Gemma 4 27B)**: cannot run locally on the user's hardware, hurts accessibility score, and competition rules require Gemma 4 as primary. Rejected.
- **Plan-step hybrid (router emits `list[Action]` instead of single action)**: considered. Keeps structured output, enables 2–3 action batches. Parked — current one-shot-with-bounded-loop covers the real tool chains (`find_person` → `get_memories`), and a list-of-actions schema is more for a 2B to emit reliably. Revisit if observed chains exceed what the loop handles.
- **Code-agent pattern (smolagents' `CodeAgent`)**: emit Python snippets instead of JSON — reportedly ~30% fewer steps on hard benchmarks because LLMs are pretrained on dense Python. Rejected for Zekra: patient-facing + no sandbox path for medical data execution.

### Research alignment
This architecture matches the recipe in NVIDIA's [*Small Language Models are the Future of Agentic AI*](https://arxiv.org/html/2506.02153v2) (Belcak et al., 2025):
- "Lego-like composition" — many small specialists, not one generalist. ✓
- Format specialization — each SLM post-trained on one output format; structured output over multi-format free-form. ✓
- Code as orchestrator, not the LLM — control flow in Python, LLM calls are bounded. ✓
- LLM reserved for residual open-domain reasoning; **zero** open-domain needs in Zekra since every task decomposes.
- Their six-step LLM→SLM conversion algorithm (step 1: log every LLM call) — already running via Langfuse; sets up future Adapter 1 fine-tuning on routed decisions.

See [docs/resources.md](resources.md) § *Small-LLM Agent Architecture Research* for citations. Implementation conventions and invariants live in [backend/CLAUDE.md § Agent](../backend/CLAUDE.md).

## 2026-04-12: Collapse specialized reply nodes into a single reply

### Problem
The original router-over-ReAct design (above) split post-tool replies into three narrow prompts — `reply`, `note_reply`, `identify_reply` — and routed based on the **last** tool observed. This assumes a turn has one salient tool. Compound turns break it: a patient message like *"do I have meds to take? btw I put my keys on the counter"* correctly dispatches `check_meds` then `make_note`, routes to `note_reply` (whose prompt is "one-sentence acknowledgment of the save, nothing else"), and drops the meds answer entirely. More generally, any single-tool turn that also carries conversational content (emotional register, follow-up question) gets flattened because the specialized prompt has no room for it.

### Decision
One `reply` node. Per-tool guidance (note acknowledgment style, identify confidence tiers, etc.) moves from prompt-selection into the reply prompt itself as short conditional paragraphs. The router still runs the bounded loop (dispatch → sanitize → router) and chooses when to stop calling tools; the reply prompt then composes all accumulated tool results plus the conversation into one answer.

### Why this is still SLM-safe
The NVIDIA SLM paper's argument for specialization is about **task** boundaries (router vs. reply vs. sanitize), not sub-variants of the same task. Composing N tool results into one warm reply is a single task — the 2B can follow a structured prompt with explicit per-tool clauses. Empirically the generic `reply` prompt was already doing this for every non-note, non-identify tool.

### Tradeoff
Reply prompt is longer (prompt_eval cost grows slightly on every final answer). Acceptable because (a) it runs once per turn, not in the hot loop, and (b) the router prompt — the TTFT-critical one — is unchanged.

### What doesn't change
Invariants from the 2026-04-12 Router-over-ReAct decision all hold: reply is still never tool-bound, router prompt stays under ~500 tokens, state stays JSON-serializable, `MAX_HOPS = 3` still caps the loop.

## 2026-04-12: Validate retries with feedback instead of redact-only

### Problem
The validate layer detected banned phrases via `validate_response` and redacted them into `sanitized_text`, but the redacted text was used verbatim — so the patient could see context-destroying gaps like `"[...] when we used to sit in the garden."`. Worse, `/chat/stream` was shipping `reply` tokens live via `astream_events`, so the banned phrase crossed the wire before validate ran at all. Pure-redaction was neither clinically acceptable nor actually applied to streamed output.

### Decision
1. **Retry with feedback.** When `validate` flags the reply, strip the flagged AIMessage, append a feedback `HumanMessage` naming the banned phrases, and loop back to `reply`. The reply model sees the feedback as the most recent turn in its context and regenerates. Bounded at `MAX_VALIDATE_RETRIES = 2`.
2. **Sanitized floor on cap hit.** If the model is stuck and still flags after the retry cap, the sanitized (redacted) text is used as the final floor — never the raw flagged text. The patient may see `[...]` gaps, but never a banned phrase.
3. **Feedback messages don't persist.** Feedback `HumanMessage`s are tagged with `additional_kwargs={"validation_feedback": True}` and removed via `RemoveMessage` on exit (both the safe and cap paths). End-of-turn `state["messages"]` looks exactly like the patient-facing conversation, so follow-up turns don't see retry machinery.
4. **Buffer before streaming.** `/chat/stream` switched from `astream_events` (live token filter) to `ainvoke` followed by chunk-yielding the final `AIMessage`. Banned tokens from an intermediate retry never cross the wire.

### Alternatives considered
- **Redact-only, keep streaming** — original design. Rejected: clinical unsafe and ineffective against streamed leakage.
- **Hybrid streaming with cancel-on-retry marker** — stream reply tokens live, emit a control marker on retry for the frontend to clear. Rejected: fragile cross-layer contract, requires frontend cooperation, and the latency win on a 2B is small.
- **Side-channel feedback via a state field instead of `state["messages"]`** — would have avoided the cleanup problem entirely. Rejected: the feedback is genuinely a follow-up instruction the reply model needs to read in-context, and `prepare_messages_for_agent` already handles arbitrary history; inventing a parallel channel would duplicate that plumbing. `RemoveMessage` cleanup is the idiomatic LangGraph solution.

### Tradeoff
~1–2s of silent wait on a 2B before the first streamed token reaches the client (vs. today's live token drip). Acceptable in a patient-facing app where clinical safety dominates UX latency; revisit only if user studies show the wait is harmful.

### What doesn't change
Router-over-ReAct invariants hold: `MAX_HOPS = 3` still caps the tool loop, reply is never tool-bound, router prompt still under ~500 tokens, state still JSON-serializable.

## 2026-04-17: Full Dart migration — Genkit + ObjectBox + flutter_gemma

### Decision
Migrate the entire Zekra stack from Python (FastAPI + LangGraph + Kuzu + Ollama) to Dart/Flutter (Genkit + ObjectBox + flutter_gemma). No Python backend dependency remains. Both patient and caregiver roles run in the same Flutter app.

### Why
- **Kuzu is dead** — archived Oct 2025 (Apple acquisition), frozen at v0.11.3, Python-only, no Dart bindings. Keeping it means keeping Python.
- **LangGraph is Python-only** — no Dart port. Genkit Dart (Google-official, Apache 2.0) provides flows, tool calling, `interrupt()`/`interruptRespond()` for HITL, and built-in OpenTelemetry tracing.
- **Past winners validated Flutter** — Gemma Vision (1st place + AI Edge prize, Gemma 3n Impact Challenge) shipped a pure Flutter app with `flutter_gemma` + MediaPipe. Judges are familiar with the ecosystem.
- **Single codebase** — one Dart codebase for patient app, caregiver features, offline mode, and wearable (stretch). Eliminates the Python backend + React frontend + Flutter patient app three-way split.
- **Offline-first** — no server process needed. All inference, data, and agent logic on-device.

### Target stack

| Role | Python (current) | Dart (target) |
|---|---|---|
| Agent framework | LangGraph (StateGraph, conditional edges, interrupt/resume) | Genkit Dart (flows, tools, interrupts) |
| Data store | Kuzu (graph DB, HNSW vector index) | ObjectBox (entities, ToOne/ToMany relationships, HNSW vector search) |
| LLM inference | Ollama (Gemma 4 E2B) | flutter_gemma (Gemma 4 E2B via LiteRT) |
| Face embeddings | InsightFace (ArcFace ONNX via Python) | onnxruntime_flutter (same ArcFace ONNX model) |
| Face detection | InsightFace SCRFD | MediaPipe Face Detection (Flutter) |
| Speech I/O | N/A (web frontend) | speech_to_text + flutter_tts |
| Tracing | Langfuse (LangChain CallbackHandler) | OpenTelemetry (Genkit built-in) |
| API layer | FastAPI REST endpoints | N/A — all local, no server |
| Background jobs | APScheduler (Phase 7.5, not yet built) | workmanager / android_alarm_manager_plus |
| Notifications | N/A | flutter_local_notifications |
| State management | LangGraph SqliteSaver + custom session registry | ObjectBox + custom state persistence (same pattern, already hand-rolled) |

### Graph DB → ObjectBox mapping
At Zekra's scale (one family, 50–100 people, hundreds of memories), a graph database is architectural overkill. ObjectBox provides:
- **Entities** = graph nodes (Person, Photo, FaceDetection, Memory, Note, Reminder, Event, MedSchedule, MedLog)
- **ToOne / ToMany** = graph edges (OF_PERSON, HAS_FACE, HAS_MEMORY, SHARED_MEMORY, FOR_EVENT, FOR_MEDICATION, etc.)
- **HNSW vector search** = face embedding similarity (`nearestNeighborsF32()` with cosine distance on FaceDetection.embedding)
- **Relationships via Backlink** = bidirectional traversal (Person ↔ Photos, Memory ↔ People)

Multi-hop Cypher queries like `MATCH (p:Person)-[:HAS_FACE]->(f:FaceDetection) WHERE ...` become ObjectBox relationship traversals: `person.photos.map((p) => p.faces)`. At 50–100 people, this is trivially fast in-memory.

### LangGraph → Genkit mapping
- `StateGraph` → Genkit `defineFlow()` with Dart control flow (if/else, loops)
- Conditional edges → Dart `if`/`switch` statements inside the flow function
- `interrupt()` → Genkit `interrupt()` (pauses flow for external input)
- `Command(resume=)` → `interruptRespond()` / `interruptRestart()`
- `SqliteSaver` checkpointing → custom ObjectBox state persistence (already hand-rolled in Python via `ingest_sessions` table)
- Langfuse tracing → Genkit built-in OpenTelemetry

### Agent architecture preserved
The router-over-ReAct pattern (2026-04-12 decision) ports directly:
- Structured-output router → Genkit `generate()` with output schema
- Deterministic dispatcher → Dart `switch` on action name → Genkit `defineTool()` functions
- Bounded loop (MAX_HOPS=3) → Dart `for` loop in the flow
- Validate with feedback retry → same pattern in Dart
- Sanitize tool results → same pattern in Dart

### Open questions
1. **Caregiver dashboard** — the React frontend (`frontend/`) is replaced by caregiver views in the Flutter app. Scope TBD.
2. **Data migration** — one-time Python script exports Kuzu → JSON, Dart imports JSON → ObjectBox.
3. **Checkpointing gap** — Genkit doesn't persist flow state across process restarts like LangGraph's SqliteSaver. Mitigated: we already hand-roll state persistence via `ingest_sessions`; same pattern in ObjectBox.
4. **Background jobs** — APScheduler (Phase 7.5) replaced by `workmanager` or `android_alarm_manager_plus` for medication reminder materialization and Note decay pruning.

### Reference implementations
- **Gemma Vision** (TGTech06/gemma-vision) — 1st place Gemma 3n Impact Challenge. Pure Flutter, flutter_gemma, MediaPipe, speech_to_text, flutter_tts. No fine-tuning, won on UX + engineering. Speech service directly reusable.
- **Genkit Dart** — Google-official, v0.12.1, Apache 2.0. Flows, tools, interrupts, streaming, OpenTelemetry.
- **ObjectBox** — Production-ready on-device DB with HNSW vector search for Flutter. v4.0+.

### What stays the same
- ArcFace MobileFaceNet ONNX model — same `.onnx` file, same 512-dim embeddings
- Domain model — Person, Photo, FaceDetection, Memory, Note, Reminder, Event, MedSchedule, MedLog, Relationship
- Agent guardrails — clinical safety validation, banned phrases, confidence tiers, patient_visible filtering
- Fine-tuned LoRA adapters — Adapter 1 (care dialogue) + Adapter 2 (face verification), merged into base weights for LiteRT

## 2026-04-26: Patient/Caregiver dual-mode in a single Flutter app

### Decision
Both patient and caregiver experiences live in the same Flutter app on a single device — the patient's phone. Patient mode is the default and always-on; caregiver mode is gated behind a PIN (with optional biometric) and auto-locks back to patient mode after 5 minutes of inactivity. No second device, no peer-to-peer sync, no cloud account, no per-user OS profile. Resolves open question #1 ("Caregiver dashboard scope TBD") from the 2026-04-17 Dart-migration decision.

### Why
- **Realistic deployment for the target stage.** Mild-to-moderate dementia is where the literature evidence is strongest and where the patient can still operate the app meaningfully. In that scenario the patient owns the phone and uses it daily; the caregiver visits and edits during interactions. Two devices would force peer-to-peer sync (more complexity) or a cloud sync layer (breaks the offline-first guarantee). Single device, dual mode keeps the architecture honest.
- **Hidden boundary protects dignity.** The patient must never see settings, gear icons, account screens, or any visible "caregiver area you can't access." Per Kitwood's Malignant Social Psychology framework, visible-but-locked controls are themselves disempowering — they signal restricted ability. The caregiver entry point must be inconspicuous (e.g. long-press a neutral element + PIN), not a visible toggle.
- **Extends "never quiz, just tell" into the UI itself.** Patient mode requires no decisions, no remembered passcodes, no awareness of modes. The patient should never know there is a caregiver mode.
- **Builds on, doesn't override, prior decisions.** 2026-04-07 (zero-friction patient UX) established no patient-facing auth and a single-action interface. This decision adds the caregiver-side counterpart without touching the patient experience.

### Mode contract
- **Patient mode (default):** orientation home (date, today's reminders, next medication, who's coming), one warm "Who's with me?" recognition action, no settings, no menus, no back-navigation out of the home, voice-led where possible.
- **Caregiver mode:** full data management — People, Memories, Reminders, Meds, Activity. Distinct visual style from patient mode (different palette, denser layout) so the caregiver knows they are in admin context.
- **Entry:** long-press a neutral home-screen element → PIN prompt. Optional biometric shortcut via `local_auth`. No visible toggle in patient mode.
- **Exit:** explicit "Hand back to [patient name]" button, plus 5-minute inactivity auto-lock. Auto-lock is non-negotiable — a phone left on the counter must never remain in caregiver mode.
- **Handoff:** brief on-screen transition animation when switching modes, so the patient sees the phone visibly become "their" home. The handover is part of the experience, not a side effect.

### Out of scope
- OS-level kiosk modes (Android Lock Task, iOS Guided Access) — nice-to-have, not hackathon-critical.
- Multi-device sync, OS user profiles, per-user accounts.
- Threat-model-grade isolation. The PIN is gentle separation against accidental discovery and dignity protection, not adversarial security.

### Demo angle
The mode boundary is itself a story: *"Her daughter holds the corner, enters a PIN, adds yesterday's lunch photo, hands the phone back, and Mary's home returns. Nothing left her phone."* Hits ethics, accessibility, and tech credibility in one beat.

### References
- 2026-04-07 (Zero-friction patient UX) — patient-side principles this builds on
- 2026-04-17 (Full Dart migration) — resolves open question #1 on caregiver dashboard scope
- `docs/research-literature-review.md` — Kitwood's Person-Centred Care Framework, harms of testing recognition

## 2026-04-26: Reminders via flutter_local_notifications + upfront scheduling

### Decision
All reminder firing goes through `flutter_local_notifications` with `zonedSchedule(androidScheduleMode: exactAllowWhileIdle)`. Notifications are scheduled **upfront** when the caregiver creates or edits a `Reminder` or `MedSchedule` — typically a rolling 14-day window for recurring schedules — and topped up on app open. No `workmanager`, no `android_alarm_manager_plus`, no background Dart isolate. `Note` decay runs lazily inside query paths and at app open, not on a scheduled job. Replaces the originally-planned APScheduler approach (Phase 7.5, now obsolete) and the workmanager-based plan in the original Phase 8.

### Why
- **The OS scheduler is already the reliable mechanism.** Android `AlarmManager` (via `flutter_local_notifications` under the hood) and iOS `UNUserNotificationCenter` survive app close, doze mode, and reboot. Wrapping that in a Dart isolate via `workmanager` adds persistence, battery-policy, and IPC complexity for a problem the OS already solves.
- **Upfront scheduling fits a daily-use patient app.** A 14-day rolling window scheduled at MedSchedule creation, topped up whenever the patient or caregiver opens the app, is sufficient for the realistic usage pattern. The patient phone gets opened multiple times a day; topping up is free.
- **Simpler testing.** No fake clocks inside background isolates; materialization is deterministic in-process logic that's trivial to unit test.
- **Architectural consistency.** Keeps the "all on-device, no daemons" promise from the 2026-04-17 Dart migration — the only thing running outside the app is the OS notification queue, which is unavoidable and universal.

### What this gives up
- If the app is never opened for longer than the scheduled window (default 14 days), reminders past that horizon stop firing. Mitigated by the window length and by the daily-use pattern.
- `Note` decay only runs opportunistically (on query or app open), not on a strict schedule. For volatile (>24h) and slow_decay (>7d) categories this is acceptable — stale notes cause mild clutter, not harm.

### When to reconsider
- Evidence that patients regularly go >7 days without opening the app, or that medication adherence requires guaranteed materialization regardless of app activity. In that case, add `workmanager` for the materialization job only; notifications themselves still go through `flutter_local_notifications`.
- A future caregiver-on-different-device scenario, where the caregiver edits a schedule and the patient phone is offline. Currently out of scope (single-device deployment per 2026-04-26 dual-mode decision).

### References
- 2026-04-17 (Full Dart migration) — establishes the no-server, on-device constraint this builds on
- Supersedes Phase 7.5 (APScheduler) and the original workmanager-based Phase 8 plan

## 2026-04-27: People graph — atomic kinship edges, SELF-as-Person, graphview UX

### Decision

Model relationships between people in the patient's life as a **GEDCOM-style atomic-edge graph**:

- **Atomic edge types** stored in `RelationshipEntity`: `parent`, `spouse`, `sibling`, plus a flat non-kinship tag (`doctor`, `friend`, `neighbor`, `caregiver`). The `child` direction is just the inverse of `parent` — never stored, always derived.
- **Inverse pairs auto-generated** at write time: writing `parent(A, B)` also writes `child(B, A)`; writing `spouse(A, B)` also writes `spouse(B, A)`. Single transaction, single caregiver tap.
- **All other relations are derived at narrative time** via graph traversal — no LLM, no enum bloat, no stored "son-in-law" rows. `Mike --spouse--> Sarah --child--> SELF` traverses to "your son-in-law." `Layla --child--> Sarah --child--> SELF` traverses to "your granddaughter." Traversal lives in pure Dart (~40 lines for the depth-2 cases that cover ~95% of patient interactions).
- **The patient is a node in the graph**, not an external anchor. At onboarding completion, create one `PersonEntity` with `isSelf = true` mirroring the patient's name / preferredName / dateOfBirth from `PatientProfileEntity`. All `RelationshipEntity` edges live homogeneously between Person rows; traversal code never branches on "is this the patient." Face search continues to filter `isSelf` out (the patient never matches herself in identification).
- **`PatientProfileEntity` is retained** for onboarding-specific fields (`homeAddress`, `emergencyContactName/Phone/Relationship`, `description`) and for the dual-mode shell's "Hand back to {preferredName}" surface. A one-line sync hook keeps the SELF Person's name fields aligned when the caregiver edits the profile.
- **Visualization: `graphview` package** ([pub.dev](https://pub.dev/packages/graphview)). Tree layout (Buchheim-Walker), pan/zoom via InteractiveViewer, custom node-builder returns whatever Person card we want. Spouse-pair "═══" double-line is rendered by drawing the pair side-by-side as a composite node, not by extending `EdgeRenderer`. Confirmed not currently in `pubspec.yaml`; will be added in Phase 7.
- **Caregiver UX: proband-centered tap-to-edit** — pattern converged across Geni, Quick Family Tree, FamilySearch. SELF is pinned center on first open; tap any node → bottom sheet with that Person's card + "Add relative" → 4 buttons (Parent / Spouse / Child / Sibling) → either pick existing person or inline-create a new one (reuses the existing `PatientProfileForm` shape, minus the singleton fields).

### Rendering: composite spouse-pair nodes

`graphview`'s Buchheim-Walker tree layout assumes a strict parent-child hierarchy — every node has at most one parent. Spouses are an undirected lateral edge that breaks that assumption. Modelling spouse as just another edge would fork the couple into separate subtrees, leaving the visual `═══` line spanning the canvas at random angles. The fix is a graph-builder pre-pass that **collapses each married pair into one composite node** before handing the tree to `graphview`.

**Data model stays clean** — the underlying `RelationshipEntity` rows are unchanged (one symmetric `spouse` edge per couple, one `parent` edge per parent-child pair). The composite node is a *render-time* concept, not a stored entity.

**Pre-pass algorithm** (pure Dart, ~30 lines):
1. Walk every `spouse` edge. Group connected Persons into "couple units." A unit is either a single Person or a Person-pair.
2. For every `parent(X, child)` edge where `X` is in a couple unit with `Y`, the layout sees one parent edge from the unit to `child` (and renders both X and Y as parents). The two stored parent edges (X→child and Y→child if both are recorded) collapse into one visual one.
3. Children render as descendants of the unit, not as forked descendants of one or the other.
4. The SELF node participates in this exactly like any other Person — if the patient has a recorded spouse, the SELF unit is a pair.

**Composite widget shape**:

```
   ┌──────────┐  ═══  ┌──────────┐
   │  Sarah   │       │   Mike   │
   │ daughter │       │son-in-law│
   └────┬─────┘       └─────┬────┘
        └───────┬───────────┘
                │              ← one parent edge to children, drawn from
            ┌───┴───┐            the midpoint of the composite
            │ Ahmad │
            └───────┘
```

In Flutter terms: `CoupleNode` is a `Row(children: [PersonCard, SpouseConnector, PersonCard])`. `SpouseConnector` is a 24px-wide `SizedBox` with a horizontal stroke and a centered ring/heart glyph (low-saturation, never visually competing with the cards). Each `PersonCard` carries its own `GestureDetector` so tap disambiguation is automatic — `tap(Sarah)` opens Sarah's sheet, `tap(Mike)` opens Mike's.

**Edge cases**:
- *Single parents / unmarried adults*: unit degenerates to a lone `PersonCard`, no connector. Same widget, single child.
- *Same-sex couples*: zero special handling — the schema doesn't carry gender on `spouse`, so two cards joined by `═══` is the entire visual.
- *Person with no kinship at all* (e.g., a doctor): rendered standalone in a separate "Social" cluster panel below the kinship tree, not in the proband-centered layout.
- *Multiple recorded spouses across time* (current spouse + deceased prior spouse): v1 picks the most recent for the composite unit; the other renders as a standalone "Former spouse — Margaret (deceased)" card linked by a dashed line. Caregivers who don't enter prior spouses get the simple path. Flagged in *Out of scope* below as a follow-up if user research surfaces it.
- *Polyamorous / N≥3 partner units*: out of scope. Schema tolerates it; renderer doesn't.

**Why not extend `EdgeRenderer` to draw `═══`?** Two reasons. First, the layout engine still wouldn't know to keep spouses adjacent — a custom edge stroke would still be drawn across an arbitrary span of canvas if the spouses landed in distant subtrees. Second, child edges from married couples need to anchor at the *midpoint* between the two cards, which an edge renderer can't do without coupling tightly to the composite layout. Composite nodes solve both at once.

### Why

A controlled atomic vocabulary keeps the data programmatically queryable ("who else does Sarah connect to?", "show all of the patient's grandchildren") while the GEDCOM tradition supplies 30 years of UX precedent — every genealogy app uses the same "select relation type, pick relative" flow because users intuit it without instruction. Free-text relations would have been more flexible but unqueryable; a closed enum of 12+ named composite types (`son-in-law`, `niece`, `step-mother`) would have been queryable but redundant — every composite type is a derivation of the four atomic kinship edges plus the SELF anchor. Storing only atomic edges plus traversal-time derivation is the minimum-information model.

Patient-as-node was the alternative-considered call. Modeling the patient as an external anchor (referenced via `PersonEntity.relationship: "daughter"` strings) would save one row but force every traversal to special-case the proband, every UI to render the patient differently, and every face-search query to read from two schemas. SELF-as-Person costs one duplicated identity row and a single caregiver-edit sync line, and buys uniform traversal, uniform graph rendering, uniform face-search filtering. Worth the trade.

No LLM in the relationship layer at all. Adapter 2 still narrates *who* a face is at recall time, but *how that person relates to the patient* is computed by deterministic graph walks. The narrative becomes a render template over the traversal result, not a free-form generation. This keeps recall predictable and lets the Kaggle judges audit "the system always says X for relation Y" without re-running an LLM.

### Migration

Existing `PersonEntity.relationship` strings ("daughter", "doctor") become atomic edges from the SELF Person at the same time the graph view ships. One-time backfill at first launch of the graph-aware build:

- For each Person whose `relationship` parses to a kinship term (parent / child / spouse / sibling), write the atomic `RelationshipEntity(SELF, person, type)` plus its inverse, then clear the string.
- For non-kinship strings (doctor, neighbor), write a `RelationshipEntity(SELF, person, "non-kin", subtype: "doctor")` and clear the string.
- After the backfill window, the `Person.relationship` field is removed from the schema.

### Out of scope

- Half / step / adoptive distinctions. The atomic graph supports them via additional edge subtypes if we ever need them, but mild-to-moderate dementia patients don't typically need to distinguish "Sarah" from "step-Sarah." Add later if and only if user research surfaces the need.
- Multi-tree / blended-family pivots (e.g., the patient's late spouse's children from a previous marriage). Currently every relation routes through SELF; the graph supports arbitrary cycles already, this is a UX concern not a data-model one.
- Date-bounded relations ("married 1985–2002"). `RelationshipEntity` has no temporal validity. If we add it later, a `validFrom` / `validUntil` pair is the obvious extension.

### References

- 2026-04-26 (Patient/Caregiver dual-mode) — establishes `PatientProfileEntity` which this builds on
- 2026-04-05 (Graph Schema Design) — earlier graph-schema thinking, superseded by the atomic-edge model here
- [graphview – pub.dev](https://pub.dev/packages/graphview) — chosen visualization package
- [Geni – How do I add someone to my tree?](https://help.geni.com/hc/en-us/articles/229703087-How-do-I-add-someone-to-my-tree) — UX pattern reference
- GEDCOM specification — atomic-edge data model reference (the genealogy world's de-facto standard)

## 2026-04-26: Agent tool surface — seven tools, `get_help` 3-step ramp, NL `trigger_at`

### Decision

The patient-facing chat agent exposes **seven tools** (down from twelve), a single source of truth at [backend/agent/tool_schemas.py](../backend/agent/tool_schemas.py) consumed by both the Flutter runtime and the fine-tune data generator: `make_note`, `lookup`, `check_meds`, `today_summary`, `get_memories`, `get_help`, `create_reminder`. `identify_person` stays reserved for the image-bypass path but is intentionally absent from the LLM-visible catalogue.

- **Drop `find_person`, `get_person_profile`, `list_people`, `get_events`, `get_reminders`** — all five collapse into the remaining tools without information loss. `get_memories(person_name)` does fuzzy lookup + memory recall in one shot, and `today_summary` covers the agenda surface end-to-end. Fewer choices = a more reliable router on a 2B model.
- **`get_memories` takes `person_name`, not `person_id`.** A patient says "tell me about Sarah," not "tell me about person_id 7afd". The dispatcher fuzzy-matches: ObjectBox / Kuzu `CONTAINS` first, then a per-token fallback so phrases like "uncle ahmad" still resolve. Multiple-match cases return an ambiguity string the reply layer can disambiguate.
- **`create_reminder(trigger_at: natural_language)`.** The model passes the patient's words through verbatim ('5pm', 'tomorrow morning', 'in 2 hours'); date math happens deterministically in dispatch. Flutter uses [chrono_dart](https://pub.dev/packages/chrono_dart); Python uses [dateparser](https://pypi.org/project/dateparser/). Letting a 2B model produce ISO-8601 timestamps cost us silent off-by-day errors during pilot v2 — pulling the math out of the LLM resolved them.
- **`get_help` is a 3-step protocol, not a single phone-number dump.** Step 0 (*presence*) acknowledges the feeling without solving. Step 1 (*reflect*) mirrors and asks one open question. Step 2 (*caregiver*) reads the saved phone verbatim. State lives in a `HelpProtocolState` cursor on the `ChatAgent`, reset when a new Gemma session starts. Grounded in DAWN Method validation therapy (see [docs/research-literature-review.md](research-literature-review.md)) — going straight to the phone when a patient says "I'm scared" reads as cold and skips the part patients most need.
- **`Now:` and `Location:` blocks are baked into the system prompt at session start**, not appended per-turn. flutter_gemma's `InferenceChat` is created once; restarting it per turn fights the library's session caching. The chat tab calls `buildSystemPrompt(now, location, caregiverPhone)` at `startSession` time and we restart the session when context drifts (date roll-over or location change). `Location:` defaults to `unknown` until Phase 9 wires Wi-Fi/GPS inference.
- **`caregiverPhone` is a separate field on `PatientProfileEntity`** from `emergencyContactPhone`. The caregiver is the person living with / managing the patient; the emergency contact is the medical-escalation route. They overlap for some families and not others; conflating them would surface the wrong number in the wrong context.

### Why not the previous twelve-tool surface

Pilot v2 of the fine-tune data showed Gemma 4 E2B routing reliably on `make_note` / `today_summary` but mis-selecting between `find_person` / `get_memories` (~20% confusion in router examples). The old surface forced the model to pick the right step in a multi-step lookup ("find the person, then fetch their profile, then get memories") — a chain a 2B model handles unreliably. Folding all of that behind `get_memories(person_name)` removes the chain at the model surface and pushes it into deterministic dispatch.

### References

- [backend/agent/tool_schemas.py](../backend/agent/tool_schemas.py) — source of truth, consumed by `tokenizer.apply_chat_template(tools=...)` for fine-tune generation and by `flutter_gemma.createChat(tools: ...)` at runtime
- [chrono_dart – pub.dev](https://pub.dev/packages/chrono_dart) — Dart natural-language datetime parser
- [dateparser – PyPI](https://pypi.org/project/dateparser/) — Python equivalent
- 2026-04-12 (Router-over-ReAct) — establishes the structured-output dispatch model that this surface plugs into
- DAWN Method (validation therapy) — the source for the presence → reflect → caregiver ramp in `get_help`

## 2026-04-28: Mapbox over Nominatim/Google for caregiver address picking

### Decision

The caregiver "Add by address" flow uses **Mapbox** for both forward-geocoding autocomplete and the static-map confirmation thumbnail. Tap-to-open hands off to the platform maps app via `url_launcher`; no interactive map SDK in v1.

### Why not Nominatim alone

Nominatim is free with no key, and Phase 9's calendar-driven Place inference still uses it (server-side, batch, with the 1 req/sec cap). For *interactive* caregiver typing, the 1 req/sec hard cap makes autocomplete feel broken — a caregiver typing "Dr. Samir" generates a request per keystroke and gets throttled within the first word. Photon (komoot) lifts the rate cap but has no SLA and weaker business-name coverage.

### Why not Google Places

Better business-name results (the typeahead recognises "AUB Medical Center" before you finish typing), but Google requires a billing account on file even within the $200 monthly credit. For a hackathon project we don't want the friction of caregivers needing to set up Cloud Billing, and we don't want the team's credit card sitting behind a token that ships in builds.

### Why Mapbox

100k forward-geocoding calls + 50k static-image calls per month on the free tier, **no billing account required**, single token for both endpoints, autocomplete UX that's good enough for addresses and acceptable for businesses. Phase 9's Nominatim path stays — it runs server-side over a known list of calendar-event locations, where 1 req/sec is fine and the alert_system_leb pattern already exists.

### Token handling

Public token (`pk....`) supplied at build time via `--dart-define=MAPBOX_PUBLIC_TOKEN=...`. The `deploy_pixel.sh` script forwards the host env var; missing token leaves "Add by address" disabled with a clear message but doesn't break "Mark current location."

### References

- [Mapbox Geocoding API v6 – pricing](https://www.mapbox.com/pricing#geocoding) — free tier scope
- [alert_system_leb/backend/components/geocoder/nominatim.py](../alert_system_leb/backend/components/geocoder/nominatim.py) — the server-side Nominatim path Phase 9 will reuse
- 2026-04-26 (Agent tool surface) — describes the `Location:` system-prompt block this Places data feeds into

## 2026-04-29: Gemma 4 IT tool calling — parse the native wire format ourselves

### Context

The Zekra agent on Pixel runs Gemma 4 IT (`.litertlm` bundle) through `flutter_gemma 0.14.0`. Tool calling didn't work end-to-end on first integration: the model emitted prose for everything, including clear distress triggers that should have fired `get_help`. This was on base E4B-IT (no Zekra fine-tune for chat — only the face-recognition adapter is trained).

Tracing the stack: Gemma 4 IT was *trained* for tool calling. Its tokenizer has dedicated tool tokens (`<|tool_call>`, `<tool_call|>`, `<|tool_response>`, `<|tool>`, `<tool|>`, `<|"|>`) baked in, the bundle's `llm_metadata.pb` carries a Gemma-4 jinja chat template that references those tokens, and the LiteRT-LM C++ runtime parses tool calls correctly when given a tools catalog via `litert_lm_conversation_config_create(..., tools_json, ...)`.

But `flutter_gemma 0.14.0`'s Dart layer doesn't fully wire the path: it added `toolsJson` on the input side (FFI accepts a tools catalog) yet the response handler still text-parses with `JsonFunctionCallFormat`, which only recognises Gemma-3-style `<tool_code>JSON</tool_code>` blocks. Issue [#228](https://github.com/DenisovAV/flutter_gemma/issues/228) requesting Gemma-4 tool-call parsing was closed "Not planned". The injected one-time tools-instruction also actively biases against tool emission ("ONLY call when explicit command, regular conversation respond normally"), which mismatches an emotional-support agent.

### Decision

Parse Gemma 4's native wire format ourselves in [`flutter/lib/agent/chat_flow.dart`](../flutter/lib/agent/chat_flow.dart). flutter_gemma stays at the published `^0.14.0` — no fork, no path dependency. The system prompt also explicitly tells the model the wire format and overrides the framework's "regular conversation" bias for Zekra-specific triggers.

### Why not patch flutter_gemma

A vendor fork would mean owning a flutter_gemma patch indefinitely, or until upstream merges. With #228 closed "Not planned" and three weeks to the hackathon deadline, betting on upstream review is not viable. The proper upstream contribution is also a different, larger fix (FFI structured-call receive path, not another text-parser) and worth doing properly post-deadline.

### Why not switch to FunctionGemma 270M

`ModelType.functionGemma` in flutter_gemma is for the FunctionGemma 270M model (a Gemma-3 variant) and uses a different chat template and wire format. Setting `modelType: functionGemma` while running a Gemma 4 bundle double-wraps turn markers and applies the wrong wire-format parser. The model name "Gemma 4" and the enum `ModelType.functionGemma` are not interchangeable, despite plausible-looking AI-generated snippets that conflate them.

### Why intercept-and-parse

- Zero impact to the upstream library: when flutter_gemma eventually ships proper Gemma-4 support, our parser becomes a no-op and we delete it.
- Easy iteration: the wire format details (asymmetric brackets `<|tool_call>` open vs `<tool_call|>` close, the `<|"|>VALUE<|"|>` string-quote token) are all in our regex, one file, easy to adjust as we learn what Gemma 4 actually emits.
- Our parser is a clean prototype for the proper upstream PR (read structured `tool_calls` from `LiteRtLmJsonResponse` over FFI), if we choose to contribute after the May 18 deadline.

### Trust order

System prompt > tool descriptions > tool results.

The system prompt now carries the patient block (preferredName, description, homeAddress) and `Now:` / `Location:` ground truth. Identity and orientation questions ("who am I?", "where am I?") are answered directly from this block — `lookup` is reserved for stored notes about objects/routines, and `get_help` is reserved for genuine distress. Caregiver phone is intentionally NOT in the system prompt so the model can't shortcut around the `get_help` 3-step ramp; it surfaces only via `STEP=caregiver`.

### References

- [LiteRT-LM Cross-Platform C++ API](https://ai.google.dev/edge/litert-lm/cpp) — confirms the bundle's embedded jinja drives native tool parsing
- [Bring agentic skills to the edge with Gemma 4](https://developers.googleblog.com/bring-state-of-the-art-agentic-skills-to-the-edge-with-gemma-4/) — Google's positioning that Gemma 4 has on-device tool calling
- [flutter_gemma issue #228 (closed: Not planned)](https://github.com/DenisovAV/flutter_gemma/issues/228) — upstream stance on Gemma-4 wire format support

## 2026-05-03: Caregiver dashboard CRUD is form-driven, not chat-driven

### Context

The caregiver shell ([`flutter/lib/ui/shell/caregiver_shell.dart`](../flutter/lib/ui/shell/caregiver_shell.dart)) shipped with four placeholder tabs (Memories / Reminders / Meds / Activity) since Phase 5. Patient-side reads in [`today_tab.dart`](../flutter/lib/ui/patient/today_tab.dart) already pull from `ZekraStore` and the Phase 8 reminder/notification plumbing is in place — the only missing piece was UI for the caregiver to *create* the data.

Two surfaces could carry caregiver CRUD: dedicated forms inside the shell, or chat tools (the existing `create_reminder` agent tool already writes reminders).

### Decision

Forms inside the shell. The four placeholder tabs become full CRUD screens — Memories with multi-person tagging, Reminders with optional event/medication links, Meds wired to `MedScheduleMaterializer`, Activity as a read-only feed. Chat tools stay for patient-side ad-hoc adjustments (the patient can still say "remind me to call Sarah tomorrow") but the caregiver workflow is forms-first.

### Why not chat-first

Bulk caregiver setup (a week of medications, a list of upcoming appointments) is faster and more reliable as form input than dictation. Voice/typed dictation through the agent has higher error rates on dose times, recurring schedules, and multi-person memory tagging — exactly the cases where caregivers do bulk entry.

### Out of scope

- **Events tab** as a top-level surface — deferred to Phase 9 Google Calendar sync, where Events arrive automatically. The Reminders form supports `FOR_EVENT` linking when an `EventEntity` already exists.
- **Place picker on creation forms** — blocked on a `placeUid` field on Event/Reminder/Memory schemas (see [TODO.md Phase 7 Places sub-section](../TODO.md)).
- **Photo attachment on Memories** — patient-facing memory recall already works without per-memory photos (faces come from `PersonEntity` photos via face match). Worth adding before submission if time allows.
- **Patient-app-usage telemetry + face-recognition history** in Activity — neither is modeled today; Activity v1 ships what `ZekraStore` already records.

## 2026-05-15: SFT pipeline reproducibility restored

### Context

`colab-upload/sft.jsonl` (3,998 rows) and `colab-upload/sft_balanced.jsonl` (1,814 rows) — the inputs to the Adapter 1 SFT run — had drifted into a hand-augmented state that `scripts/build_all_sft.sh` could no longer rebuild. Three classes of drift, documented in `project_sft_pipeline_fragile.md` and `project_runtime_corpus_drift.md`:

1. **Missing pipeline steps.** `scripts/zekra_polish_v10.py` (doctrine cleanup) existed but was never called by `run_polish_pipeline.sh`. Five May-11 splice scripts (`mark_reminder_done_splice`, `md_reply_diversify_fix`, `dk6_regen_reply_fix_and_splice`, `dk6_phone_splice`, `doctrine_hand_fix_2026_05_11`) plus the two `where_am_i_*` scripts were hand-run post-hoc and never wired in.
2. **300 hand-authored gap-fill rows had no generator.** Prefixes `CG_`, `W_func_`, `MD_paraphrase_`, `MD_struct_`, `TMA_family_`, `TMA_struct_`, `CM_paraphrase_`, `ID_doctrine_` existed only inside `colab-upload/sft.jsonl`. A pipeline restart from `data/sft_v2/sft.final.v2.jsonl` would silently lose them.
3. **`resync_sft_system_prompts.py` was broken.** Commit `e757d62` (2026-05-15) moved the runtime system prompt out of an inline Dart triple-quote in `flutter/lib/agent/prompts.dart` into `flutter/assets/prompts/system.md`, behind `PromptLoader`. The resync regex `re.search(r"return '''\n(.*?)\n''';", ...)` no longer matched. Separately, the runtime's `_formatPatientBlock` injects a `Home: <addr>` line per [[project_home_address_required]] that zero corpus rows contained.

### Decision

Restore reproducibility by wiring the missing steps + writing a seed file for the gap-fill rows + rewriting the resync script. Specifically:

- `scripts/extract_gap_fill_seed.py` snapshots the 300 gap-fill rows out of the canonical corpus into `data/sft_v2/gap_fill_seed.jsonl` (tracked in git, deterministic sort).
- `scripts/append_gap_fill_seed.py` appends the seed into the in-progress corpus between v9 and v10, erroring on `(scenario_id, patient)` collisions.
- `scripts/run_polish_pipeline.sh` now chains v3 → v9 → gap-fill seed → v10 → md_reply_diversify_fix → mark_reminder_done_splice → where_am_i_splice → where_am_i_doctrine_fix → doctrine_hand_fix_2026_05_11 → dk6_regen_reply_fix_and_splice → dk6_phone_splice → MS19 → religious-phrase. The dead `zekra-sft-3.zip` re-zip block at the end of the shell script is removed — `build_sft_zips.py` produces `zekra-sft-6.zip` + `zekra-sft-6b.zip` correctly.
- `scripts/resync_sft_system_prompts.py` reads `flutter/assets/prompts/system.md` directly, escapes `{`/`}` for Python `.format()`, then rewrites the two known placeholders (`{{now}}` → `{now}`, `{{patient_block}}` → `\n\n## Patient\n{name}. {description}\nHome: {home_address}`). The `Home:` line is now part of every corpus row's system message, matching what the runtime ships.

The reproducibility test (`bash scripts/build_all_sft.sh`) now produces a stable artifact: 3,936 rows, md5 `c695cedc02db2fb5b8b495368ec887eb`. The canonical pre-fix artifact was 3,998 rows / md5 `8574f126281cb2eb1971826494dec88c`. The 62-row gap traces to ~108 rows generated by three orphan probe runs (`data/probe_runs/1778556408_jobmode`, `1778620774_jobmode`, `1778620967_jobmode`) — the convert-and-splice scripts for those probes were never committed and remain unwired. Those scenarios are listed under "remaining drift" below for a follow-up pass; the gap-fill seed covers the rest. Per [[reference_gemma4_e2b_sft_best_practices]] the broader Adapter 1 corpus story stays on track.

### What's intentionally different from the canonical artifact

- **`Home:` line is added to every system message.** This is the runtime drift fix from `project_runtime_corpus_drift.md` and is the right outcome — the model now trains on the prompt shape it actually sees in production.
- **3,936 rows vs 3,998.** 62 rows missing trace to orphan probe runs whose splice scripts were never committed (see "remaining drift" below). Reproducing them would require authoring new corpus content, which is out of scope for this pass per `feedback_no_offloaded_corrections.md`.
- **`build_sft_balanced.py` resamples** — the chitchat / make_note / tell_me_about caps are diversity-aware random samples (no fixed seed), so the balanced row count and md5 differ run-to-run within the cap. Cap'd categories (chitchat 350, make_note 180, tell_me_about 200, …) are stable; uncapped tail (check_meds 108, where_am_i 56, mark_reminder_done 28, functionalities 20) is fully included.

### Remaining drift (deferred)

164 (scenario_id, patient) pairs present in the pre-fix canonical aren't reproduced by the new pipeline. 104 of those trace to the three orphan probe runs above; the other 60 trace to even older probe runs (`1778390039_jobmode`, `1778560921_jobmode`, …) and similarly lack a committed splice script. Surfaced here so they aren't silently lost on the next training-data iteration. Either re-derive each probe via `scripts/build_sft_corpus.py <probe>/results.jsonl` + a per-probe splice rule, or fold them into a successor `data/sft_v2/probe_followup_seed.jsonl` if their content is still wanted.

### References

- [scripts/extract_gap_fill_seed.py](../scripts/extract_gap_fill_seed.py)
- [scripts/append_gap_fill_seed.py](../scripts/append_gap_fill_seed.py)
- [scripts/run_polish_pipeline.sh](../scripts/run_polish_pipeline.sh)
- [scripts/resync_sft_system_prompts.py](../scripts/resync_sft_system_prompts.py)
- `project_sft_pipeline_fragile.md` + `project_runtime_corpus_drift.md` in agent memory


## 2026-05-15: Splice SP_Tokenizer from base, never `add_hf_tokenizer` for Gemma 4 LiteRT-LM exports

### Decision

When building a `.litertlm` bundle from a LoRA-merged Gemma 4 checkpoint, the tokenizer section must come from base verbatim — extracted as bytes and inserted as `data_type=schema.AnySectionDataType.SP_Tokenizer`. Do not call `builder.add_hf_tokenizer(tokenizer.json)`, even when Unsloth's `save_pretrained_merged` writes a valid `tokenizer.json` next to the merged checkpoint.

Applies to: `notebooks/merge_care_dialogue_lora_e2b.ipynb`, `notebooks/merge_care_dialogue_lora.ipynb`, any future merge-and-rebundle notebook.

### Context

`add_hf_tokenizer` writes a zlib-wrapped `HF_Tokenizer_Zlib` section. Base Gemma 4 bundles ship `SP_Tokenizer` (SentencePiece, ~4.7 MB on E2B). The two encode the same vocabulary, but their on-the-wire ID sequences for the same input differ — whitespace handling, special-token boundaries, and merge rules diverge. The LoRA-merged `prefill_decode` was trained against the base SP vocabulary, so feeding it HF-tokenized IDs at runtime produces token-distribution salad in output: half-formed `<|tool_call>` envelopes, mixed-language token spam, emoji walls. The pathology is identical across every quantization recipe because the bug is upstream of quantization.

The two sibling scripts that already worked (`scripts/rebuild_care_bundle.py`, `scripts/splice_lora_into_base.py`) had inline comments documenting exactly this trap. The merge notebook diverged from the proven pattern when it was first written and the failure mode wasn't surfaced until a fresh on-device probe.

### What this commits us to

- The merge notebook's `_WANTED` map gains `"SP_Tokenizer": "sp_tokenizer.bin"`; `extract_base_sections` resolves it by `dtype_name` (no `model_type` kv on tokenizer sections); `build_custom_bundle` appends the raw bytes via the private `_SectionObject` path with `data_type=SP_Tokenizer`. The `add_hf_tokenizer` call is removed.
- `scripts/splice_lora_into_base.py --from-base ... SP_Tokenizer` is the official salvage path for any already-exported broken bundle.
- A new bundle is not considered "ready" until `python notebooks/inspect_litertlm.py <bundle> | head -8` shows `[1] SP_Tokenizer (4.7 MB)`. This is the validation gate that should have caught the original break.

### Companion analysis

Byte-level measurements, on-device verification logs, and the separate quant-recipe gap analysis (base uses INT2/INT4/INT8 mixed; our exports are uniform-bit-width and ~3× larger — partially recipe, partially structural) surfaced during the same investigation.



## 2026-05-19: Per-license HF repo split for post-hackathon publication

### Decision

Post-hackathon model artifacts publish to **two separate HuggingFace repos** instead of one. The original Kaggle submission repo (`amaniee/zekra-memory-assistant`) is left untouched as the submission record.

- `amaniee/zekra-care-companion-model` — the Gemma 4 LoRA-merged `.litertlm` bundle. License: **Gemma Terms of Use**.
- `amaniee/zekra-face-embedder` — the ArcFace ONNX face-embedder. License: **CC BY-NC 4.0** (non-commercial research only).

The Flutter `ModelDownloader` is updated to take a per-asset `repoBase` so each artifact downloads from its own repo at first launch.

### Context

The two artifacts derive from upstream models with materially different licenses:

- The Gemma 4 base is licensed under the Gemma Terms of Use — commercial use permitted with conditions.
- The face embedder is a fine-tune of InsightFace `buffalo_l`, whose pretrained weights are released for **non-commercial research purposes only**. The fine-tune is a derivative work and inherits that restriction.

Colocating them in a single HF repo with a single `license:` header in the model card implicitly mis-licenses one of the two. The deadline rush at hackathon submission time meant both files landed in `amaniee/zekra-memory-assistant` without separate license headers. Post-hackathon, the per-license split makes the licensing explicit and independently verifiable per artifact.

Splitting also helps independent cadence: the face embedder rarely updates (83 MB, stable), the language bundle re-publishes every training iteration (GB-scale, frequent). Separate repos mean republishing the language model doesn't bump the embedder's revision.

### What this commits us to

- The submission artifact at `amaniee/zekra-memory-assistant` is **never modified** — the v0.1.0-hackathon APK references that URL, and altering the bundle would alter the submission record.
- New Zekra releases (v0.2.0 onward) point at the per-license repos.
- Each new HF repo carries a `README.md` with proper license metadata, upstream attribution, and intended-use scope (drafted at `colab-upload/hf-readmes/`).
- Commercial deployment of Zekra requires either licensing the face embedder from InsightFace or training a replacement embedder from a commercially-permitted base.
