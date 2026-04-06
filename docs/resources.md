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

### Eligible Tracks for Zekra
- **Main Track** — best overall projects
- **Impact Track: Health & Sciences** ($10K) — "Bridge the gap between humans and data. Build tools that accelerate discovery or democratize knowledge."
- **Special Technology: Ollama** ($10K) — "best project that utilizes and showcases the capabilities of Gemma 4 running locally via Ollama"
- **Special Technology: Unsloth** ($10K) — "best fine-tuned Gemma 4 model created using Unsloth, optimized for a specific, impactful task"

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

## HuggingFace Datasets (for fine-tuning)

(TODO: search for Alzheimer's/dementia care datasets, face recognition across ages)
