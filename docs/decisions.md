# Architecture Decision Log

Decisions made during development, with reasoning. Used as source material for the Kaggle writeup.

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
