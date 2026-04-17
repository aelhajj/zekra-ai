# Resources & References

All sources, tools, papers, and links used in this project. For the Kaggle writeup and citation.

## Competition

- **Gemma 4 Good Hackathon**: https://kaggle.com/competitions/gemma-4-good-hackathon
- **Deadline**: May 18, 2026 at 11:59 PM UTC
- **Prize pool**: $200,000 (Main $100K, Impact $50K, Special Technology $50K)
- **Tracks**: Main Track, Impact Track (Health & Sciences), Special Technology (Ollama, Unsloth, etc.)

### Submission Requirements
1. Kaggle Writeup (max 1,500 words)
2. Public video (3 min max, on YouTube)
3. Public code repository
4. Live demo (publicly accessible, no login)
5. Media gallery with cover image

### Judging Criteria
| Criterion | Points |
|-----------|--------|
| Impact & Vision | 40 |
| Video Pitch & Storytelling | 30 |
| Technical Depth & Execution | 30 |

### All Tracks

**Main Track** ($100K pool): $50K / $25K / $15K / $10K — best overall projects

**Impact Track** ($50K):
- Health & Sciences ($10K) — "Bridge the gap between humans and data. Build tools that accelerate discovery or democratize knowledge."
- Global Resilience ($10K) — offline edge-based disaster response, climate mitigation
- Future of Education ($10K) — multi-tool agents that adapt to the individual
- Digital Equity & Inclusivity ($10K) — "linguistic diversity, intuitive interfaces, tools that help close the AI skills gap"
- Safety & Trust ($10K) — transparency, reliability, grounded and explainable AI

**Special Technology Track** ($50K):
- Cactus ($10K) — "best local-first mobile or wearable application that intelligently routes tasks between models"
- LiteRT ($10K) — "most compelling and effective use case built using Google AI Edge's LiteRT implementation of Gemma 4"
- llama.cpp ($10K) — "best innovative implementation of Gemma 4 on resource-constrained hardware"
- Ollama ($10K) — "best project that utilizes and showcases the capabilities of Gemma 4 running locally via Ollama"
- Unsloth ($10K) — "best fine-tuned Gemma 4 model created using Unsloth, optimized for a specific, impactful task"

Note: "Projects are eligible to win both a Main Track Prize and a Special Technology Prize."

### Tracks Zekra qualifies for
- **Main Track** ($50K-$10K) — best overall
- **Health & Sciences** ($10K) — Alzheimer's care, directly fits
- **Digital Equity & Inclusivity** ($10K) — multilingual (Arabic+), dementia-friendly accessible UI, bridging cognitive barriers
- **LiteRT** ($10K) — PWA running Gemma 4 E2B on-device via MediaPipe/LiteRT
- **Ollama** ($10K) — hub mode runs Gemma 4 locally via Ollama
- **Unsloth** ($10K) — fine-tuned Gemma 4 for care dialogue + face verification

Considered but not pursuing:
- **Cactus** ($10K) — would require native mobile app (React Native/Kotlin) instead of PWA, conflicts with LiteRT path
- **llama.cpp** ($10K) — Ollama uses llama.cpp under the hood but we're not using it directly
- **Safety & Trust** ($10K) — our guardrails work is strong but the track seems more about AI safety frameworks broadly

## Models

- **Gemma 4 E2B**: https://huggingface.co/google/gemma-4-E2B-it — 5.1B total params, 2.3B active, multimodal (vision + audio), 128K context, Apache 2.0
- **Gemma 4 model card**: https://ai.google.dev/gemma/docs/core/model_card_4
- **Gemma 4 HuggingFace blog**: https://huggingface.co/blog/gemma4 — PLE architecture, function calling, multimodal, fine-tuning with Unsloth
- **Gemma 4 function calling guide**: https://ai.google.dev/gemma/docs/capabilities/text/function-calling-gemma4
- **Gemma 4 naming guidelines**: https://ai.google.dev/gemma/docs/core/model_card_4

## Tools & Libraries

- **KGLite 0.6.18**: https://github.com/kkollsga/kglite — embedded graph DB, Rust core, Cypher, vector search
- **LangGraph**: https://github.com/langchain-ai/langgraph — agent orchestration
- **LangChain**: https://github.com/langchain-ai/langchain — tool definitions, prompts
- **Ollama**: https://ollama.com — local LLM inference
- **FastAPI**: https://fastapi.tiangolo.com
- **Langfuse**: https://langfuse.com — LLM observability (cloud-hosted in EU/US, MIT-licensed core, native LangChain callback handler). Used for agent tracing: prompts, tool calls, model decisions, timing.
- **Unsloth**: https://github.com/unslothai/unsloth — fine-tuning (planned)

## Alzheimer's / Dementia Research

Full literature review: see `docs/research-literature-review.md`

### Comparable Systems (Face Recognition + Memory for Dementia)

