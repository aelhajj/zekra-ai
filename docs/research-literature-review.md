# Literature Review: Zekra — Clinical Evidence & Technology Landscape

Research compiled April 2026 for the Zekra project. Sources include Cochrane reviews, meta-analyses, clinical guidelines, peer-reviewed studies, and commercial products.

---

## 0. Clinical Evidence: Is This Approach Safe and Beneficial?

**TL;DR**: Reminiscence therapy using personal photos is well-evidenced and safe. But the *interaction model* matters enormously — showing photos to share memories is therapeutic; showing photos to *test recognition* is harmful. Zekra must be designed as the former, never the latter.

### Reminiscence Therapy — The Evidence

Reminiscence therapy (RT) uses prompts — photographs, music, familiar objects — to encourage people with dementia to recall and share personal experiences. It leverages the fact that **remote (long-term) memories are relatively preserved** in early-to-moderate Alzheimer's, even as short-term memory declines.

**Cochrane Systematic Review (Woods et al., 2018)** — the most authoritative review:
- 22 RCTs, 1,972 participants
- Small but significant benefits for quality of life, cognition, communication
- Moderate benefits for depressive symptoms
- **"No adverse effects were reported"** across all 22 trials
- Source: [Cochrane Library](https://www.cochranelibrary.com/cdsr/doi/10.1002/14651858.CD001120.pub3/full)

**Huang et al. (2015)** — meta-analysis of 12 RCTs:
- Significant improvement in depressive symptoms (SMD −0.54), self-esteem, life satisfaction, socialization
- Source: [PubMed](https://pubmed.ncbi.nlm.nih.gov/26432630/)

**Lök et al. (2019)** — meta-analysis of 7 RCTs:
- Significant positive effects on cognitive function and depression
- Most effective when delivered **individually and with family involvement**
- Source: [PubMed](https://pubmed.ncbi.nlm.nih.gov/30246408/)

**Subramaniam & Woods (2012)** — individual life review (structured variant) had stronger effects on autobiographical memory, depression, and well-being than simple group reminiscence.
- Source: [PubMed](https://pubmed.ncbi.nlm.nih.gov/22550983/)

**Why photos specifically work**: Faces are processed by the fusiform face area, which is relatively preserved in early-moderate AD. Photos provide concrete, personal, multisensory cues more effective than abstract verbal prompts. Emotional recognition can persist even when explicit recall fails.

### CRITICAL: Reality Orientation vs. Validation Therapy

**Reality Orientation (RO)** repeatedly presents patients with factual information — the date, where they are, who people are. Developed in the 1960s.

**Validation Therapy (VT)** (Naomi Feil) takes the opposite approach: validates the patient's emotional experience and subjective reality rather than correcting them.

**The evidence is clear:**
- RO shows moderate cognitive benefits in **early-stage** dementia only
- For **mid-to-late stage**, RO "can increase confusion and cause agitation" — short-term memory loss means corrections cause distress with no lasting benefit
- VT increased communication and positive affect, reduced aggressive behavior, lowered use of psychotropic medications
- Modern best practice: **person-centred care** (Tom Kitwood), adapting to what gives the individual comfort
- Sources: [PubMed](https://pubmed.ncbi.nlm.nih.gov/8509612/), [Cochrane](https://pubmed.ncbi.nlm.nih.gov/11034699/), [NCBI](https://www.ncbi.nlm.nih.gov/books/NBK54976/)

### CRITICAL: Harms of Testing Recognition

**Every major dementia care authority explicitly warns against asking "Do you know who this is?"**

The Alzheimer's Association says: "Avoid criticizing or correcting." The DAWN Method states that asking someone with dementia to recognize you through memory is "the same as asking someone who is deaf to hear" — they do not have the ability to comply.

When pushed for recognition, patients typically experience:
- **Bewilderment and confusion**
- **Feelings of failure and guilt**
- **Fear** about their cognitive decline
- **Anxiety and agitation**
- Many "politely pretend to know who everyone is, while feeling bewilderment, failure, guilt and fear"

Sources: [DAWN Method](https://thedawnmethod.com/dementia-and-not-recognizing-spouse-or-family/), [Alzheimer's Association](https://www.alz.org/help-support/caregiving/daily-care/communications), [NIA](https://www.nia.nih.gov/health/alzheimers-changes-behavior-and-communication/dos-and-donts-communicating-person-who-has)

### Tom Kitwood's Person-Centred Care Framework

Kitwood's *Dementia Reconsidered* (1997) identified **"Malignant Social Psychology"** — harmful interaction patterns including:
- **Invalidation**: failing to acknowledge the person's subjective reality
- **Intimidation**: causing the person to feel fearful
- **Disempowerment**: not allowing a person to use abilities they still have

This framework, the international gold standard for dementia care, explicitly states that challenging a patient's reality creates distress rather than meeting their needs.

Sources: [PubMed](https://pubmed.ncbi.nlm.nih.gov/26463810/), [Brain Health](https://brainhealth.org.uk/?page_id=921)

### Correct Use of Photos in Dementia Care

Every guideline on using photos with dementia patients makes the same distinction:

| DO (Therapeutic) | DON'T (Harmful) |
|-----------------|----------------|
| Label photos with names and relationships proactively | Ask "Who is this?" or "Do you remember?" |
| Share memories: "I remember when we went to the beach" | Demand recall: "Do you remember the beach trip?" |
| Connect emotionally, don't correct factually | Correct misidentification |
| Let them enjoy the photo without pressure | Turn viewing into a test |

Sources: [Alzheimer's Texas](https://www.txalz.org/blog/powerofphotos/), [GuideStar Eldercare](https://guidestareldercare.com/blog/using-photos-in-person-centered-dementia-care)

### Implications for Zekra's Interaction Design

The current concept — "patient uploads a photo of someone they don't recognize, app identifies them" — has a risk: **the act of uploading implies "I don't know who this person is," which confronts the patient with their memory loss.**

**The app must be redesigned so that:**
1. The interaction feels like **sharing**, not **testing** — "Let me tell you about this person" not "You should recognize them"
2. The tone is warm storytelling: "This is Ahmad, your grandson. He loves playing football with you on Fridays"
3. **Never** use phrases like "Do you remember?" or "You know this person"
4. Handle the flow gently — the patient points the camera, the app proactively shares who the person is and why they matter, without highlighting the failure to recognize
5. The **caregiver** should be the primary data manager, not the patient
6. Include an easy exit/redirect if the patient shows distress
7. Consider that some photos (of deceased people) may cause distress — warn caregivers during data entry

**This doesn't invalidate the project — it strengthens it.** The knowledge graph of people through time is exactly what evidence-based reminiscence therapy recommends. The key is framing the output as warm memory-sharing, not recognition-testing.

---

## 1. Existing Apps and Digital Tools Using Photos/AI for Face Recognition in Dementia

### I-Remember (Tunisia, 2023)
- **What**: Smartphone app using AI face recognition to identify people for Alzheimer's patients. Patient points camera at a person; the app identifies them and shows their name, relationship, and context.
- **Tech**: Microsoft Face API (Azure Cognitive Services) for face recognition; Azure Maps for location/safety features.
- **Built by**: RedWalls, a student team from Tunisia's National Institute of Applied Science and Technology (Imagine Cup finalist).
- **Features**: Image gallery with descriptions/dates, cognitive games, schedule tool, emergency button. Companion caregiver app with real-time location sharing and geofence alerts.
- **Evidence**: No clinical trials. Team planned user trials but no published results.
- **Source**: [Microsoft News Centre Europe](https://news.microsoft.com/europe/features/i-remember-an-app-that-helps-people-with-alzheimers-recognize-faces-using-ai/)

### Memory Lane (2025)
- **What**: NLP-driven face recognition system for Alzheimer's patients and caregivers.
- **Tech**: CNN architecture generating face embeddings; L2 distance comparison against stored embeddings. Transformer-based intent classification for voice input. MongoDB backend. Offline speech recognition. Text-to-speech output.
- **Architecture**: Four phases -- offline speech recognition, intent classification, face recognition, information retrieval and communication.
- **Evidence**: Published in SoftwareX (September 2025) as a software paper. Also published as Springer LNNS vol 1344 (SoCTA 2024). No clinical trial data.
- **Status**: Paper + prototype only. Code is bundled as supplementary zip with Springer chapter. **No public GitHub repo** — checked ElsevierSoftwareX GitHub org and both author profiles. Not a usable open-source project.
- **Limitations vs Zekra**: No knowledge graph, no memory/narrative layer (retrieves person info, not shared experiences), no multimodal VLM (uses classical CNN embeddings), no caregiver management interface.
- **Source**: [ScienceDirect - SoftwareX](https://www.sciencedirect.com/science/article/pii/S2352711025002493), [Springer](https://link.springer.com/chapter/10.1007/978-981-96-5958-6_20)

### MedaCareLLM / CareYaya Smart Glasses (2024)
- **What**: AI-powered smart glasses for dementia patients. Uses facial recognition to identify familiar faces and delivers information via bone-conduction earphone.
- **Tech**: Custom LLM ("MedaCareLLM"), facial recognition, object recognition. Specific models/vendors not disclosed.
- **Features**: Face identification with audio prompts, medication bottle reading with dose reminders, object identification for safety. OpenMind Project collects video/audio/gaze data for disease progression tracking.
- **Status**: Live-demonstrated at TechCrunch Disrupt 2024. Commercial availability timeline not disclosed. No clinical trial data published.
- **Source**: [Healthcare Digital](https://healthcare-digital.com/technology-and-ai/careyayas-medacarellm-ai-glasses-support-dementia-patients)

### Timeless
- **What**: Mobile app using AI-powered facial recognition to help dementia patients remember people. Takes a photo, identifies who's in it, provides name and relationship.
- **Evidence**: No published clinical evidence found.
- **Source**: [A Place for Mom - Dementia Apps](https://www.aplaceformom.com/caregiver-resources/articles/dementia-apps)

### GoodTimes (2024)
- **What**: AI-driven interactive multimodal photo album for personalized reminiscence. Uses voice assistant to converse with users about their photos.
- **Tech**: Google Dialogflow for NLU, OpenAI GPT-3.5 Turbo, Neo4j knowledge graph storing relationships between people/places/times/stories. "Who-What-When-Where" conversational framework.
- **Study results** (n=13, ages 58-84): 92% favorable experience, 100% said it triggered pleasant memories, 85% reported increased happiness, 92% rated easy to use.
- **Limitations**: Small convenience sample of cognitively intact adults (not dementia patients). Brief study period.
- **Source**: [PMC / JMIR Aging](https://pmc.ncbi.nlm.nih.gov/articles/PMC10848130/)

### Key Gap Zekra Fills
None of these tools combine: (a) face matching across different ages/life stages, (b) a knowledge graph of relationships and shared memories, and (c) warm narrative retrieval that explains *why* someone is familiar through shared history. Most existing tools provide a name tag; Zekra provides a story.

---

## 2. Research on AI/Technology for Dementia Care: Benefits and Risks

### Benefits

**Reminiscence therapy is evidence-backed.** Cochrane reviews confirm effectiveness for quality of life, cognitive function, communication, and mood in dementia patients. Digital formats (apps, VR, multimedia) offer greater personalization and accessibility than traditional methods. ([PubMed](https://pubmed.ncbi.nlm.nih.gov/31984570/), [Sage Journals](https://journals.sagepub.com/doi/10.1177/1090198114537067))

**Digital reminiscence therapy meta-analysis (2026)**: Systematic review and meta-analysis found digital RT delivered via VR, mobile apps, or multimedia may improve cognitive function and reduce neuropsychiatric symptoms, with greater personalization than paper-based approaches. ([BMC Neurology](https://link.springer.com/article/10.1186/s12883-026-04759-y))

**VR-based reminiscence** improved both cognitive function and subjective well-being, with tablet-based delivery dramatically improving well-being even in users with no prior tablet experience. ([Tandfonline](https://www.tandfonline.com/doi/full/10.1080/23311908.2021.1968991))

**Optimal parameters**: Sessions of ~45 minutes, small groups, 8-12 weeks duration. Mild-to-moderate dementia patients benefit most. Photographs, videos, and music associated with personal past experiences are most effective triggers. ([PubMed](https://pubmed.ncbi.nlm.nih.gov/31984570/))

**AI + knowledge graphs for dementia care**: DEMENTIA-PLAN framework (2025) uses dual knowledge graphs (daily routines + life memories) with RAG to generate personalized, empathetic responses. Adding the memory KG produced substantial gains in empathy scores (7.56 to 8.40 on a 10-point scale). The system matched human caregiver performance in empathy. ([arXiv](https://arxiv.org/html/2503.20950v1))

**Knowledge graph recommender systems**: A Neo4j-based KG for dementia care, built from 1,012 real cases plus clinical guidelines, achieved high usability scores with 56 caregivers. Expert-reviewed personalized care plans generated within 24 hours. ([PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC10565620/))

### Risks

**Caregiver digital literacy**: Many caregivers report limited confidence in using technology; high staff turnover makes continuous training difficult.

**VR cost and resources**: VR-based approaches are expensive and resource-intensive, limiting scalability.

**AI limitations**: DEMENTIA-PLAN's full system still showed gaps vs. human caregivers in problem-solving (8.60 vs 9.32) and coherence (8.95 vs 9.46), suggesting AI should augment rather than replace human care.

**Facial recognition accuracy drops with age**: Commercial FER tools (Amazon Rekognition, Face++, Microsoft Face, Sighthound) show significant performance drops on elderly faces. ([arXiv](https://arxiv.org/html/2502.02618v1))

**False identification risk**: Incorrectly identifying a person could cause confusion, distress, or mistrust in an already vulnerable patient.

---

## 3. Design Guidelines for Technology for People with Cognitive Impairment

### AbilityNet "Designing for Dementia" Guidelines

Comprehensive guidelines from AbilityNet, a UK accessibility charity. Key recommendations:

**Typography**
- Sans-serif fonts (Arial, Verdana), minimum 12pt, user-adjustable size
- Left-aligned text; avoid centered or justified layouts
- Bold sparingly for emphasis; avoid italics, underlines, ALL CAPS
- One idea per paragraph, one subject per sentence

**Color and Contrast**
- Minimum 4.5:1 contrast ratio for text; 3:1 for large text
- Avoid blue for UI interactive elements (aging vision issue)
- Don't rely on color alone; use patterns, underlines, other cues
- Solid backgrounds behind text; never overlay text on images

**Navigation**
- Descriptive, unambiguous headings reflecting content hierarchy
- Clear breadcrumb trails; consistent link placement
- Descriptive link text (never "click here")
- Break content into small scannable chunks

**Language**
- Simple words, fewer syllables, no jargon or acronyms
- Direct active voice; avoid abstract concepts
- Respectful language: never "suffers from dementia"
- Clear examples for any required input formats

**Interaction**
- Permanent visible labels beside input fields (not placeholder text)
- Face ID/biometric auth instead of passwords
- Auto-complete, "remember me" options
- Extended session timeouts with advance warning
- Minimum 48x48 pixel touch targets
- No auto-advancing carousels or auto-playing video

**Cognitive Load**
- Focus on single discrete tasks
- Break complex processes into steps
- Save progress for later resumption
- Remove sidebar ads and distractions near content
- Account for energy/attention fluctuations throughout day

**Source**: [AbilityNet](https://abilitynet.org.uk/factsheets/designing-dementia)

### PMC Concept Analysis: Technology Usability for Dementia

Key dementia-specific usability attributes beyond standard usability (effectiveness, efficiency, satisfaction):

- **Intuitiveness**: Users understand interactions without prior instruction
- **Simplicity**: Clean design minimizing cognitive load
- **Personalization**: Tailored to individual needs and disease progression
- **Adaptability**: Technology adjusts as symptoms evolve

Specific recommendations:
- Large, clearly visible buttons with minimal screen distractions
- Audio options with lower-pitched voices (age-related hearing loss)
- Explicit wayfinding to prevent users feeling "lost"
- Summary features for future reference (addressing memory limitations)

Critical barrier: 40% of people with dementia need additional assistance to navigate technology. No standardized evaluation methods exist for this population.

**Source**: [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC11255540/)

### Mobile App Design for Older Adults (Systematic Review)

9 thematic areas for mobile usability: UI design, physical considerations, screen size, interaction challenges, meeting user needs, self-awareness of needs, stigma mitigation, technological inexperience, and technical support availability. Linear navigation paths and clear menu hierarchies are the most effective at reducing cognitive load.

**Source**: [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC12350549/), [JMIR mHealth](https://mhealth.jmir.org/2023/1/e43186)

### Co-Design Principles
- Conduct research WITH people living with dementia, not just about them
- Use smaller focus groups addressing single activities
- Employ topic guides and external memory aids during sessions
- Co-design promotes inclusion and challenges stigma-based assumptions

---

## 4. Digital Memory Books and Life Story Work

### Evidence Base

**Life Story Books (LSBs) are well-established in dementia care.** Systematic reviews confirm LSBs improve quality of life, cognition, communication, and mood for patients, and reduce distress and improve quality of life for caregivers. Staff who viewed patients' LSBs demonstrated greater empathy and lower workload burden. ([Cambridge Core](https://www.cambridge.org/core/journals/international-psychogeriatrics/article/life-story-books-for-people-with-dementia-a-systematic-review/D1FC858652BD40FC5551356474AEC368), [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC5034922/))

**Updated review (2018-2023)**: Confirms continued evidence for LSBs improving neuropsychiatric symptoms and reducing distress. Video LSBs show particular promise. Need for more RCTs with detailed protocols. ([ScienceDirect](https://www.sciencedirect.com/science/article/abs/pii/S1064748124001246))

**Digital Life Story Books (2024)**: Study on maintaining sense of self in older adults with memory difficulties. Digital format facilitates multimedia (photos, videos, music) and easier sharing with care teams. ([Tandfonline](https://www.tandfonline.com/doi/full/10.1080/03601277.2024.2383830))

**Online Life Story Book RCT**: Randomized controlled trial on effects of digital reminiscence for people with very mild dementia and their caregivers. ([PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC8443059/))

### Existing Digital LSB Tools

**Emobook**: Tablet app for Digital Life Story Book workshops in therapeutic day care. Captures emotional responses associated with each memory, enabling mood tracking and personalized interventions. Adapted for reminiscence-focused music therapy through participatory design with interdisciplinary team (interaction designer, software engineer, music therapist). Presented at MobileHCI '20. ([ACM](https://dl.acm.org/doi/10.1145/3406324.3410717), [Springer](https://link.springer.com/chapter/10.1007/978-3-031-55319-6_2))

**InspireD**: Reminiscence app specifically for people living with dementia. ([Dementia Services Ireland](https://dementia.ie/2021/05/inspired-reminiscence-app-for-people-living-with-dementia/))

### Relevance to Zekra
Zekra is essentially a **smart, AI-powered digital life story book** -- but one that activates automatically through photo recognition rather than manual browsing. The knowledge graph acts as a structured life story, and the agent narrates it warmly. This positions Zekra in a well-evidenced therapeutic category (reminiscence therapy via LSBs) while adding novel AI-driven activation.

---

## 5. Face Recognition Technology in Dementia Care

### For Detecting/Diagnosing Dementia
- Deep learning (Xception architecture) can differentiate faces of patients with mild dementia from those without, potentially as a facial biomarker. ([MDPI](https://www.mdpi.com/2306-5354/10/7/862))
- AI screening via facial complexion analysis shows promise. ([PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC7880359/))

### For Monitoring Patient Emotions
- FaceReader can identify emotional responses to different interventions (music showed most positive effects). ([Frontiers](https://www.frontiersin.org/journals/psychology/articles/10.3389/fpsyg.2021.707809/full))
- Scoping review of AI-based emotion recognition in dementia through facial expression -- 11 studies primarily using deep neural networks. ([ScienceDirect](https://www.sciencedirect.com/science/article/abs/pii/S1568163725003216))

### For Helping Patients Recognize Others (Most relevant to Zekra)
- Memory Lane (CNN embeddings + L2 distance) is the most technically similar published system.
- MedaCareLLM smart glasses use face recognition to prompt patient about who they're seeing.
- I-Remember uses Microsoft Face API for the same purpose.
- **Key challenge**: Commercial face recognition tools show significant accuracy drops on elderly faces. This is a known problem.
- **Cross-age face recognition** (matching a person across decades) remains a hard computer vision problem. Zekra's approach of using Gemma 4's multimodal reasoning rather than pure embedding distance is a differentiator.

### Smart Glasses for Cognitive Impairment
A 2025 scoping review in JAMDA examined smart glasses for older adults with cognitive impairment, finding the technology promising but early-stage. ([JAMDA](https://www.jamda.com/article/S1525-8610(25)00348-2/fulltext))

---

## 6. Ethical Considerations for AI-Assisted Dementia Care

### Core Ethical Principles (from PMC review)

Five foundational principles identified for ethical AI in dementia care:

1. **Beneficence**: Systems should serve the common good and improve care outcomes
2. **Non-maleficence**: Design must avoid harms; protect privacy and security
3. **Autonomy**: Human judgment central; AI should inform, not replace decisions
4. **Fairness**: Guard against bias; ensure equitable outcomes across populations
5. **Explicability**: Transparency and accountability to enable trust

**Source**: [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC9289969/)

### Consent and Capacity

- Dementia patients have fluctuating decision-making capacity, making traditional one-time consent inadequate
- Consent should be an ongoing process accounting for changing cognitive abilities
- Under GDPR, a third party can consent on behalf of someone incapacitated (must prove authority), but GDPR has no specific provisions for cognitive impairment
- HIPAA similarly lacks dementia-specific consent frameworks
- **Graduated consent models** are emerging: allowing individuals to specify data handling at different stages of cognitive decline (like a "living will for your digital self")
- Terms like "pseudonymization" and "coded sample" may not be understood by patients or families

**Sources**: [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC11832540/), [Physiopedia](https://www.physio-pedia.com/Informed_Consent_With_People_Who_Have_Dementia), [HanhDBrown](https://hanhdbrown.com/digital-privacy-dementia-memory-preservation/)

### Privacy and Data

- Biometric data (face photos) is especially sensitive under GDPR Article 9 (special category data)
- Principle of **data minimization**: collect only what's necessary
- **Federated learning** can process data locally before sending anonymized aggregates
- Patient photos and medical data should ideally stay local (supports Zekra's offline-first architecture)
- Family members may have conflicting interests regarding data sharing

### Dignity and Autonomy

- Technology should "initiate rather than replace dialogue" with patients
- Avoid excessive medicalization that reduces care to measurable data points
- Preserve the person's sense of agency and self
- Recognize that "ageing in place" sometimes reflects caregiver preferences, not patient wishes
- Maintaining human contact within care relationships is non-negotiable

### Bias and Fairness

- Training data representativeness is critical: self-selected participants limit demographic diversity
- Face recognition accuracy varies significantly across age, race, and gender
- Systems must be tested across diverse populations
- Commercial FER tools show significant performance drops on elderly faces

### Design Recommendations for Ethical AI in Dementia Care

1. **Multi-disciplinary oversight**: Include healthcare professionals, ethicists, technical experts, and patient representatives
2. **Human-centered design**: Engage patients AND caregivers through trusted panels
3. **Transparent evaluation**: Rigorous testing with published results
4. **Ongoing monitoring**: "Everyday ethics" emerges through implementation; design alone cannot anticipate all challenges
5. **Clear responsibility chains**: Who responds to alerts? Who makes decisions? Coordination must be explicit.
6. **Avoid dehumanization**: AI companions should supplement, never replace, human relationships

**Sources**: [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC9289969/), [Tandfonline](https://www.tandfonline.com/doi/full/10.1080/10447318.2025.2531274), [Sage Journals](https://journals.sagepub.com/doi/10.1177/14713012251341374), [Frontiers](https://www.frontiersin.org/journals/digital-health/articles/10.3389/fdgth.2025.1643238/full)

### Implications for Zekra

| Concern | Zekra's Approach | Remaining Risk |
|---------|-----------------|----------------|
| Data privacy | Offline-first, local storage | Caregiver device security |
| Consent | Caregiver manages data entry | Patient may not understand/consent to face matching |
| Misidentification | KG provides rich context beyond just a name | Wrong identification could cause distress |
| Dignity | Warm narrative framing, shared memories | Must avoid patronizing language/design |
| Bias | Gemma 4 multimodal rather than commercial FR | Still need to test across ethnicities, ages |
| Autonomy | Patient-initiated (takes/uploads photo) | Could feel surveilling if always-on |

---

## 7. Most Comparable Systems to Zekra (Competitive Landscape)

| System | Face Recognition | Knowledge Graph | Memory/Narrative | Offline | Status |
|--------|-----------------|-----------------|-----------------|---------|--------|
| **Zekra** | Gemma 4 multimodal | KGLite (people through time) | Shared memories, warm narrative | Yes | In development |
| **I-Remember** | Microsoft Face API | No | Photo descriptions only | No | Pre-launch |
| **Memory Lane** | CNN embeddings | No | NLP retrieval from MongoDB | Partial (offline speech) | Published 2025 |
| **MedaCareLLM** | Proprietary | Unknown | Audio prompts | No | Demoed 2024 |
| **Timeless** | AI (unspecified) | No | Name + relationship only | No | Commercial |
| **GoodTimes** | No (manual photos) | Neo4j (people/places/times) | Conversational storytelling | No | Research 2024 |
| **DEMENTIA-PLAN** | No | Dual KG (routine + memory) | Life memory graph + RAG | No | Research 2025 |
| **Emobook** | No | No | Multimedia life story | No | Research app |

**Zekra's unique combination**: face matching across ages + structured knowledge graph + warm narrative retrieval + offline-first. No existing system combines all four.

---

## 8. Key Takeaways for Zekra Development

1. **Zekra sits in a well-evidenced therapeutic category** (reminiscence therapy / digital life story books). This is not speculative -- Cochrane reviews and multiple systematic reviews confirm the approach works.

2. **The photo-triggered activation is novel.** Existing LSBs require manual browsing; existing face recognition apps provide only a name. Zekra bridges the gap by using face recognition to trigger a personalized life story.

3. **The knowledge graph approach has recent academic validation.** DEMENTIA-PLAN (2025) demonstrated that a memory-focused KG significantly improves empathy in AI responses. Zekra's KG of people through time is architecturally similar but patient-facing rather than caregiver-facing.

4. **Design for dementia is well-documented.** AbilityNet and PMC guidelines provide concrete specs: 48px touch targets, 4.5:1 contrast, sans-serif fonts, no auto-play, linear navigation, persistent labels, biometric auth, single-task focus.

5. **Offline-first is ethically and practically correct.** Literature strongly supports local data storage for patient privacy and supports care facility use where internet is unreliable.

6. **Face recognition accuracy on elderly faces is a known problem.** Must be transparent about confidence levels and gracefully handle misidentification.

7. **Consent and autonomy need explicit design.** Graduated consent models, caregiver-managed data with patient awareness, clear data lifecycle policies.

8. **The competitive landscape is sparse and early-stage.** No commercial product combines face recognition + knowledge graph + narrative memory + offline. This is a genuine gap.
