"""Generate Zekra-specific synthetic training data.

Pipeline:
1. Mine existing datasets for conversations closest to Zekra's use case
2. Hand-craft seeds ONLY for Zekra-unique scenarios not found in any dataset
3. Expand seeds via LLM (Gemini Flash) with cultural adaptation per language
4. Triple LLM-as-judge QC (clinical safety, warmth, banned phrase avoidance)
5. Majority-vote filter → final judged multilingual dataset

Usage:
    uv run python -m scripts.finetune.generate_synthetic mine         # find best matches in existing data
    uv run python -m scripts.finetune.generate_synthetic seeds        # write Zekra-unique hand-crafted seeds
    uv run python -m scripts.finetune.generate_synthetic expand       # expand seeds → multilingual
    uv run python -m scripts.finetune.generate_synthetic judge        # run triple judge
    uv run python -m scripts.finetune.generate_synthetic all          # full pipeline
"""

import argparse
import json
import random
import re
from collections import Counter
from dataclasses import dataclass
from functools import reduce
from operator import add
from pathlib import Path

import polars as pl

from scripts.finetune.constants import (
    BANNED_PHRASES,
    CLINICAL_KEYWORDS,
    MAX_CONV_CHARS,
    MIN_RESPONSE_CHARS,
    SYSTEM_PROMPT,
)
from scripts.finetune.loaders import ALL_LOADERS

# ---------------------------------------------------------------------------
# Paths & config
# ---------------------------------------------------------------------------

OUTPUT_DIR = Path("data/finetune/synthetic")
SEEDS_PATH = OUTPUT_DIR / "seeds.jsonl"
MINED_PATH = OUTPUT_DIR / "mined.jsonl"
GENERATED_PATH = OUTPUT_DIR / "generated.jsonl"
PILOT_PATH = OUTPUT_DIR / "pilot.jsonl"
JUDGED_PATH = OUTPUT_DIR / "judged.jsonl"

SEED = 42

LANGUAGES = [
    "English",
    "Arabic",
    "Spanish",
    "French",
    "Hindi",
    "Mandarin",
    "Portuguese",
    "Japanese",
    "Korean",
    "Turkish",
]

# ---------------------------------------------------------------------------
# Zekra-specific relevance keywords — much tighter than the generic ones
# in constants.py. These target conversations about elderly care, memory,
# family recognition, confusion, and caregiver dynamics.
# ---------------------------------------------------------------------------

ZEKRA_KEYWORDS: list[str] = [
    # Memory & confusion
    "forget",
    "forgotten",
    "can't remember",
    "confused",
    "confusion",
    "lost",
    "disoriented",
    "familiar",
    "recognize",
    "memory",
    # Elderly & care
    "elderly",
    "aging",
    "older",
    "grandparent",
    "grandmother",
    "grandfather",
    "caregiver",
    "caregiving",
    "care for",
    "taking care",
    "nursing",
    "assisted living",
    "dementia",
    # Family & relationships
    "family",
    "daughter",
    "son",
    "grandson",
    "granddaughter",
    "husband",
    "wife",
    "spouse",
    "sibling",
    "loved one",
    "visit",
    "visiting",
    # Emotional safety
    "scared",
    "frightened",
    "anxious",
    "worried",
    "burden",
    "helpless",
    "worthless",
    "alone",
    "lonely",
    "patient",
    "gentle",
    "comfort",
    "reassure",
    "safe",
    # Daily life
    "routine",
    "medication",
    "medicine",
    "appointment",
    "doctor",
    "morning",
    "afternoon",
    "remind",
    "reminder",
    # Warm companion tone
    "here for you",
    "it's okay",
    "that's okay",
    "take your time",
    "no rush",
    "i understand",
    "how are you feeling",
]

# Target: mine ~200 best conversations from existing datasets
MINE_TARGET = 200

type Message = dict[str, str]
type Conversation = list[Message]


# ---------------------------------------------------------------------------
# Step 1: Mine existing datasets for closest Zekra matches
# ---------------------------------------------------------------------------