- **I-Remember** (Tunisia, face recognition for Alzheimer's, Microsoft Face API): https://news.microsoft.com/europe/features/i-remember-an-app-that-helps-people-with-alzheimers-recognize-faces-using-ai/
- **Memory Lane** (CNN embeddings + NLP, SoftwareX 2025): https://www.sciencedirect.com/science/article/pii/S2352711025002493
- **MedaCareLLM / CareYaya smart glasses** (face recognition + LLM): https://healthcare-digital.com/technology-and-ai/careyayas-medacarellm-ai-glasses-support-dementia-patients
- **GoodTimes** (AI photo album + Neo4j KG, JMIR Aging 2024): https://pmc.ncbi.nlm.nih.gov/articles/PMC10848130/
- **DEMENTIA-PLAN** (dual KG + RAG agent, arXiv 2025): https://arxiv.org/html/2503.20950v1
- **Emobook** (digital life story book app, MobileHCI 2020): https://dl.acm.org/doi/10.1145/3406324.3410717
- **Timeless** (AI face recognition app for dementia): https://www.aplaceformom.com/caregiver-resources/articles/dementia-apps

### Clinical Evidence — Reminiscence Therapy Safety & Efficacy

- **Cochrane Review: Reminiscence therapy for dementia** (Woods et al., 2018) — 22 RCTs, no adverse effects: https://www.cochranelibrary.com/cdsr/doi/10.1002/14651858.CD001120.pub3/full
- RT meta-analysis: depression, self-esteem, socialization (Huang et al., 2015): https://pubmed.ncbi.nlm.nih.gov/26432630/
- RT meta-analysis: cognition and depression (Lök et al., 2019): https://pubmed.ncbi.nlm.nih.gov/30246408/
- Individual life review: stronger effects than group RT (Subramaniam & Woods, 2012): https://pubmed.ncbi.nlm.nih.gov/22550983/
- RT benefits for caregivers (O'Philbin et al., 2018): Cochrane abridged review

### Reality Orientation, Validation Therapy & Risks of Memory Confrontation

- Reality orientation vs validation therapy (PubMed): https://pubmed.ncbi.nlm.nih.gov/8509612/
- Reality orientation for dementia — Cochrane: https://pubmed.ncbi.nlm.nih.gov/11034699/
- Systematic evidence review of non-pharmacological interventions (NCBI): https://www.ncbi.nlm.nih.gov/books/NBK54976/
- Person-centred care: Kitwood reconsidered (PubMed): https://pubmed.ncbi.nlm.nih.gov/26463810/
- Malignant Social Psychology in dementia care: https://brainhealth.org.uk/?page_id=921
- DAWN Method — dementia and not recognizing family: https://thedawnmethod.com/dementia-and-not-recognizing-spouse-or-family/
- Alzheimer's Association — communication guidelines: https://www.alz.org/help-support/caregiving/daily-care/communications
- NIA — do's and don'ts of communication: https://www.nia.nih.gov/health/alzheimers-changes-behavior-and-communication/dos-and-donts-communicating-person-who-has
- Using photos in person-centered dementia care (GuideStar): https://guidestareldercare.com/blog/using-photos-in-person-centered-dementia-care
- Power of photos for dementia care (Alzheimer's Texas): https://www.txalz.org/blog/powerofphotos/
- Face recognition deficits in Alzheimer's (PMC): https://pmc.ncbi.nlm.nih.gov/articles/PMC7779478/
- Therapeutic fibbing in dementia care (DailyCaring): https://dailycaring.com/why-experts-recommend-lying-to-someone-with-dementia/
- On telling truth to dementia patients (PMC): https://pmc.ncbi.nlm.nih.gov/articles/PMC1071151/

### Reminiscence Therapy & Life Story Books

- Reminiscence therapy for Alzheimer's — literature review (PubMed 2020): https://pubmed.ncbi.nlm.nih.gov/31984570/
- Systematic review: technology for reminiscence therapy (Sage 2014): https://journals.sagepub.com/doi/10.1177/1090198114537067
- Digital reminiscence therapy meta-analysis (BMC Neurology 2026): https://link.springer.com/article/10.1186/s12883-026-04759-y
- Life Story Books systematic review (Cambridge Core): https://www.cambridge.org/core/journals/international-psychogeriatrics/article/life-story-books-for-people-with-dementia-a-systematic-review/D1FC858652BD40FC5551356474AEC368
- Life Story Books updated review 2018-2023 (ScienceDirect): https://www.sciencedirect.com/science/article/abs/pii/S1064748124001246
- Digital Life Story Books for sense of self (Tandfonline 2024): https://www.tandfonline.com/doi/full/10.1080/03601277.2024.2383830
- VR reminiscence therapy and cognition (Tandfonline 2021): https://www.tandfonline.com/doi/full/10.1080/23311908.2021.1968991
- AI in reminiscence therapy — systematic review protocol (medRxiv 2025): https://www.medrxiv.org/content/10.1101/2025.09.21.25336299v1.full

### Design Guidelines (Dementia / Cognitive Impairment UX)

- **AbilityNet "Designing for Dementia"** (comprehensive guidelines): https://abilitynet.org.uk/factsheets/designing-dementia
- Technology usability for dementia — concept analysis (PMC 2024): https://pmc.ncbi.nlm.nih.gov/articles/PMC11255540/
- Mobile app design for older adults — systematic review (PMC 2025): https://pmc.ncbi.nlm.nih.gov/articles/PMC12350549/
- Design guidelines for mobile apps for older adults (JMIR 2023): https://mhealth.jmir.org/2023/1/e43186

### Face Recognition & Elderly

- Deep learning FER for elderly — systematic review (arXiv 2025): https://arxiv.org/html/2502.02618v1
- AI emotion recognition in dementia — scoping review (ScienceDirect): https://www.sciencedirect.com/science/article/abs/pii/S1568163725003216
- Smart glasses for cognitive impairment — scoping review (JAMDA 2025): https://www.jamda.com/article/S1525-8610(25)00348-2/fulltext

### Gap Analysis — Systematic Reviews (2025–2026)

These reviews collectively validate Zekra's positioning — no existing system combines face matching, knowledge graphs, warm narrative retrieval, and patient-facing design.

- **Wearable Tech, Smart Homes & Apps for Dementia Self-Management** — JMIR 2025 systematic review. 75% of studies serve caregivers, only 21% investigate tools used directly by patients. Adaptive memory aids "underrepresented." Only 8% addressed privacy/ethics. Only 17% described user training. https://pmc.ncbi.nlm.nih.gov/articles/PMC12411798/
- **Digital Assistive Technologies for Community-Dwelling People with Dementia** — INTERDEM AI taskforce review-of-reviews (Sage 2025). "Clinically integrated platforms, cognitive assessments, and adaptive memory aids remain underrepresented" while carer resource tools dominate. https://journals.sagepub.com/doi/10.1177/20552076251362353
- **ICT-Based Cognitive Support for Older Adults with MCI/Dementia** — PRISMA meta-analysis (PMC 2025). Pooled effect d=0.49 (moderate). Tablet-based training d=1.18 (strong). Only ~9.76% of dementia patients use cognitive apps despite high device ownership. Top barriers: interface complexity, setup difficulty, low confidence, privacy concerns. https://pmc.ncbi.nlm.nih.gov/articles/PMC12193062/
- **Recommendations for Technology to Support People with Dementia** — Delphi study, Alzheimer's & Dementia (Sezgin 2025). Expert consensus on design principles for patient-facing tools: personalization, accessibility, co-design with patients. https://alz-journals.onlinelibrary.wiley.com/doi/10.1002/alz.70755
- **Bridging the Gap: Advancements in Technology to Support Dementia Care** — Scoping review (arXiv 2024). Memory assistance technologies are limited to static photo albums, pre-recorded audio, VR environments. No mention of face recognition + KG + narrative retrieval. Cognitive support and daily life support categories have "relatively few papers." https://arxiv.org/html/2404.09685v1
- **Digital Dementia: Smart Technologies, mHealth & IoT for Dementia-Friendly Environments** — MDPI 2025. IoT/smart home approaches for dementia environments. https://www.mdpi.com/2224-2708/14/6/112
- **Mobile App-Based Individualized Intervention for BPSD** — Pilot RCT (JMIR mHealth 2026). Caregiver-initiated multimodal app delivering music therapy, exercise, and reminiscence therapy. https://mhealth.jmir.org/2026/1/e79469

### Comparable Systems — Recent (2025–2026)

- **CrossSense** (Longitude Prize winner, March 2026) — AR smart glasses with AI companion "Wispy" for object/people tagging. 1M GBP prize. Requires manual tagging, no automatic face recognition. https://dementia.longitudeprize.org/crosssense/
- **MemPal** (MIT Media Lab, IUI 2025) — Wearable voice-based memory assistant with neck-worn camera. Privacy-preserving (text diary, no images stored). Focused on object retrieval, not people/faces. https://www.media.mit.edu/projects/mempal/overview/ | Paper: https://arxiv.org/abs/2502.01801
- **Cognitive Companion** (IJERT 2025) — Wrist-worn AI device with Raspberry Pi, camera, sensors. Fall detection, GPS, face/emotion recognition. Edge-based. Paper/concept, no clinical trials. https://www.ijert.org/an-ai-powered-wearable-system-for-context-aware-memory-assistance-in-alzheimers-and-dementia-care

### Voice Assistants & Smart Home for Dementia

- **IntraVox** (Inria, France) — Personalized voice assistant using a *familiar human voice* for reminders/prompts. Pilot: family rated it "100% successful" — freed time from caregiving to togetherness. Key insight: familiar voices >> synthetic voices. https://link.springer.com/chapter/10.1007/978-3-031-42280-5_11
- **Adaptive Voice Assistants for Dementia Speech** — ACM EICS 2024 research on understanding impaired speech patterns for adapted voice interfaces. https://dl.acm.org/doi/10.1145/3660515.3661326
- **Voice Assistant Barriers for Cognitive Impairment** — Frontiers in Dementia 2024. Key barriers: forgetting commands, frustration with errors, privacy concerns, need for personalization. https://pmc.ncbi.nlm.nih.gov/articles/PMC11285577/
- **Audio-based memory triggers** — pillow-like sound players and personalized audio (e.g. RelivRing) show effectiveness even in advanced dementia stages (from scoping review above)

### Ethics & Privacy in AI Dementia Care

- Ethical considerations for home-based smart dementia care (PMC 2022): https://pmc.ncbi.nlm.nih.gov/articles/PMC9289969/
- Designing for dignity: ethics of AI surveillance in elder care (Frontiers 2025): https://www.frontiersin.org/journals/digital-health/articles/10.3389/fdgth.2025.1643238/full
- Ethical issues with assistive tech for dementia — overview of reviews (Sage 2025): https://journals.sagepub.com/doi/10.1177/14713012251341374
- Ethical considerations of AI use by elderly (Tandfonline 2025): https://www.tandfonline.com/doi/full/10.1080/10447318.2025.2531274
- Informed consent in dementia research (Frontiers 2025): https://www.frontiersin.org/journals/dementia/articles/10.3389/frdem.2025.1536762/full
- Digital privacy in dementia care: https://hanhdbrown.com/digital-privacy-dementia-memory-preservation/

### Knowledge Graphs in Dementia Care

- **DEMENTIA-PLAN** (multi-KG RAG, arXiv 2025): https://arxiv.org/html/2503.20950v1
- KG-based dementia care recommender (PMC 2023): https://pmc.ncbi.nlm.nih.gov/articles/PMC10565620/
- KG-based dementia care recommender — full paper (ScienceDirect): https://www.sciencedirect.com/science/article/abs/pii/S138650562400217X
- ADQueryAid conversational AI for ADRD caregivers (Nature 2024): https://www.nature.com/articles/s44385-024-00004-8
- Generative AI for dementia — conceptual framework (Sage 2025): https://journals.sagepub.com/doi/10.1177/10711813251358781

### Most Relevant to Zekra (from HuggingFace paper search)

- **MemoryBank: Enhancing Large Language Models with Long-Term Memory** (Zhong et al., 2023)
  - LLM memory mechanism using Ebbinghaus Forgetting Curve for selective memory retention
  - Long-term companion chatbot "SiliconFriend" with empathic responses and personality understanding
  - Directly relevant: memory retrieval + forgetting model parallels Alzheimer's memory loss
  - https://hf.co/papers/2305.10250

- **Socially Pertinent Robots in Gerontological Healthcare** (Alameda-Pineda et al., 2024)
  - H2020 SPRING project: humanoid robot in day-care gerontological facility in Paris
  - Multi-modal conversational capabilities, tested with 60+ elderly end-users
  - Found high acceptability (AES) and usability (SUS) when perception is robust
  - Directly relevant: validates elderly users' receptiveness to AI-assisted care technology
  - https://hf.co/papers/2404.07560

- **Enhancing Nursing and Elderly Care with Large Language Models** (Sun et al., 2024)
  - LangChain-based dynamic nursing assistant for real-time care and personalized interventions
  - Chinese nursing dataset with incremental pre-training and supervised fine-tuning
  - Directly relevant: similar architecture (LangChain + LLM for elderly care)
  - https://hf.co/papers/2412.09946

- **Building Knowledge from Interactions: LLM-Based Architecture for Adaptive Tutoring and Social Reasoning** (Garello et al., 2025)
  - Cognitively inspired framework: LLM agent with memory system for storing/retrieving experiences
  - Balances social conversation with task guidance in Human-Robot Interaction
  - Directly relevant: memory system for selecting, storing, and retrieving experiences across interactions
  - https://hf.co/papers/2504.01588

### Alzheimer's Detection & Diagnosis (Background)

- **Dementia-R1: Reinforced Pretraining and Reasoning from Unstructured Clinical Notes** (Kim et al., 2026)
  - RL-based framework for longitudinal dementia prognosis, 7B model rivals GPT-4o on ADNI benchmark
  - https://hf.co/papers/2601.03018

- **BRAINS: A Retrieval-Augmented System for Alzheimer's Detection and Monitoring** (Das Gupta et al., 2025)
  - RAG system with dual-module architecture: cognitive diagnostic + case-retrieval
  - https://hf.co/papers/2511.02490

- **A Review of Deep Learning Approaches for Non-Invasive Cognitive Impairment Detection** (Alsuhaibani et al., 2024)
  - Comprehensive review: speech/language, facial analysis, motoric mobility for detecting cognitive decline
  - Facial analysis methods showed promise but less studied — gap Zekra could reference
  - https://hf.co/papers/2410.19898

- **AI for Personalized Prediction of Alzheimer's Disease Progression: A Survey** (Koksalmis et al., 2025)
  - Comprehensive survey: GNNs, digital twins, RNNs for AD progression prediction
  - https://hf.co/papers/2504.21189

- **MultiConAD: Unified Multilingual Conversational Dataset for Early Alzheimer's Detection** (Shakeri et al., 2025)
  - 16 unified dementia-related conversational datasets, multilingual (EN/ES/ZH/EL)
  - https://hf.co/papers/2502.19208

### Knowledge Graphs + Multimodal (Architecture Reference)

- **VL-KGE: Vision-Language Models Meet Knowledge Graph Embeddings** (Efthymiou et al., 2026)
  - Integrates VLM cross-modal alignment with KG structured relational modeling
  - Directly relevant: combines vision-language understanding with knowledge graph structure
  - https://hf.co/papers/2603.02435

- **Knowledge Graphs Meet Multi-Modal Learning: A Comprehensive Survey** (Chen et al., 2024)
  - Survey of 300+ articles on KG-aware multimodal learning (image classification, VQA, KG completion)
  - Good reference for Zekra's KG + vision architecture justification
  - https://hf.co/papers/2402.05391

- **Aligning Vision to Language: Text-Free Multimodal Knowledge Graph Construction** (Liu et al., 2025)
  - VaLiK: cascades VLMs to align image features with text for MMKG construction
  - Relevant: entity-to-image linkage in knowledge graphs without manual annotation
  - https://hf.co/papers/2503.12972

### AI Memory Systems (Architecture Reference)

- **CAIM: Cognitive AI Memory Framework for Long-Term Interaction** (Westhausser et al., 2025)
  - Memory Controller + Memory Retrieval + Post-Thinking modules for long-term human-AI interaction
  - Outperforms baselines on retrieval accuracy and contextual coherence
  - https://hf.co/papers/2505.13044

- **From Human Memory to AI Memory: A Survey** (Wu et al., 2025)
  - Systematic review relating human memory categories to AI memory systems
  - Taxonomy: object, form, and time dimensions across 8 quadrants
  - https://hf.co/papers/2504.15965

- **The AI Hippocampus: How Far are We From Human Memory?** (Jia et al., 2026)
  - Comprehensive taxonomy: implicit, explicit, and agentic memory paradigms in LLMs
  - Covers cross-modal memory coherence (vision, language, audio, action)
  - https://hf.co/papers/2601.09113

- **RoboMemory: Brain-inspired Multi-memory Agentic Framework** (Lei et al., 2025)
  - Spatial, Temporal, Episodic, and Semantic memory submodules with dynamic Knowledge Graph
  - Hippocampus-inspired architecture — good reference for Zekra's memory design
  - https://hf.co/papers/2508.01415

## Face Recognition & Embedding Models

- **InsightFace / ArcFace**: https://github.com/deepinsight/insightface — SOTA open-source face recognition, ONNX models, MobileFaceNet (~12.5 MB)
- **ArcFace paper** (Deng et al., 2019): https://arxiv.org/abs/1801.07698 — additive angular margin loss
- **MobileFaceNet paper** (Chen et al., 2018): https://arxiv.org/abs/1804.07573 — lightweight face recognition for mobile
- **SCRFD face detection** (InsightFace): included in insightface model zoo, ONNX, ~3-10 MB variants
- **FaceNet paper** (Google, Schroff et al., 2015): https://arxiv.org/abs/1503.03832 — foundational triplet-loss face embeddings (weights never released by Google)
- **deepface** (Python): https://github.com/serengil/deepface — wrapper for multiple face recognition backends
- **@vladmandic/face-api** (JS, maintained fork): https://github.com/vladmandic/face-api — TF.js face detection + 128-d embeddings in browser
- **onnxruntime-web**: https://github.com/microsoft/onnxruntime/tree/main/js/web — runs ONNX models in browser via WASM/WebGL/WebGPU
- **MediaPipe Face Detector** (Google): https://ai.google.dev/edge/mediapipe/solutions/vision/face_detector — browser-native face detection

## Previous Gemma Hackathons (Precedent Research)

- **Gemma 3n Impact Challenge winners** (2025, $150K): https://blog.google/innovation-and-ai/technology/developers-tools/developers-changing-lives-with-gemma-3n/
  - "Sixth Sense": YOLO-NAS + Gemma 3n (security cameras)
  - "Vite Vere": offline autonomy for cognitively disabled
  - Multiple winners combined Gemma with specialized non-Gemma models
- **MedGemma Impact Challenge winners** (2026, $100K): https://blog.google/innovation-and-ai/technology/health/med-gemma-impact-challenge/
  - EpiCast (1st): MedSigLIP + HeAR + MedGemma (three models combined)
  - UniRad3s: MedSAM2 + MedGemma
  - Validated: judges expect specialized models alongside Gemma
- **Unlock Global Communication with Gemma** (2024-2025, $150K): https://developers.googleblog.com/unlock-global-communication-gemma-projects/
  - Language fine-tuning focused, mostly pure Gemma projects

## Datasets for Fine-Tuning

### Category 1: Cross-Age Face Recognition Datasets

#### On HuggingFace

| Dataset | HF Link | Size | License | Notes |
|---------|---------|------|---------|-------|
| **AgeDB** (unofficial) | [ljnlonoljpiljm/agedb](https://hf.co/datasets/ljnlonoljpiljm/agedb) | 16,516 images, 570 identities, ages 0-101 | Unlisted (original is non-commercial research only) | Uploaded Jan 2026; also [caojingtian1216/AgeDB](https://hf.co/datasets/caojingtian1216/AgeDB) (CC-BY-NC-4.0) |
| **VGGFace2** | [ProgramComputer/VGGFace2](https://hf.co/datasets/ProgramComputer/VGGFace2) | 3.31M images, 9,131 identities | CC-BY-NC-4.0 | Large pose/age variation; official download discontinued, mirrors exist. Also [logasja/VGGFace2](https://hf.co/datasets/logasja/VGGFace2) |
| **VGGFace2-HQ** | [neuralchen/VGGFace2-HQ](https://hf.co/datasets/neuralchen/VGGFace2-HQ) | Subset, high-res | Apache-2.0 | HQ variant; check if Apache license applies to derivative |
| **FFHQ-Aging** | [NUS-SRI-2025/FFHQ-Aging-Dataset](https://hf.co/datasets/NUS-SRI-2025/FFHQ-Aging-Dataset) | ~70K images, age-labeled | Unlisted (original FFHQ is CC-BY-NC-SA-4.0) | Age-labeled FFHQ; not same-person pairs but useful for age-aware training |
| **Face-Aging-Dataset** | [BounharAbdelaziz/Face-Aging-Dataset](https://hf.co/datasets/BounharAbdelaziz/Face-Aging-Dataset) | 10K-100K images | Unlisted | Parquet format, minimal documentation |

#### NOT on HuggingFace (manual download required)

| Dataset | Source | Size | License | Notes |
|---------|--------|------|---------|-------|
| **FG-NET** | [yanweifu.github.io](http://yanweifu.github.io/FG_NET_data/) / [Kaggle](https://www.kaggle.com/datasets/aiolapo/fgnet-dataset) | 1,002 images, 82 identities, ages 0-69 | Research use only (no formal license) | Oldest cross-age dataset; small but gold-standard pairs. Download: FGNET.zip from mirror |
| **CACD** (Cross-Age Celebrity Dataset) | [bcsiriuschen.github.io/CARC](https://bcsiriuschen.github.io/CARC/) | 163,446 images, 2,000 celebrities, ages 16-62, 7.86 GB | Research use (no explicit OSS license) | Largest cross-age dataset; celebrity images from web search 2004-2013 |
| **MORPH II** | [UNCW](https://uncw.edu/oic/tech/morph.html) | 55,134+ images (up to 400K in full DB), 13,617 subjects, ages 16-77 | Commercial license required from UNCW | Longitudinal mugshots; controlled conditions. NOT free for academic use without license agreement |
| **LAG** (Large Age Gap) | [ivl.disco.unimib.it](http://www.ivl.disco.unimib.it/activities/large-age-gap-face-verification/) | 3,828 images, 1,010 celebrities (child + adult pairs) | No explicit license (celebrity images from web) | Purpose-built for cross-age verification; 100x100 and 200x200 versions |
| **CALFW** (Cross-Age LFW) | [whdeng.cn/CALFW](http://whdeng.cn/CALFW/index.html) | 3,000 positive pairs with age gaps (same identities as LFW) | Same as LFW (research use) | Benchmark for cross-age verification; drops accuracy 10-17% vs LFW |
| **UTKFace** | [susanqq.github.io](https://susanqq.github.io/UTKFace/) / [HF mirrors](https://hf.co/datasets/nlphuji/utk_faces) | 20,000+ images, ages 0-116 | Non-commercial research (some HF mirrors claim Apache-2.0) | Good age diversity but NOT same-person pairs; useful for age estimation pre-training |
| **All-Age-Faces (AAF)** | [GitHub](https://github.com/JingchunCheng/All-Age-Faces-Dataset) | 13,322 images, ages 2-80, mostly Asian | No explicit license | Dropbox/Baidu download; aligned + landmarks included |
| **GIRAF** (Generated Image Repository of Aging Faces) | [OSF](https://osf.io/vfn5c/) / [Nature Scientific Data 2025](https://www.nature.com/articles/s41597-025-05909-6) | 186 images, 62 AI-generated identities at 3 life stages | Check OSF/paper (likely CC) | Small but unique: same synthetic identity at young/middle/old. Good for validation |

#### License Compatibility Summary (CC-BY-4.0 / Apache-2.0 requirement)

**NONE of the major cross-age face datasets have CC-BY-4.0 or Apache-2.0 licenses.** The landscape:
- Most are "research use only" with no formal OSS license (FG-NET, CACD, CALFW, AgeDB, AAF)
- VGGFace2 is CC-BY-**NC**-4.0 (non-commercial — OK for hackathon, not commercial deployment)
- MORPH requires a paid license from UNCW
- UTKFace HF mirrors claim Apache-2.0 but the original is non-commercial
- **Best options for the hackathon**: FG-NET (freely available, research use), CACD (large, freely downloadable), LAG (purpose-built for our exact use case), VGGFace2 (CC-BY-NC, large)
- **For a fully open-source release**: would need to create synthetic pairs or use GIRAF

### Category 1b: Kinship / Family Face Datasets (Hard Negatives)

Critical for Zekra: the KG is full of family members who share genetics. The model must learn to distinguish "looks similar because family" from "is actually the same person across ages." These datasets provide family member pairs as hard negatives.

#### Downloaded & Ready

| Dataset | Source | Size | License | Local Path | Notes |
|---------|--------|------|---------|------------|-------|
| **FG-NET** | [Kaggle: aiolapo/fgnet-dataset](https://www.kaggle.com/datasets/aiolapo/fgnet-dataset) | 1,002 images, 82 subjects, ages 0-69 | Research use | `data/datasets/fgnet/` | Gold-standard cross-age pairs. Used in seed demo and eval. |
| **Families in the Wild (FIW)** | [Northeastern SMILE Lab](https://web.northeastern.edu/smilelab/fiw/) / [GitHub](https://github.com/visionjo/fiw) | 58,572 images, 980 families, 8 relationship types (Child, Sibling, Grandchild, Parent, Spouse, Grandparent, Great Grandchild, Great Grandparent) | Non-commercial research ([registration form](https://forms.gle/w1FBVX9YWheHs6VB7)) | `data/datasets/fiw/` | Largest kinship dataset. Structure: `FIDs/F{family_id}/MID{member_id}/` with `mid.csv` per family containing relationship matrix, names, genders. Includes MENA family names. [Paper](https://arxiv.org/abs/1604.02182) |

#### Not Yet Downloaded

| Dataset | Source | Size | License | Notes |
|---------|--------|------|---------|-------|
| **KinFaceW-I & II** | [kinfacew.com](https://www.kinfacew.com/download.html) | I: 533 pairs, II: 1,000 pairs | Non-commercial research | 4 relation types: Father-Son, Father-Daughter, Mother-Son, Mother-Daughter. Smaller but focused. May not be needed given FIW coverage. |

### Category 1c: Cross-Pose & Occlusion Face Datasets

> Addressing the main weakness: ArcFace MobileFaceNet degrades on side profiles, sunglasses, masks. These datasets provide paired identities under difficult conditions for Adapter 2 training.

#### Cross-Pose (frontal vs side profile)

| Dataset | Source | Size | License | Notes |
|---------|--------|------|---------|-------|
| **CFP-FP** (Celebrities in Frontal-Profile) | [cfpw.io](http://www.cfpw.io/) / [Kaggle](https://www.kaggle.com/datasets/chinafax/cfpw-dataset) / [Papers With Code](https://paperswithcode.com/dataset/cfp) | 500 identities, 7,000 images (10 frontal + 4 profile per person) | Research use | Purpose-built for frontal-vs-profile verification. 3,500 same-person pairs + 3,500 different-person pairs. [Paper](https://arxiv.org/abs/1605.05993) |
| **CPLFW** (Cross-Pose LFW) | [whdeng.cn/CPLFW](http://www.whdeng.cn/CPLFW/index.html) / [Kaggle](https://www.kaggle.com/datasets/devvindan/crosspose-lfw-database-cplfw) | 3,000 positive + 3,000 negative pairs | Research use | LFW renovation — deliberately selects pairs with pose difference. Accuracy drops 10-17% vs LFW, reflecting real-world difficulty. [Paper](http://www.whdeng.cn/CPLFW/Cross-Pose-LFW.pdf) |
| **CALFW** (Cross-Age LFW) | [whdeng.cn/CALFW](http://whdeng.cn/CALFW/index.html) | 3,000 positive + 3,000 negative pairs with age gaps | Research use | LFW renovation for age variation. Complementary to CPLFW. [Paper](https://arxiv.org/abs/1708.08197) |

#### Occlusion (masks, sunglasses, partial coverage)

| Dataset | Source | Size | License | Notes |
|---------|--------|------|---------|-------|
| **RMFRD** (Real-World Masked Face Recognition) | [GitHub](https://github.com/X-zhangyang/Real-World-Masked-Face-Dataset) / [Kaggle](https://www.kaggle.com/datasets/muhammeddalkran/masked-facerecognition) | 525 identities, 5,000 masked + 90,000 unmasked faces | Free for research & industry | Largest real-world masked face dataset. Same person with/without mask — perfect for occlusion pairs. [Paper](https://arxiv.org/abs/2003.09093) |
| **MLFW** (Masked LFW) | [whdeng.cn/MLFW](http://whdeng.cn/MLFW/index.html) | 3,000 positive + 3,000 negative pairs with synthetic masks | Research use | LFW renovation with mask augmentation. Same evaluation protocol as LFW/CALFW/CPLFW. |
| **MFR2** (Masked Faces in Real World) | [MaskTheFace](https://sites.google.com/view/masktheface/mfr2-dataset) | 53 identities, 269 images | Free | Small but real-world masked celebrity photos. Good for validation, not training. |
| **WebFace-OCC** | [GitHub](https://github.com/Baojin-Huang/Webface-OCC) | 804,704 images, 10,575 subjects — equal clean/occluded per identity | Academic (request via email) | Largest paired occlusion dataset. Simulated glasses + masks with randomized attributes. Every identity has clean + occluded versions. |
| **ROF** (Real World Occluded Faces) | [GitHub](https://github.com/ekremerakin/RealWorldOccludedFaces) | 5,559 images, 180 subjects (3,195 neutral, 1,686 sunglasses, 678 masked) | Free for research | Real-world sunglasses and mask occlusion with same identities across conditions. Good evaluation set. |

#### Augmentation Tools

| Tool | Source | Notes |
|------|--------|-------|
| **MaskTheFace** | [GitHub](https://github.com/aqeelanwar/MaskTheFace) | Applies synthetic masks (surgical, N95, cloth) to any face dataset, respecting face angle and landmarks. Can convert LFW, AgeDB, CFP into masked variants. |

#### Convenient Combined Downloads

| Pack | Source | Contents |
|------|--------|----------|
| **AgeDB-30 + CALFW + CPLFW + LFW (aligned 112x112)** | [Kaggle](https://www.kaggle.com/datasets/yakhyokhuja/agedb-30-calfw-cplfw-lfw-aligned-112x112) | Four evaluation benchmarks pre-aligned, one download. Includes pair annotation files. |

#### Face Verification Training Data Strategy

| Pair Type | Source | Label | Purpose |
|-----------|--------|-------|---------|
| Same person, different ages | FG-NET (82 subjects), CACD, LAG | Positive | Core task — "is this the same person?" |
| Same person, different poses | CFP-FP (500 subjects), CPLFW (3K pairs) | Positive | Side profile robustness |
| Same person, with/without occlusion | RMFRD (525 subjects), MLFW (3K pairs), WebFace-OCC (10K subjects), ROF (180 subjects) | Positive | Mask/sunglasses robustness |
| Augmented occlusion | MaskTheFace on existing datasets | Positive | Synthetic mask generation from any face dataset |
| Family members (look alike) | FIW (1K families), KinFaceW | Hard negative | Don't confuse mother for daughter |
| Unrelated people | Cross-subject from any dataset | Easy negative | Baseline rejection |

### Category 2: Dementia Care / Elderly Dialogue Datasets

#### On HuggingFace

| Dataset | HF Link | Size | License | Notes |
|---------|---------|------|---------|-------|
| **DementiaBank Pitt Corpus** | [cheulyop/dementiabank](https://hf.co/datasets/cheulyop/dementiabank) | 99 controls + 194 dementia patients (audio + transcripts) | Requires TalkBank registration + NIA grant acknowledgment | Cookie Theft picture descriptions; most-used NLP dementia dataset (62% of papers) |
| **DementiaBank** (text only) | [MearaHe/dementiabank](https://hf.co/datasets/MearaHe/dementiabank) | <1K samples, JSON format | Unknown | Text-only extract |

#### NOT on HuggingFace

| Dataset | Source | Size | License | Notes |
|---------|--------|------|---------|-------|
| **DementiaBank (official)** | [TalkBank](https://talkbank.org/dementia/access/English/Pitt.html) / [TF Datasets](https://www.tensorflow.org/datasets/catalog/dementiabank) | 397 participants (208 dementia, 104 control, 85 unknown), longitudinal | Registration required, cite NIA AG03705 and AG05133 | Gold standard for dementia NLP; audio + transcripts; Cookie Theft task |
| **MultiConAD** | [GitHub](https://github.com/ArezoShakeri/MultiConAD) / [arXiv 2025](https://arxiv.org/abs/2502.19208) | Unified from 16 dementia datasets; EN/ES/ZH/EL | Varies by source dataset | Multilingual (English, Spanish, Chinese, Greek) — NO Arabic. Best unified resource |
| **Longitudinal Multi-Modal Dementia Corpus** | [Springer 2023](https://link.springer.com/article/10.1007/s10579-023-09718-4) | Speech + transcripts + written language, longitudinal | Academic (check paper) | Non-clinical setting, reminiscence material, multiple modalities |

#### Arabic-Specific: GAP IDENTIFIED

**No Arabic dementia/Alzheimer's dialogue datasets exist** in public repositories. The NLP-for-dementia field has a well-documented language diversity gap. Most resources are English-only; MultiConAD extends to Spanish, Chinese, and Greek but not Arabic. Creating Arabic reminiscence therapy data would be a novel contribution.

#### Therapist-Patient / Mental Health Dialogue (Kaggle)

| Dataset | Kaggle Link | Notes |
|---------|-------------|-------|
| **Therapist Patient Conversation Dataset** | [neelghoshal/therapist-patient-conversation-dataset](https://www.kaggle.com/datasets/neelghoshal/therapist-patient-conversation-dataset) | Direct therapist-patient transcripts — warm, patient tone |
| **Empathetic Dialogues (Facebook AI) 25K** | [atharvjairath/empathetic-dialogues-facebook-ai](https://www.kaggle.com/datasets/atharvjairath/empathetic-dialogues-facebook-ai) | 25K empathetic conversations — emotional attunement |
| **Mental Health Counseling Conversations** | [melissamonfared/mental-health-counseling-conversations-k](https://www.kaggle.com/datasets/melissamonfared/mental-health-counseling-conversations-k) | Counseling Q&A pairs |
| **Mental Health Chatbot: Friend & Expert Responses** | [harshitak26/mental-health-chatbot-friend-and-expert-responses](https://www.kaggle.com/datasets/harshitak26/mental-health-chatbot-friend-and-expert-responses) | Dual perspective — friendly + professional tone |
| **Synthetic Therapy Conversations** | [thedevastator/synthetic-therapy-conversations-dataset](https://www.kaggle.com/datasets/thedevastator/synthetic-therapy-conversations-dataset) | Volume for fine-tuning |
| **NLP Mental Health Conversations** | [thedevastator/nlp-mental-health-conversations](https://www.kaggle.com/datasets/thedevastator/nlp-mental-health-conversations) | NLP-ready mental health dialogue |

Note: Kaggle's Alzheimer's datasets are mostly brain MRI classification (not relevant — we're not doing diagnosis). Cross-age face datasets on Kaggle are mostly age detection, not same-person verification — the datasets in Category 1 above remain the best sources.

### Category 3: Empathy, Counseling & Cognitive Support Dialogue Datasets

These teach the communication *patterns* we need: empathy, validation, active listening, patience, not correcting. A good therapist talking to an anxious patient uses the same techniques as a good caregiver talking to someone with memory loss.

#### Downloaded & Ready (in `data/finetune/`)

| Dataset | Source | Size | License | Local Path | Notes |
|---------|--------|------|---------|------------|-------|
| **Empathetic Dialogues (LLM-ready)** | [Estwld/empathetic_dialogues_llm](https://hf.co/datasets/Estwld/empathetic_dialogues_llm) | 19,533 train + 2,770 valid + 2,547 test | Apache-2.0 | `empathetic_dialogues_llm/` | Facebook AI's 25K empathetic convos, reformatted for LLM fine-tuning with user/assistant roles. 32 emotion labels. Human-generated. |
| **Mental Health Counseling Conversations** | [Amod/mental_health_counseling_conversations](https://hf.co/datasets/Amod/mental_health_counseling_conversations) | 3,512 train | Other (check HF) | `mental_health_counseling/` | Real one-on-one conversations between individuals and *licensed professionals*. Context/Response pairs. 100K+ downloads. |
| **MentalChat16K** | [ShenLab/MentalChat16K](https://hf.co/datasets/ShenLab/MentalChat16K) | 16,084 train | MIT | `mentalchat16k/` | 9,775 synthetic counselor-client conversations covering 33 topics (anxiety, depression, family conflict, intimacy, etc.) + 6K real anonymized transcripts. instruction/input/output format. |
| **Synthetic Therapy Conversations** | [Kaggle: thedevastator/synthetic-therapy-conversations-dataset](https://www.kaggle.com/datasets/thedevastator/synthetic-therapy-conversations-dataset) | 99,086 convos | CC0 | `synthetic_therapy/` | GPT-generated multi-turn therapy conversations (~12 turns each). Good for volume — therapeutic conversation patterns, active listening, emotional validation. |
| **Mental Health Chatbot: Friend & Expert** | [Kaggle: harshitak26/mental-health-chatbot-friend-and-expert-responses](https://www.kaggle.com/datasets/harshitak26/mental-health-chatbot-friend-and-expert-responses) | small | CC0 | `mental_health_chatbot/` | Dual perspective per input — friendly vs professional tone. Useful for calibrating warmth level (Zekra needs "warm friend" not "clinical professional"). |
| **Empathetic Dialogues 25K (Kaggle mirror)** | [Kaggle: atharvjairath/empathetic-dialogues-facebook-ai](https://www.kaggle.com/datasets/atharvjairath/empathetic-dialogues-facebook-ai) | 129,273 rows | CC-BY-NC-SA-4.0 | `empathetic_dialogues/` | Raw CSV of Facebook AI's empathetic dialogues. Prefer the LLM-ready HF version above for fine-tuning. |
| **Therapist-Patient Conversation Dataset** | [Kaggle: neelghoshal/therapist-patient-conversation-dataset](https://www.kaggle.com/datasets/neelghoshal/therapist-patient-conversation-dataset) | 13 intents | Unknown | `therapist_patient/` | Small chatbot intent file. Useful only as few-shot examples for synthetic generation, not for training. |

#### Identified but NOT yet downloaded

| Dataset | Source | Size | License | Notes |
|---------|--------|------|---------|-------|
| **Empathetic Counseling Dataset** | [LuangMV97/Empathetic_counseling_Dataset](https://hf.co/datasets/LuangMV97/Empathetic_counseling_Dataset) | 10K-100K | Check HF | Merged empathetic dialogues + counseling conversations — combined empathy + clinical counseling |
| **Reflections in Peer Counseling** | [emoneil/reflections-in-peer-counseling](https://hf.co/datasets/emoneil/reflections-in-peer-counseling) | 1K-10K | Check HF | Real peer-to-peer counseling conversations with reflective listening annotations |
| **CounselingBench** | [ckmjx/CounselingBench](https://hf.co/datasets/ckmjx/CounselingBench) | 1,612 questions | Apache-2.0 | Mental health counseling competency questions — useful for evaluation, not training |

### Recommended Strategy for Zekra

**For cross-age face verification fine-tuning (Gemma 4 VLM):**
1. Primary: **CACD** (163K images, largest) + **LAG** (purpose-built child-to-adult pairs) + **FG-NET** (gold-standard small set)
2. Supplementary: **VGGFace2** for general face representation pre-training
3. Validation: **CALFW** benchmark pairs, **GIRAF** synthetic triplets
4. Format for VLM fine-tuning: construct image pairs with "Are these the same person?" prompt + age context

**For care dialogue fine-tuning (Gemma 4 chat):**
1. **Empathetic Dialogues LLM-ready 19.5K** — gold standard empathy tone, human-generated, pre-formatted
2. **MentalChat16K** — counselor-client patterns (9.7K synthetic + 6K real transcripts)
3. **Mental Health Counseling 3.5K** — real licensed professional conversations, highest quality per-sample
4. **Synthetic Therapy 99K** — volume for therapeutic conversation patterns
5. **Mental Health Chatbot: Friend & Expert** — warmth calibration (friend vs clinical tone)
6. **Guardrails as negative examples** — banned phrases and recognition testing patterns → model learns what NOT to say
7. **Zekra-specific synthetic dialogues** (generated via Gemma 4 27B) — face recognition scenarios, repeated questions, memory sharing, daily reminders
8. **Triple LLM-as-judge quality filter** — clinical safety, warmth, factual grounding

**Filtering/prioritization for Zekra's use case:**
- Prioritize samples involving: confusion, repetition, validation, patience, cognitive support, elderly/aging
- Filter out: clinical diagnosis, medication advice, confrontational therapy techniques
- Weight empathetic + validating responses higher than analytical/diagnostic ones

## Synthetic Data Generation — Prompting & Evaluation Research

### Synthetic Data Best Practices
- **COLM 2024 "Best Practices and Lessons Learned on Synthetic Data"**: https://arxiv.org/abs/2404.07503 — Comprehensive survey. Key findings: LLMs have typicality bias (mode collapse), iterative refinement beats one-shot generation, synthetic data can propagate hallucinations. 3-5 few-shot examples is the sweet spot.
- **WizardLM Evol-Instruct**: https://arxiv.org/abs/2304.12244 — Evolve seed instructions through 5 dimensions (add constraints, deepen, concretize, increase reasoning steps, complicate input) for diversity without quality loss.
- **Verbalized Sampling (ACL 2025)**: https://arxiv.org/abs/2510.01171 — Ask model for distribution of responses instead of single response. 1.6-2.1x diversity improvement, training-free, model-agnostic.
- **MetaSynth Agentic Scaffolds (Findings of ACL 2025)**: https://arxiv.org/abs/2504.12563 — Meta-LLM orchestrating expert agents for domain-specific synthetic data. 25M tokens adapted Mistral-7B to specialized domains.
- **OpenAI Cookbook — Synthetic Data Generation**: https://developers.openai.com/cookbook/examples/sdg1 — Embed generated data → K-means clustering → identify underrepresented clusters → generate more for gaps.
- **IBM Prompting-Based SDG**: https://arxiv.org/abs/2405.09335 — Few-shot structure: include one "bad" example with explanation to constrain generation.

### Self-Play / Turn-by-Turn Dialogue Generation
- **Waldis et al. (2025) "Dual-Prompt vs Single-Prompt Dialogue Generation"**: https://arxiv.org/abs/2502.18650v1 — Direct head-to-head comparison. Dual-prompt (turn-by-turn, two separate LLM roles) achieved win rate up to 10x higher than single-prompt on authenticity judgments. Held across GPT-4o and Llama 3.3 70B. Tradeoff: ~6x token cost.
- **CAMEL (Li et al., 2023)**: https://arxiv.org/abs/2303.17760 — Inception-prompted role-playing where two LLM agents alternate turns. Ablation: multi-turn role-play outperformed single-shot generation on task completion quality.
- **LLM-Driven Multi-Turn TOD Synthesis (2025)**: https://arxiv.org/html/2602.23610 — Turn-by-turn generation with separate user/assistant agents. Lower cosine similarity between dialogues (0.827 vs 0.921 for baselines) = higher diversity. 70% of dialogues had unique topics.
- **SPIN — Self-Play Fine-Tuning (Chen et al., 2024)**: https://arxiv.org/abs/2401.01335 — Different use case (iterative fine-tuning via self-play, not data generation), but demonstrates self-play can beat DPO with GPT-4 preference data.

### LLM-as-Judge
- **Comprehensive Survey on LLM-as-a-Judge (arXiv 2024)**: https://arxiv.org/abs/2411.15594 — Pairwise comparison > absolute scoring. Known biases: verbosity, self-preference, position, sycophancy in safety scoring. Diverse model ensembles outperform same-model judges.
- **LLM-Jury Ensemble**: https://www.emergentmind.com/topics/llm-jury-filtering — Ensemble open-source models achieved 65.1% win rate on AlpacaEval vs GPT-4's 57.5%. Majority vote with 3+ judges, different model families.
- **Kinde Practical Guide — LLM-as-Judge Done Right**: https://www.kinde.com/learn/ai-for-software-engineering/best-practice/llm-as-a-judge-done-right-calibrating-guarding-debiasing-your-evaluators/ — Gold standard calibration set (30-50 examples), temperature=0 for judges, counter-prompts for bias.

### Healthcare / Elder Care Dialogue & Safety
- **Systematic Review: CAs for Older Adults (arXiv 2025)**: https://arxiv.org/html/2503.23153v1 — Elderly prefer user-initiated interactions, novelty wear-off by 12 months, need for ongoing relationship depth.
- **MindTalker (CHI 2024)**: https://dl.acm.org/doi/10.1145/3613904.3642538 — Empowerment over assistance framing, 8-participant pilot for dementia-focused conversational agent.
- **Culturally Relevant Alzheimer's AI (JMIR Aging 2025)**: https://aging.jmir.org/2025/1/e60566 — Cultural adaptation requires: family hierarchy dynamics, living arrangements, communication styles, attitudes toward memory loss. Black American caregiver study: absent cultural context risks bias and harm.
- **Red Teaming in Healthcare (PMC 2025)**: https://pmc.ncbi.nlm.nih.gov/articles/PMC11889229/ — Multi-turn stress tests reveal 2-3x higher error rates than single-turn. 50% error rate for advice queries in multi-turn.
- **Chatbot Red-Teaming Protocol (Nature 2026)**: https://www.nature.com/articles/s41598-026-45719-3 — Systematic adversarial testing protocol for safety-critical conversational agents.
- **Model Collapse in Synthetic Data**: https://arxiv.org/html/2510.16657v1 — Risks of recursive synthetic data training, quality degradation over generations.

## Small-LLM Agent Architecture Research

Sources that informed the router-over-ReAct architecture decision ([decisions.md § 2026-04-12: Router-over-ReAct](decisions.md)). Relevant to the Kaggle writeup as justification for why the Zekra agent is *structured* rather than ReAct-style.

### Core position papers
- **Small Language Models are the Future of Agentic AI** (NVIDIA, Belcak et al., 2025): https://arxiv.org/abs/2506.02153 ([HTML](https://arxiv.org/html/2506.02153v2)) — Argues SLMs (≤10B) are *better* than LLMs for schema- and API-constrained agentic work. Specific recipes: "Lego-like composition" of specialists, format specialization during post-training, code as orchestrator, LLM only as residual fallback. Six-step LLM→SLM conversion algorithm (log → curate → cluster → pick SLM → LoRA fine-tune → iterate). Case studies: MetaGPT (60% of LLM calls replaceable by SLMs), Open Operator (40%), Cradle (70%). Benchmarks: `xLAM-2-8B` beats frontier models on Berkeley Function Calling Leaderboard and Tau-Bench. **This is Zekra's architectural playbook.**
- **Small Language Models for Agentic Systems: A Survey of Architectures, Capabilities, and Deployment Trade-offs** (2025): https://arxiv.org/abs/2510.03847 — Literature survey of SLM agent designs, useful citation density for the writeup.

### Structured output & constrained decoding
- **XGrammar: Flexible and Efficient Structured Generation** (2024): https://arxiv.org/pdf/2411.15100 — Pushdown-automaton-based grammar constraints on LLM output. Used by vLLM; token-level enforcement of JSON schema. Upgrade path from `LLMClient.chat_structured` salvage+retry.
- **Generating Structured Outputs from Language Models: Benchmark and Studies** (2025): https://arxiv.org/html/2501.10868v1 — JSONSchemaBench (10K real JSON schemas) evaluated across Guidance, Outlines, Llama.cpp, XGrammar, OpenAI, Gemini. Empirical: constrained decoding lets 7B match 70B on structured tasks; some providers report ~95% tool-use error reduction.
- **Outlines — LangChain integration**: https://python.langchain.com/api_reference/community/llms/langchain_community.llms.outlines.Outlines.html — Grammar + regex + FSM constraints, not JSON-only. Drop-in for stricter guarantees than Ollama's native `format=json`.
- **Ollama native structured outputs**: https://docs.ollama.com/capabilities/structured-outputs — First-party constrained JSON mode, exposed in LangChain via [`ChatOllama.with_structured_output`](https://reference.langchain.com/python/langchain-ollama/chat_models/ChatOllama/with_structured_output).
- **A Guide to Structured Outputs Using Constrained Decoding** (Aidan Cooper, 2024): https://www.aidancooper.co.uk/constrained-decoding/ — Readable intro. Explains logit masking, FSM reformulation, and why constrained decoding closes most of the gap between small and large models for schema-shaped tasks.
- **Awesome-LLM-Constrained-Decoding** (curated paper list): https://github.com/Saibo-creator/Awesome-LLM-Constrained-Decoding — Reference collection; parked for follow-up if the router ever needs more than Ollama's native mode.

### Contrarian direction: code-as-action
- **HuggingFace smolagents — CodeAgent vs ToolCallingAgent**: https://huggingface.co/blog/smolagents — Emit Python snippets as "tool calls" instead of JSON. ~30% fewer steps on hard benchmarks; rationale is that LLMs see vastly more dense Python than JSON tool-call traces in pretraining. **Rejected for Zekra** — patient-facing app, no sandbox path for code execution on medical data. Documented for writeup as "considered and rejected" with reasoning.

### Operational / vendor material
- **LLM Agents: The Enterprise Technical Guide (2025)** (Aisera): https://aisera.com/blog/llm-agents/ — Describes "agent society" pattern: orchestrator dispatches to narrow specialists (researcher, coder, communicator). Same pattern as Zekra's router dispatching to tool callables, with per-tool guidance folded into a single `reply` prompt (see [decisions.md § 2026-04-12 Collapse specialized reply nodes](decisions.md)).