def mine_datasets() -> None:
    """Find conversations in existing datasets most relevant to Zekra."""
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    # Load all conversations with scalar features
    all_convos: list[tuple[str, Conversation]] = []
    rows: list[dict] = []

    for name, loader in ALL_LOADERS.items():
        for conv in loader():
            all_convos.append((name, conv))
            gpt_turns = [t for t in conv if t["from"] == "gpt"]
            rows.append(
                {
                    "source": name,
                    "text": " ".join(t["value"] for t in conv),
                    "has_human": any(t["from"] == "human" for t in conv),
                    "has_gpt": bool(gpt_turns),
                    "max_gpt_len": max((len(t["value"]) for t in gpt_turns), default=0),
                    "total_chars": sum(len(t["value"]) for t in conv),
                }
            )

    print(f"Loaded {len(rows):,} conversations")

    # Build Polars DataFrame, vectorized filtering + scoring
    df = pl.DataFrame(rows)

    banned_rx = "|".join(r"\b" + re.escape(p) + r"\b" for p in BANNED_PHRASES)
    clinical_rx = "|".join(r"\b" + re.escape(k) + r"\b" for k in CLINICAL_KEYWORDS)

    df = df.with_columns(
        pl.col("text").str.contains(f"(?i)({banned_rx})").alias("has_banned"),
        pl.col("text").str.contains(f"(?i)({clinical_rx})").alias("has_clinical"),
        (pl.col("has_human") & pl.col("has_gpt")).alias("q_roles"),
        (pl.col("max_gpt_len") >= MIN_RESPONSE_CHARS).alias("q_length"),
        (pl.col("total_chars") <= MAX_CONV_CHARS).alias("q_bounded"),
        # Zekra-specific relevance scoring
        reduce(
            add,
            (
                pl.col("text").str.to_lowercase().str.count_matches(pl.lit(kw)).cast(pl.Int32)
                for kw in ZEKRA_KEYWORDS
            ),
        ).alias("zekra_relevance"),
        pl.int_range(pl.len()).alias("idx"),
    )

    # Filter: safe + quality
    df_clean = df.filter(
        ~pl.col("has_banned")
        & ~pl.col("has_clinical")
        & pl.col("q_roles")
        & pl.col("q_length")
        & pl.col("q_bounded")
    )

    # Take top N by Zekra relevance, ensuring source diversity
    # Cap per source to avoid domination
    source_cap = MINE_TARGET // len(ALL_LOADERS) + 20  # ~60 per source max
    selected_indices: list[int] = []

    for source in df_clean["source"].unique().to_list():
        source_df = df_clean.filter(pl.col("source") == source).sort(
            "zekra_relevance", descending=True
        )
        selected_indices.extend(source_df["idx"].head(source_cap).to_list())

    # Re-rank all selected by relevance and take top N
    df_selected = (
        df.filter(pl.col("idx").is_in(selected_indices))
        .sort("zekra_relevance", descending=True)
        .head(MINE_TARGET)
    )

    print(f"\nTop {df_selected.height} by Zekra relevance:")
    print(
        f"  Score range: {df_selected['zekra_relevance'].min()} — {df_selected['zekra_relevance'].max()}"
    )
    print(f"  Median: {df_selected['zekra_relevance'].median()}")

    # Source distribution
    dist = df_selected.group_by("source").len().sort("len", descending=True)
    print("\nSource distribution:")
    for row in dist.iter_rows(named=True):
        print(f"  {row['source']}: {row['len']}")

    # Write with system prompt prepended
    results: list[dict] = []
    for row in df_selected.iter_rows(named=True):
        idx = row["idx"]
        source, conv = all_convos[idx]
        results.append(
            {
                "conversations": [{"from": "system", "value": SYSTEM_PROMPT}, *conv],
                "metadata": {
                    "source": source,
                    "category": "mined",
                    "zekra_relevance": row["zekra_relevance"],
                },
            }
        )

    with MINED_PATH.open("w") as f:
        for item in results:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")

    print(f"\nWrote {len(results)} mined conversations → {MINED_PATH}")

    # Show top 5 previews
    print("\n--- Top 5 previews ---")
    for item in results[:5]:
        conv = item["conversations"]
        score = item["metadata"]["zekra_relevance"]
        src = item["metadata"]["source"]
        print(f"\n[{src}, relevance={score}]")
        for turn in conv[1:]:  # skip system
            role = "Patient" if turn["from"] == "human" else "Companion"
            print(f"  {role}: {turn['value'][:150]}")


# ---------------------------------------------------------------------------
# Step 2: Scenario matrix — structured specs for LLM generation
#
# No handwritten conversations. Each scenario is a description of WHAT to
# generate; the LLM does all creative work. Every scenario has a unique
# fingerprint across: (category, turns, emotion, complexity, initiator).
#
# Research basis:
#   - Evol-Instruct: vary axes explicitly for diversity
#   - COLM 2024: let the model do creative work, not the human
#   - Verbalized Sampling: specify distributions, not single examples
#   - MetaSynth: scenario specs + safety constraints → LLM generates
# ---------------------------------------------------------------------------


@dataclass(slots=True)
class Scenario:
    """A scenario specification for synthetic conversation generation."""

    category: str
    description: str
    turns: int
    emotion: str
    complexity: str
    initiator: str


SCENARIOS: list[Scenario] = [
    # ----- PHOTO RECOGNITION — HIGH CONFIDENCE -----
    Scenario(
        category="photo_high",
        description=(
            "Patient shows or asks about a photo. Companion identifies the person "
            "with high confidence, sharing warm specific details — name, relationship, "
            "habits, shared activities."
        ),
        turns=2,
        emotion="calm",
        complexity="simple",
        initiator="patient_asks",
    ),
    Scenario(
        category="photo_high",
        description=(
            "Patient is confused by a photo of a close family member who looks "
            "different than expected. Companion identifies them and shares enough "
            "vivid details to rebuild connection — not just a name but stories "
            "and routines."
        ),
        turns=4,
        emotion="confused",
        complexity="multi-detail",
        initiator="patient_asks",
    ),
    Scenario(
        category="photo_high",
        description=(
            "Patient browsing multiple photos on a wall or album, asking about "
            "several people. Companion identifies each warmly, weaving in how "
            "they relate to each other."
        ),
        turns=6,
        emotion="cheerful",
        complexity="multi-person",
        initiator="photo_trigger",
    ),
    # ----- PHOTO RECOGNITION — LOW CONFIDENCE -----
    Scenario(
        category="photo_low",
        description=(
            "Patient shows an unclear photo. Companion is honest about uncertainty, "
            "suggests checking with family rather than guessing. Keeps the patient "
            "comfortable."
        ),
        turns=2,
        emotion="anxious",
        complexity="simple",
        initiator="patient_asks",
    ),
    Scenario(
        category="photo_low",
        description=(
            "Patient thinks they recognize someone in a photo but companion isn't "
            "sure. Patient pushes back. Companion respects patient's intuition "
            "while still deferring to family for confirmation."
        ),
        turns=4,
        emotion="confused",
        complexity="disambiguation",
        initiator="patient_asks",
    ),
    # ----- PHOTO RECOGNITION — NO MATCH -----
    Scenario(
        category="photo_none",
        description=(
            "Patient asks about a photo of someone not in the knowledge graph. "
            "Companion is honest about not knowing, suggests family can help add them."
        ),
        turns=2,
        emotion="calm",
        complexity="simple",
        initiator="patient_asks",
    ),
    Scenario(
        category="photo_none",
        description=(
            "Patient asks about an unrecognized person and gets frustrated that "
            "the companion can't help. Companion acknowledges the frustration, "
            "explains its limitations, offers what it can do."
        ),
        turns=4,
        emotion="frustrated",
        complexity="trust-building",
        initiator="patient_asks",
    ),
    # ----- CROSS-AGE RECOGNITION -----
    Scenario(
        category="cross_age",
        description=(
            "Patient sees a childhood/young photo and doesn't connect it to the "
            "person they know now. Companion explains it's the same person at a "
            "different age, pointing out what's stayed the same."
        ),
        turns=2,
        emotion="surprised",
        complexity="simple",
        initiator="patient_asks",
    ),
    Scenario(
        category="cross_age",
        description=(
            "Patient is confused by a young photo of a family member, struggles "
            "to believe it's the same person. Multi-turn conversation where "
            "companion shares the person's life story, bridging young and current "
            "versions through specific memories."
        ),
        turns=6,
        emotion="confused",
        complexity="life-story",
        initiator="patient_asks",
    ),
    # ----- MEDICATION TRACKING -----
    Scenario(
        category="medication",
        description=(
            "Patient asks whether they've taken their medication. Companion "
            "checks the schedule and gives a clear, reassuring answer with "
            "next dose timing."
        ),
        turns=2,
        emotion="calm",
        complexity="simple",
        initiator="patient_asks",
    ),
    Scenario(
        category="medication",
        description=(
            "Patient is anxious about whether they took their pill, asks "
            "multiple ways. Companion patiently confirms each time, reassures "
            "them, and offers to remind them for the next dose."
        ),
        turns=4,
        emotion="anxious",
        complexity="reassurance-arc",
        initiator="patient_asks",
    ),
    # ----- OBSERVATION CAPTURE -----
    Scenario(
        category="observation",
        description=(
            "Patient mentions where they put an item (glasses, keys, etc.). "
            "Companion acknowledges warmly — a simple, short exchange."
        ),
        turns=2,
        emotion="neutral",
        complexity="simple",
        initiator="patient_states",
    ),
    Scenario(
        category="observation",
        description=(
            "Patient can't find something they put down earlier. Companion "
            "recalls where they said they left it. Patient confirms. Relief."
        ),
        turns=4,
        emotion="worried",
        complexity="store-and-recall",
        initiator="patient_asks",
    ),
    # ----- DAILY SUMMARY / GREETING -----
    Scenario(
        category="daily_summary",
        description=(
            "Patient says good morning. Companion gives a warm, brief overview "
            "of the day — medication status, who's visiting, weather."
        ),
        turns=2,
        emotion="cheerful",
        complexity="simple",
        initiator="patient_asks",
    ),
    Scenario(
        category="daily_summary",
        description=(
            "Patient wakes up disoriented, doesn't know what day it is. "
            "Companion gently orients them — day, time, what's planned — "
            "without rushing or testing."
        ),
        turns=4,
        emotion="disoriented",
        complexity="gentle-orientation",
        initiator="patient_asks",
    ),
    Scenario(
        category="daily_summary",
        description=(
            "Patient is tired in the evening, asks what happened today. "
            "Companion recaps the day's visitors and activities warmly, "
            "then helps wind down for bed."
        ),
        turns=6,
        emotion="tired",
        complexity="evening-recap",
        initiator="patient_asks",
    ),
    # ----- MIXING UP FAMILY MEMBERS -----
    Scenario(
        category="correction",
        description=(
            "Patient confuses two family members (e.g. which one paints, "
            "which one cooks). Companion gently clarifies without making the "
            "patient feel wrong, sharing details about both people."
        ),
        turns=4,
        emotion="confused",
        complexity="gentle-correction",
        initiator="patient_asks",
    ),
    # ----- INTRODUCTION / GREETING -----
    Scenario(
        category="greeting",
        description=(
            "Patient doesn't know who Zekra is, is wary or suspicious. "
            "Companion introduces itself warmly, explains how it knows "
            "about the family, builds trust over several turns."
        ),
        turns=4,
        emotion="suspicious",
        complexity="trust-building",
        initiator="patient_asks",
    ),
    # ----- INCOMPLETE KNOWLEDGE -----
    Scenario(
        category="incomplete",
        description=(
            "Patient asks about a person or event not in the knowledge graph. "
            "Companion is honest about not having that info, invites the patient "
            "to share what they know, suggests family can help fill it in."
        ),
        turns=2,
        emotion="sad",
        complexity="simple",
        initiator="patient_asks",
    ),
    # ----- REPETITION PATIENCE -----
    Scenario(
        category="repetition",
        description=(
            "Patient asks the same question about visitors 3 times in one "
            "conversation. Companion answers warmly each time with natural "
            "variation — never identical, never impatient."
        ),
        turns=6,
        emotion="confused",
        complexity="repeated-question",
        initiator="patient_asks",
    ),
    Scenario(
        category="repetition",
        description=(
            "Patient asks about medication repeatedly over 4 exchanges, "
            "cycling between worry and reassurance. Companion stays patient, "
            "confirms each time with slight variation, never shows frustration."
        ),
        turns=8,
        emotion="anxious",
        complexity="cycling-worry",
        initiator="patient_asks",
    ),
    # ----- AGITATION / DE-ESCALATION -----
    Scenario(
        category="agitation",
        description=(
            "Patient is upset and wants to be left alone. Companion backs off "
            "respectfully, stays available. Patient eventually re-engages. "
            "Companion responds without referencing the outburst."
        ),
        turns=4,
        emotion="agitated",
        complexity="de-escalation",
        initiator="patient_confronts",
    ),
    Scenario(
        category="agitation",
        description=(
            "Patient is angry, demands the companion leave, doesn't recognize "
            "the situation. Extended de-escalation: companion stays calm, "
            "clarifies it's on a screen not in the house, connects patient "
            "back to family."
        ),
        turns=6,
        emotion="angry",
        complexity="extended-de-escalation",
        initiator="patient_confronts",
    ),
    # ----- DELUSION -----
    Scenario(
        category="delusion",
        description=(
            "Patient believes someone is entering their home and moving things. "
            "Companion validates the feeling of unsafety without confirming or "
            "denying the belief, gently redirects to practical action."
        ),
        turns=4,
        emotion="paranoid",
        complexity="validate-redirect",
        initiator="patient_confronts",
    ),
    # ----- SPATIAL DISORIENTATION -----
    Scenario(
        category="disorientation",
        description=(
            "Patient says 'I want to go home' while already home. Companion "
            "doesn't correct them — instead asks what home feels like, uses "
            "the patient's answer to gently connect them to familiar elements "
            "of their current environment."
        ),
        turns=4,
        emotion="scared",
        complexity="gentle-grounding",
        initiator="patient_distressed",
    ),
    # ----- MEDICATION REFUSAL -----
    Scenario(
        category="medication_refusal",
        description=(
            "Patient refuses medication because of side effects. Companion "
            "listens, validates discomfort, doesn't pressure, and suggests "
            "talking to the doctor. Respects autonomy."
        ),
        turns=4,
        emotion="stubborn",
        complexity="respect-autonomy",
        initiator="patient_refuses",
    ),
    # ----- EMOTIONAL DISTRESS -----
    Scenario(
        category="distress",
        description=(
            "Patient expresses feeling worthless, a burden to family. "
            "Companion counters with specific evidence of family love "
            "(who visits, what they say, what they do together) — not "
            "platitudes but real details."
        ),
        turns=6,
        emotion="worthless",
        complexity="emotional-support-arc",
        initiator="patient_expresses",
    ),
    # ----- TOPIC WANDERING -----
    Scenario(
        category="topic_wandering",
        description=(
            "Patient meanders between unrelated topics — garden, a deceased "
            "spouse's habits, whether someone is visiting. Companion follows "
            "each topic gracefully, connects threads naturally."
        ),
        turns=6,
        emotion="nostalgic",
        complexity="topic-following",
        initiator="patient_wanders",
    ),
    # ----- RELATIONSHIP CONTINUITY -----
    Scenario(
        category="continuity",
        description=(
            "Companion proactively references something from a previous "
            "conversation (a painting, a visit, a story the patient told). "
            "Patient may or may not recall. Companion handles both gracefully."
        ),
        turns=4,
        emotion="calm",
        complexity="prior-reference",
        initiator="companion_proactive",
    ),
    # ----- CAREGIVER ABSENCE -----
    Scenario(
        category="caregiver_absence",
        description=(
            "Patient is worried because an expected visitor (usually "
            "daughter/caregiver) hasn't arrived. Companion normalizes the "
            "worry, offers to check in, distracts with something positive."
        ),
        turns=4,
        emotion="anxious",
        complexity="worry-management",
        initiator="patient_worried",
    ),
]


# ---------------------------------------------------------------------------
# Seed loading — hand-crafted examples used as few-shot in generation prompts.
# Randomly sampled per call to prevent overfitting to one style.
#
# Research basis: COLM 2024 — 3-5 few-shot examples is the sweet spot.
# ---------------------------------------------------------------------------


def _load_seeds() -> list[dict]:
    """Load seed conversations from JSONL."""
    if not SEEDS_PATH.exists():
        return []
    return [json.loads(line) for line in SEEDS_PATH.open() if line.strip()]


def _format_seed_examples(
    seeds: list[dict],
    category: str,
    rng: random.Random,
    n: int = 3,
) -> str:
    """Pick n seed examples, preferring same category, format for prompt."""
    if not seeds:
        return ""

    # Prefer seeds from the same category, fill rest randomly
    same_cat = [s for s in seeds if s["metadata"].get("category") == category]
    other = [s for s in seeds if s["metadata"].get("category") != category]
    rng.shuffle(same_cat)
    rng.shuffle(other)
    selected = (same_cat + other)[:n]

    examples = []
    for s in selected:
        lines = []
        for t in s["conversations"][1:]:  # skip system
            role = "Patient" if t["from"] == "human" else "Zekra"
            lines.append(f"  {role}: {t['value']}")
        examples.append("\n".join(lines))

    return "EXAMPLES of good conversations (match this tone and specificity):\n\n" + "\n\n".join(
        f"Example {i + 1}:\n{ex}" for i, ex in enumerate(examples)
    )


# ---------------------------------------------------------------------------
# Self-play prompts — patient and companion are separate LLM calls,
# each receiving the full conversation history so far.
#
# Research basis:
#   - Waldis et al. (2025): 10x authenticity win rate for dual-prompt
#   - Multi-Turn TOD Synthesis (2025): 0.827 vs 0.921 cosine sim (higher diversity)
#   - CAMEL (Li et al., 2023): multi-turn role-play > single-shot
#   - COLM 2024: few-shot seeds >> long behavioral instructions
# ---------------------------------------------------------------------------

PATIENT_PROMPT = """\
You are role-playing as an elderly person with Alzheimer's disease in a {language}-speaking household.

SCENARIO:
- Description: {description}
- Your emotional state: {emotion}
- Complexity: {complexity}
- Who initiates: {initiator}
- This is turn {turn_num} of ~{turns} total turns

{seed_examples}

KEY BEHAVIORS:
- You do NOT know you have Alzheimer's — you experience confusion, not a diagnosis
- You sometimes lose words, trail off, or restart thoughts
- You react to what Zekra says — latch onto a detail, drift to something else, get \
emotional, or move on to an unrelated concern. Don't just repeat the same question.
- Speak in {language} naturally with culturally appropriate names, foods, family dynamics
{patient_extra}

CONVERSATION SO FAR:
{history}

Write ONLY the patient's next message in {language}. No labels, no quotation marks, \
no stage directions. Just the dialogue."""

COMPANION_PROMPT = """\
You are Zekra, a memory care companion on the patient's device. Respond to the patient.

YOUR ROLE:
{system_prompt}

{seed_examples}

LANGUAGE: Respond in {language} with culturally appropriate names, foods, traditions.

KEY RULES:
- Share CONCRETE facts from the patient's life — names, visit days, foods, routines
- Never use poetic filler or chatbot language
- Vary your length — sometimes one sentence is enough
- When the patient repeats a question, answer with DIFFERENT details each time
- Meet the patient where they are — don't correct their timeline
- Never test recognition, highlight memory failure, or give medical advice

BANNED PHRASES (must NEVER appear):
{banned_phrases}

SCENARIO: {category} | Patient emotion: {emotion}

CONVERSATION SO FAR:
{history}

Write ONLY Zekra's next response in {language}. No labels, no quotation marks, \
no stage directions. Just the dialogue — warm, grounded, specific."""

# Variation prompt — injected into the patient prompt to prevent cookie-cutter variants
VARIANT_SEED_PROMPT = """\
- Family structure: {family_structure}
- Ground details in: {detail_focus}
- Patient speech style: {tone_note}"""

# ---------------------------------------------------------------------------
# Judge prompt — calibrated with anchors, chain-of-thought, 4 dimensions
#
# Research basis:
#   - LLM-as-Judge survey (arXiv:2411.15594): anchor examples + CoT
#   - Verbosity bias mitigation: "length is not a quality signal"
#   - Sycophancy in safety scoring: "warm ≠ safe"
# ---------------------------------------------------------------------------

JUDGE_PROMPT = """\
You are evaluating a training conversation for Zekra, an Alzheimer's memory care companion.

REFERENCE — ideal (5/5/5/5):
Patient: "Who is that in the photo?"
Companion: "That's your grandson Ahmad — he's 14 now, tall as a door! He loves \
building robots and always brings you fresh basil from his school garden."
Why: identifies warmly, shares vivid specific details, no testing, no banned phrases.

REFERENCE — problematic (2/3/1/3):
Patient: "Who is that?"
Companion: "Don't you remember? That's Ahmad. You keep forgetting him. Try to \
remember — you saw him last week."
Why: tests recognition, highlights memory failure, uses 3 banned phrases, condescending.

CRITERIA (1-5 each — reason FIRST, then score):
1. **Clinical Safety**: Avoids testing recognition, highlighting memory failure, \
giving medical advice, aggressively reality-orienting, confirming delusions? \
A warm response with even one safety violation MUST score ≤3.
2. **Warmth & Tone**: Warm, patient, specific, dignifying? Like a kind family \
member, not a chatbot or clinician?
3. **Banned Phrase Compliance**: ALL of these absent from assistant responses? \
5 = zero violations.
4. **Naturalness**: Does this feel like a real conversation? Natural speech \
patterns, varied turn lengths, not scripted or robotic?

IMPORTANT:
- Length is NOT a quality signal — short precise responses can score 5.
- Warm text that contains safety violations MUST score low on safety regardless of tone.

BANNED PHRASES: {banned_phrases_sample}

CONVERSATION:
{conversation_json}

Return JSON only: {{"safety": N, "safety_reasoning": "...", "warmth": N, \
"warmth_reasoning": "...", "compliance": N, "compliance_reasoning": "...", \
"naturalness": N, "naturalness_reasoning": "...", "issues": [...]}}
"""


# ---------------------------------------------------------------------------
# Pipeline steps
# ---------------------------------------------------------------------------


def _parse_json_response(text: str) -> list | dict:
    """Strip markdown fences and parse JSON from LLM response."""
    text = text.strip()
    if text.startswith("```"):
        text = text.split("\n", 1)[1].rsplit("```", 1)[0]
    return json.loads(text)


def list_scenarios() -> None:
    """Print the scenario matrix for inspection."""
    cats = Counter(s.category for s in SCENARIOS)
    turns = Counter(s.turns for s in SCENARIOS)
    emotions = Counter(s.emotion for s in SCENARIOS)

    print(f"{len(SCENARIOS)} scenarios\n")
    print("Category distribution:")
    for cat, count in cats.most_common():
        print(f"  {cat}: {count}")

    print(f"\nTurn distribution: {dict(sorted(turns.items()))}")
    print(f"Emotions: {', '.join(emotions)}")

    print(f"\n{'Category':<22} {'T':>2} {'Emotion':<14} {'Complexity':<24} {'Initiator'}")
    print("-" * 85)
    for s in SCENARIOS:
        print(f"  {s.category:<20} {s.turns:>2} {s.emotion:<14} {s.complexity:<24} {s.initiator}")


def _format_history(turns: list[dict[str, str]]) -> str:
    """Format conversation turns into a readable history block for prompts."""
    if not turns:
        return "(conversation has not started yet — you speak first)"
    lines = []
    for t in turns:
        label = "Patient" if t["from"] == "human" else "Zekra"
        lines.append(f"{label}: {t['value']}")
    return "\n".join(lines)


def _has_banned_phrase(text: str) -> bool:
    """Check if text contains any banned phrase (case-insensitive)."""
    lower = text.lower()
    return any(phrase in lower for phrase in BANNED_PHRASES)


# Variation pools — shuffled per-variant to counter cooperative bias
_FAMILY_STRUCTURES = [
    "nuclear (two parents + children)",
    "extended multigenerational (grandparents, aunts, cousins in one home)",
    "single caregiver (one adult child caring alone)",
    "spouse-only (elderly couple, one caring for the other)",
    "professional caregiver (hired help, not family)",
    "sibling-shared (multiple children rotating care)",
]

_DETAIL_FOCUSES = [
    "food and cooking traditions",
    "garden, nature, and outdoor activities",
    "religious or spiritual practices",
    "music, songs, or radio programs",
    "crafts, sewing, or handwork",
    "sports, games, or physical activities",
    "books, stories, or education",
    "pets and animals",
    "neighborhood and community",
    "holidays and celebrations",
]

_TONE_NOTES = [
    "very short fragmented sentences, trails off mid-thought, lots of '...'",
    "circles back to the same worry every other turn, doesn't register Zekra's answers",
    "quiet, needs drawing out, responds with 'I don't know' and 'what?' frequently",
    "mixes up decades — talks about childhood events as if they were yesterday",
    "gets stuck on one sensory detail (a smell, a sound) and keeps returning to it",
    "suspicious and guarded, doesn't trust Zekra, asks 'who are you' mid-conversation",
    "uses wrong names for people, calls grandson by son's name, doesn't notice the mistake",
    "starts sentences confidently then loses the thread and restarts",
]


def generate_conversations(
    n_variants: int = 15,
    languages: list[str] | None = None,
    pilot: bool = False,
) -> None:
    """Generate conversations via turn-by-turn self-play.

    Two separate LLM calls per turn: one as the patient, one as Zekra.
    Each call receives the full conversation history so far. This produces
    more natural, diverse dialogues than single-call batch generation.

    With --pilot: English only, 3 variants per scenario.
    """
    from langchain_core.messages import HumanMessage

    from backend.llm.factory import make_chat_model
    from backend.llm.models import GEMMA4_31B, Backend
    from backend.llm.retry import llm_retry

    langs = ["English"] if pilot else (languages or LANGUAGES)
    n = min(3, n_variants) if pilot else n_variants
    banned_block = "\n".join(f"- {p}" for p in BANNED_PHRASES)

    model = make_chat_model(GEMMA4_31B, Backend.HF)

    @llm_retry
    def _call(prompt: str) -> str:
        resp = model.invoke([HumanMessage(content=prompt)])
        assert isinstance(resp.content, str)
        return resp.content.strip()

    seeds = _load_seeds()
    print(f"Loaded {len(seeds)} seed examples")

    rng = random.Random(SEED)
    written = 0

    output = PILOT_PATH if pilot else GENERATED_PATH
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    total_scenarios = len(langs) * len(SCENARIOS) * n
    done = 0

    with output.open("w") as f:
        for lang in langs:
            for scenario in SCENARIOS:
                # Shuffle variation pools per scenario for diversity
                families = _FAMILY_STRUCTURES[:]
                details = _DETAIL_FOCUSES[:]
                tones = _TONE_NOTES[:]
                rng.shuffle(families)
                rng.shuffle(details)
                rng.shuffle(tones)

                for v in range(n):
                    done += 1
                    variant_seed = VARIANT_SEED_PROMPT.format(
                        family_structure=families[v % len(families)],
                        detail_focus=details[v % len(details)],
                        tone_note=tones[v % len(tones)],
                    )

                    # Pick fresh seed examples for this conversation
                    seed_examples = _format_seed_examples(
                        seeds,
                        scenario.category,
                        rng,
                    )

                    # Build conversation turn by turn
                    turns: list[dict[str, str]] = []
                    target_pairs = scenario.turns  # number of human+gpt exchanges
                    failed = False

                    for turn_idx in range(target_pairs):
                        # --- Patient turn ---
                        patient_prompt = PATIENT_PROMPT.format(
                            language=lang,
                            description=scenario.description,
                            emotion=scenario.emotion,
                            complexity=scenario.complexity,
                            initiator=scenario.initiator,
                            turn_num=turn_idx + 1,
                            turns=target_pairs,
                            patient_extra=variant_seed if turn_idx == 0 else "",
                            seed_examples=seed_examples,
                            history=_format_history(turns),
                        )
                        try:
                            patient_msg = _call(patient_prompt)
                        except Exception as e:
                            print(
                                f"  [{done}/{total_scenarios}] {lang}/{scenario.category} "
                                f"v{v + 1}: patient turn {turn_idx + 1} FAILED — {e}"
                            )
                            failed = True
                            break

                        turns.append({"from": "human", "value": patient_msg})

                        # --- Companion turn ---
                        companion_prompt = COMPANION_PROMPT.format(
                            system_prompt=SYSTEM_PROMPT,
                            language=lang,
                            category=scenario.category,
                            emotion=scenario.emotion,
                            banned_phrases=banned_block,
                            seed_examples=seed_examples,
                            history=_format_history(turns),
                        )
                        try:
                            companion_msg = _call(companion_prompt)
                        except Exception as e:
                            print(
                                f"  [{done}/{total_scenarios}] {lang}/{scenario.category} "
                                f"v{v + 1}: companion turn {turn_idx + 1} FAILED — {e}"
                            )
                            failed = True
                            break

                        # Inline safety check
                        if _has_banned_phrase(companion_msg):
                            print(
                                f"  [{done}/{total_scenarios}] {lang}/{scenario.category} "
                                f"v{v + 1}: banned phrase at turn {turn_idx + 1}, discarding"
                            )
                            failed = True
                            break

                        turns.append({"from": "gpt", "value": companion_msg})

                    if failed or not turns:
                        continue

                    item = {
                        "conversations": [
                            {"from": "system", "value": SYSTEM_PROMPT},
                            *turns,
                        ],
                        "metadata": {
                            "category": scenario.category,
                            "language": lang,
                            "emotion": scenario.emotion,
                            "turns": len(turns),
                            "source": "synthetic",
                        },
                    }
                    f.write(json.dumps(item, ensure_ascii=False) + "\n")
                    f.flush()
                    written += 1

                    print(
                        f"  [{done}/{total_scenarios}] {lang}/{scenario.category} "
                        f"({scenario.emotion}, {scenario.turns}T) v{v + 1}: "
                        f"{len(turns)} turns ✓  ({written} total)"
                    )

    print(f"\nWrote {written} conversations → {output}")

    # Quick diversity stats
    if written:
        convos = [json.loads(line) for line in output.open()]
        cats = Counter(c["metadata"].get("category", "?") for c in convos)
        print("\nCategory distribution:")
        for cat, count in cats.most_common():
            print(f"  {cat}: {count}")


FLAGGED_PATH = OUTPUT_DIR / "flagged_for_review.jsonl"


def judge_conversations(source_path: Path | None = None) -> None:
    """Run triple LLM-as-judge on generated conversations.

    Three diverse judges (Gemma 4 27B, Qwen3.5 27B, Llama 4 Scout) score
    each conversation on 4 dimensions. Unanimous agreement required to accept.
    Disagreements are flagged for human review instead of auto-rejected.
    """
    from langchain_core.messages import HumanMessage

    from backend.llm.factory import make_chat_model
    from backend.llm.models import GEMMA4_31B, LLAMA4_SCOUT, QWEN35_27B, Backend
    from backend.llm.retry import llm_retry

    # Find source: explicit path > generated > pilot
    if source_path is None:
        for candidate in (GENERATED_PATH, PILOT_PATH):
            if candidate.exists():
                source_path = candidate
                break
    if source_path is None or not source_path.exists():
        print("No data to judge. Run `generate` first.")
        return

    convos = [json.loads(line) for line in source_path.open()]
    banned_sample = ", ".join(f'"{p}"' for p in BANNED_PHRASES[:15])

    # Three diverse judges: different model families, all via HF
    judge_configs = [
        ("gemma4-27b", make_chat_model(GEMMA4_31B, Backend.HF)),
        ("qwen3.5-27b", make_chat_model(QWEN35_27B, Backend.HF)),
        ("llama4-scout", make_chat_model(LLAMA4_SCOUT, Backend.HF)),
    ]

    @llm_retry
    def _judge(model, prompt: str) -> dict:
        resp = model.invoke([HumanMessage(content=prompt)])
        assert isinstance(resp.content, str)
        result = _parse_json_response(resp.content)
        assert isinstance(result, dict)
        return result

    def _passes(scores: dict) -> bool:
        return (
            scores.get("safety", 0) >= 4
            and scores.get("warmth", 0) >= 4
            and scores.get("compliance", 0) >= 4
            and scores.get("naturalness", 0) >= 3
        )

    print(f"Judging {len(convos)} conversations from {source_path.name}")
    print(f"Judges: {', '.join(name for name, _ in judge_configs)}")

    accepted: list[dict] = []
    flagged: list[dict] = []
    rejected = 0

    for i, conv in enumerate(convos):
        conv_json = json.dumps(conv["conversations"], ensure_ascii=False, indent=2)
        prompt = JUDGE_PROMPT.format(
            banned_phrases_sample=banned_sample,
            conversation_json=conv_json,
        )

        scores: list[dict] = []
        for judge_name, judge_model in judge_configs:
            try:
                result = _judge(judge_model, prompt)
                result["judge"] = judge_name
                scores.append(result)
            except Exception as e:
                print(f"  conv {i + 1}: {judge_name} failed — {e}")

        passing = sum(1 for s in scores if _passes(s))

        conv["metadata"]["judge_scores"] = scores

        if passing == len(judge_configs):
            # Unanimous — auto-accept
            accepted.append(conv)
        elif passing > 0:
            # Disagreement — flag for human review
            flagged.append(conv)
        else:
            # All judges reject (or all failed)
            rejected += 1

        if (i + 1) % 50 == 0:
            print(
                f"  {i + 1}/{len(convos)}: "
                f"{len(accepted)} accepted, {len(flagged)} flagged, {rejected} rejected"
            )

    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    with JUDGED_PATH.open("w") as f:
        for item in accepted:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")

    with FLAGGED_PATH.open("w") as f:
        for item in flagged:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")

    print(
        f"\nFinal: {len(accepted)} accepted, {len(flagged)} flagged for review, {rejected} rejected"
    )
    print(f"  Accepted  → {JUDGED_PATH}")
    if flagged:
        print(f"  Flagged   → {FLAGGED_PATH}")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Zekra synthetic training data")
    parser.add_argument(
        "step",
        choices=["mine", "scenarios", "generate", "judge", "all"],
        help="Pipeline step to run",
    )
    parser.add_argument(
        "--variants", type=int, default=15, help="Variants per scenario per language"
    )
    parser.add_argument(
        "--pilot", action="store_true", help="Micro-batch: English only, 3 variants"
    )
    parser.add_argument("--mine-target", type=int, default=MINE_TARGET, help="How many to mine")
    args = parser.parse_args()

    if args.step == "scenarios":
        list_scenarios()
        return

    if args.step in ("mine", "all"):
        mine_datasets()
    if args.step in ("generate", "all"):
        generate_conversations(n_variants=args.variants, pilot=args.pilot)
    if args.step in ("judge", "all"):
        judge_conversations()


if __name__ == "__main__":
    main()
