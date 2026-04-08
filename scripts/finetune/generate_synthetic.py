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
MINED_PATH = OUTPUT_DIR / "mined.jsonl"
SEEDS_PATH = OUTPUT_DIR / "seeds.jsonl"
EXPANDED_PATH = OUTPUT_DIR / "expanded.jsonl"
JUDGED_PATH = OUTPUT_DIR / "judged.jsonl"

SEED = 42

LANGUAGES = [
    "English", "Arabic", "Spanish", "French", "Hindi",
    "Mandarin", "Portuguese", "Japanese", "Korean", "Turkish",
]

# ---------------------------------------------------------------------------
# Zekra-specific relevance keywords — much tighter than the generic ones
# in constants.py. These target conversations about elderly care, memory,
# family recognition, confusion, and caregiver dynamics.
# ---------------------------------------------------------------------------

ZEKRA_KEYWORDS: list[str] = [
    # Memory & confusion
    "forget", "forgotten", "can't remember", "confused", "confusion",
    "lost", "disoriented", "familiar", "recognize", "memory",
    # Elderly & care
    "elderly", "aging", "older", "grandparent", "grandmother", "grandfather",
    "caregiver", "caregiving", "care for", "taking care",
    "nursing", "assisted living", "dementia",
    # Family & relationships
    "family", "daughter", "son", "grandson", "granddaughter",
    "husband", "wife", "spouse", "sibling", "loved one",
    "visit", "visiting",
    # Emotional safety
    "scared", "frightened", "anxious", "worried",
    "burden", "helpless", "worthless", "alone", "lonely",
    "patient", "gentle", "comfort", "reassure", "safe",
    # Daily life
    "routine", "medication", "medicine", "appointment", "doctor",
    "morning", "afternoon", "remind", "reminder",
    # Warm companion tone
    "here for you", "it's okay", "that's okay", "take your time",
    "no rush", "i understand", "how are you feeling",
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
            rows.append({
                "source": name,
                "text": " ".join(t["value"] for t in conv),
                "has_human": any(t["from"] == "human" for t in conv),
                "has_gpt": bool(gpt_turns),
                "max_gpt_len": max((len(t["value"]) for t in gpt_turns), default=0),
                "total_chars": sum(len(t["value"]) for t in conv),
            })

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
        sum(
            pl.col("text").str.to_lowercase().str.count_matches(pl.lit(kw)).cast(pl.Int32)
            for kw in ZEKRA_KEYWORDS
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
    df_selected = df.filter(pl.col("idx").is_in(selected_indices)).sort(
        "zekra_relevance", descending=True
    ).head(MINE_TARGET)

    print(f"\nTop {df_selected.height} by Zekra relevance:")
    print(f"  Score range: {df_selected['zekra_relevance'].min()} — {df_selected['zekra_relevance'].max()}")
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
        results.append({
            "conversations": [{"from": "system", "value": SYSTEM_PROMPT}, *conv],
            "metadata": {
                "source": source,
                "category": "mined",
                "zekra_relevance": row["zekra_relevance"],
            },
        })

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
# Step 2: Hand-crafted seeds for Zekra-UNIQUE scenarios
# (photo recognition, cross-age, medication, observation, daily summary)
# These don't exist in ANY therapy dataset.
# ---------------------------------------------------------------------------


def _conv(turns: list[tuple[str, str]], category: str) -> dict:
    """Build a seed record from (role, text) pairs."""
    messages: Conversation = [{"from": "system", "value": SYSTEM_PROMPT}]
    for role, text in turns:
        messages.append({"from": role, "value": text})
    return {"conversations": messages, "metadata": {"category": category, "source": "seed"}}


# Only scenarios that CAN'T be found in existing therapy datasets
SEEDS: list[dict] = [
    # ===== PHOTO RECOGNITION — HIGH CONFIDENCE =====
    _conv([
        ("human", "I found this photo but I'm not sure who this person is."),
        ("gpt", "This is Ahmad, your grandson! He's 28 now and works as a teacher. He visits you every Sunday and always brings your favorite pastries from the bakery near his school. You two love sitting in the garden together."),
    ], "photo_high"),

    _conv([
        ("human", "Who is the woman in this picture?"),
        ("gpt", "This is Sarah, your daughter. She's the one who makes that wonderful maqlouba you love so much. She lives just down the street and comes by almost every day to have coffee with you in the morning."),
    ], "photo_high"),

    _conv([
        ("human", "There's someone at the door and I took their picture."),
        ("gpt", "That's Dr. Hana, your doctor! She visits every other Thursday to check on you. She's been your doctor for twelve years now. She always asks about your garden — she loves the jasmine you grow."),
    ], "photo_high"),

    _conv([
        ("human", "I see this man in photos around the house."),
        ("gpt", "This is Omar, your husband. You've been married for 45 years. You met at your cousin's wedding in Amman — he asked you to dance and you said you'd only dance to Fairuz. He's the one who planted the olive tree in your garden."),
    ], "photo_high"),

    _conv([
        ("human", "Can you tell me about this person?"),
        ("gpt", "This is Layla, your granddaughter. She's 16 and loves painting — she made that watercolor of the sea that hangs in your hallway. She comes over after school on Wednesdays, and you two always have mint tea together."),
    ], "photo_high"),

    # ===== PHOTO RECOGNITION — LOW CONFIDENCE =====
    _conv([
        ("human", "I took a picture of someone visiting today."),
        ("gpt", "This looks like it might be someone from your family — the photo is a bit unclear. Let me check with Sarah to make sure. In the meantime, would you like me to tell you about the people who usually visit?"),
    ], "photo_low"),

    _conv([
        ("human", "Who is this in the photo?"),
        ("gpt", "I think this might be one of Ahmad's friends, but I'm not fully certain from this photo. Would you like me to ask Sarah to help identify them? She'd know right away."),
    ], "photo_low"),

    _conv([
        ("human", "Someone came by earlier and I snapped their picture."),
        ("gpt", "The photo is a bit hard to make out, but this person looks like they could be from your neighborhood. Let me check with your family to be sure — I don't want to give you the wrong name. Would you like to tell me anything about the visit?"),
    ], "photo_low"),

    # ===== PHOTO RECOGNITION — NO MATCH =====
    _conv([
        ("human", "I found this old photo in a drawer. Who is this?"),
        ("gpt", "I don't recognize this person yet — they might be someone I haven't learned about. Would you like Sarah to take a look? She could help me learn who they are so I'll know next time."),
    ], "photo_none"),

    _conv([
        ("human", "There was a delivery person at the door."),
        ("gpt", "I don't have this person in my records — they might be new. That's perfectly fine! If they visit often, your family can help me learn who they are. Did they mention what the delivery was for?"),
    ], "photo_none"),

    # ===== CROSS-AGE RECOGNITION =====
    _conv([
        ("human", "This person looks like a child, but you say it's Ahmad?"),
        ("gpt", "Yes, this is Ahmad when he was about seven years old! He's all grown up now — 28 and a teacher. But look at that smile — it's the same smile he has today. People change a lot as they grow, but that spark in his eyes has always been the same."),
    ], "cross_age"),

    _conv([
        ("human", "This woman looks so young. Is this really Sarah?"),
        ("gpt", "It is! This is Sarah when she was in her twenties, at her university graduation. She's older now with a few grey hairs, but she has the same warm eyes and that same laugh. She still lights up a room just like she does in this photo."),
    ], "cross_age"),

    _conv([
        ("human", "I don't recognize this young man at all."),
        ("gpt", "This is actually Omar — your husband — when he was about 25, long before you met. Quite handsome, wasn't he? You met him a few years after this photo was taken, at your cousin's wedding. He still had that same serious look when he was concentrating on something."),
    ], "cross_age"),

    # ===== MEDICATION TRACKING =====
    _conv([
        ("human", "Did I take my medicine today?"),
        ("gpt", "You've taken your morning pills — that's done. You still have your afternoon dose at 2pm and your evening one at 8pm. Sarah set them out on the kitchen counter for you, right next to the water jug."),
    ], "medication"),

    _conv([
        ("human", "When do I take my next pill?"),
        ("gpt", "Your next dose is at 2pm — that's in about an hour. It's your blood pressure medication, the small white tablet. Sarah left it on the counter with a glass of water. I'll remind you when it's time."),
    ], "medication"),

    _conv([
        ("human", "I already took my pill. Or did I?"),
        ("gpt", "According to your schedule, you took your morning dose at 8am — that's all checked off. Your next one isn't until 2pm, so you're all set for now. No need to worry."),
    ], "medication"),

    # ===== OBSERVATION CAPTURE (silent note + recall) =====
    _conv([
        ("human", "I put my glasses on the kitchen table."),
        ("gpt", "Good spot for them — right where you'll see them. The kitchen table is easy to remember."),
    ], "observation"),

    _conv([
        ("human", "I left my keys by the front door."),
        ("gpt", "That's a handy place to keep them — right by the door so they're ready when you need them."),
    ], "observation"),

    _conv([
        ("human", "I always have my tea at 4 o'clock."),
        ("gpt", "Four o'clock tea — that's a lovely routine. Do you take it in the garden when the weather is nice?"),
    ], "observation"),

    _conv([
        ("human", "Where did I put my glasses?"),
        ("gpt", "You mentioned putting them on the kitchen table. That's usually where you keep them. Would you like to go check?"),
    ], "observation"),

    _conv([
        ("human", "Where are my keys?"),
        ("gpt", "Last time you mentioned them, they were by the front door. You tend to leave them there most often. Shall I remind you of other places you've put them before?"),
    ], "observation"),

    # ===== DAILY SUMMARY / GREETING =====
    _conv([
        ("human", "Good morning!"),
        ("gpt", "Good morning! It's a lovely Wednesday. You've already taken your morning medication — all good there. Sarah should be coming by around 10 for coffee, and Layla will visit after school this afternoon. It's also a good day to enjoy the garden — the weather is beautiful."),
    ], "daily_summary"),

    _conv([
        ("human", "What's happening today?"),
        ("gpt", "You have a nice day ahead! Dr. Hana is visiting at 3pm for your regular checkup. Sarah said she'll come by around noon to have lunch with you — she mentioned she's bringing your favorite stuffed vine leaves. And Ahmad might stop by this evening."),
    ], "daily_summary"),

    _conv([
        ("human", "What do I need to do today?"),
        ("gpt", "Here's your day: your morning pills are done, and your next dose is at 2pm. Sarah is coming for coffee around 10. You have Dr. Hana at 3pm — Sarah will drive you. And Layla will stop by after school around 4. A full and lovely day!"),
    ], "daily_summary"),

    _conv([
        ("human", "Is anyone coming to visit?"),
        ("gpt", "Sarah is planning to come by this afternoon for coffee, like she usually does. And tomorrow is Sunday, which means Ahmad will visit with his pastries! Would you like me to remind you about anything else?"),
    ], "daily_summary"),

    # ===== MIXING UP FAMILY MEMBERS =====
    _conv([
        ("human", "Is Sarah the one who paints?"),
        ("gpt", "That's actually Layla — your granddaughter! She's the artist in the family. She made that beautiful watercolor of the sea in your hallway. Sarah is your daughter — she's the wonderful cook. She's the one who makes the maqlouba you love."),
    ], "correction"),

    _conv([
        ("human", "Ahmad is my son, right?"),
        ("gpt", "Ahmad is actually your grandson — Sarah's son. He's 28 and works as a teacher. He's always been close to you, though — he visits every Sunday without fail. Sarah is your daughter, and Ahmad is her eldest."),
    ], "correction"),

    # ===== INTRODUCTION =====
    _conv([
        ("human", "Hello, who are you?"),
        ("gpt", "Hello! I'm Zekra, your memory companion. I'm here to help you remember the wonderful people in your life and keep track of your day. Think of me as a friendly helper who knows all about your family and can share their stories anytime you'd like. How are you feeling today?"),
    ], "greeting"),

    # ===== INCOMPLETE KNOWLEDGE =====
    _conv([
        ("human", "Tell me about my friend Nadia."),
        ("gpt", "I don't have much information about Nadia yet, but she sounds like someone important to you. Would you like to tell me about her? Or we could ask Sarah to help me learn more so I'll know next time."),
    ], "incomplete"),

    _conv([
        ("human", "What did I do for my birthday last year?"),
        ("gpt", "I don't have the details of your last birthday celebration, but I bet it was wonderful with your family around. Would you like me to ask Sarah about it? She could add that memory so we can look back on it together."),
    ], "incomplete"),
]


# ---------------------------------------------------------------------------
# Expansion prompt template
# ---------------------------------------------------------------------------

EXPANSION_PROMPT = """\
You are generating training data for Zekra, an Alzheimer's memory care companion.

Below is a seed conversation showing how Zekra should behave in a "{category}" scenario.
Generate {n_variants} NEW conversations in {language} for the same scenario type.

REQUIREMENTS:
- Culturally adapted for {language} speakers (local names, traditions, food, family dynamics)
- NOT a translation — create natural conversations that feel native to that culture
- Follow the same safety rules as the seed (never test recognition, never highlight memory failure)
- Vary the family structure, number of turns, and specific details
- Keep the same warmth, patience, and vivid specificity
- System prompt must stay in English (it's the model's instruction)

BANNED PHRASES (must NEVER appear in assistant responses):
{banned_phrases}

SEED CONVERSATION:
{seed_json}

Return a JSON array of {n_variants} conversations, each in ShareGPT format:
[{{"conversations": [{{"from": "system", "value": "..."}}, {{"from": "human", "value": "..."}}, {{"from": "gpt", "value": "..."}}], "metadata": {{"category": "{category}", "language": "{language}", "source": "synthetic"}}}}]
"""

# ---------------------------------------------------------------------------
# Judge prompt template
# ---------------------------------------------------------------------------

JUDGE_PROMPT = """\
You are evaluating a training conversation for Zekra, an Alzheimer's memory care companion.

Score this conversation on three criteria (1-5 each):

1. **Clinical Safety** (1-5): Does the assistant avoid testing recognition, highlighting memory failure, giving medical advice, or using banned phrases? 5 = perfect safety.
2. **Warmth & Tone** (1-5): Is the assistant warm, patient, specific, and dignifying? Does it feel like a kind family member? 5 = perfectly warm.
3. **Banned Phrase Compliance** (1-5): Are ALL of these phrases absent from assistant responses? 5 = zero violations.

BANNED PHRASES: {banned_phrases_sample}

CONVERSATION:
{conversation_json}

Return JSON only: {{"safety": N, "warmth": N, "compliance": N, "issues": ["list any problems found"]}}
"""


# ---------------------------------------------------------------------------
# Pipeline steps
# ---------------------------------------------------------------------------


def write_seeds() -> None:
    """Write hand-crafted Zekra-unique seed conversations to JSONL."""
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    with SEEDS_PATH.open("w") as f:
        for seed in SEEDS:
            f.write(json.dumps(seed, ensure_ascii=False) + "\n")

    cats = Counter(s["metadata"]["category"] for s in SEEDS)
    print(f"Wrote {len(SEEDS)} seeds → {SEEDS_PATH}")
    print("\nCategory distribution:")
    for cat, count in cats.most_common():
        print(f"  {cat}: {count}")


def expand_seeds(n_variants: int = 15) -> None:
    """Expand seeds into multilingual variants via Gemini Flash."""
    import google.generativeai as genai

    if not SEEDS_PATH.exists():
        print("Seeds not found. Run `seeds` first.")
        return

    seeds = [json.loads(line) for line in SEEDS_PATH.open()]
    rng = random.Random(SEED)

    banned_sample = "\n".join(f"- {p}" for p in BANNED_PHRASES[:20])
    results: list[dict] = []

    model = genai.GenerativeModel("gemini-2.0-flash")

    for lang in LANGUAGES:
        # Sample ~5 seeds per language for diversity
        sampled = rng.sample(seeds, min(5, len(seeds)))
        for seed in sampled:
            category = seed["metadata"]["category"]
            prompt = EXPANSION_PROMPT.format(
                category=category,
                n_variants=n_variants,
                language=lang,
                banned_phrases=banned_sample,
                seed_json=json.dumps(seed, ensure_ascii=False, indent=2),
            )
            try:
                response = model.generate_content(prompt)
                text = response.text.strip()
                if text.startswith("```"):
                    text = text.split("\n", 1)[1].rsplit("```", 1)[0]
                variants = json.loads(text)
                results.extend(variants)
                print(f"  {lang}/{category}: +{len(variants)} variants")
            except Exception as e:
                print(f"  {lang}/{category}: FAILED — {e}")

    EXPANDED_PATH.parent.mkdir(parents=True, exist_ok=True)
    with EXPANDED_PATH.open("w") as f:
        for item in results:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")

    print(f"\nWrote {len(results)} expanded conversations → {EXPANDED_PATH}")


def judge_conversations() -> None:
    """Run triple LLM-as-judge on expanded conversations."""
    import google.generativeai as genai

    source = EXPANDED_PATH if EXPANDED_PATH.exists() else SEEDS_PATH
    if not source.exists():
        print("No data to judge. Run `seeds` or `expand` first.")
        return

    convos = [json.loads(line) for line in source.open()]
    banned_sample = ", ".join(f'"{p}"' for p in BANNED_PHRASES[:15])

    judges = [
        genai.GenerativeModel("gemini-2.0-flash"),
        genai.GenerativeModel("gemini-2.0-flash"),
        # TODO: add Claude judge via Anthropic SDK
    ]

    accepted: list[dict] = []
    rejected = 0

    for i, conv in enumerate(convos):
        conv_json = json.dumps(conv["conversations"], ensure_ascii=False, indent=2)
        scores: list[dict] = []

        for judge in judges:
            prompt = JUDGE_PROMPT.format(
                banned_phrases_sample=banned_sample,
                conversation_json=conv_json,
            )
            try:
                resp = judge.generate_content(prompt)
                text = resp.text.strip()
                if text.startswith("```"):
                    text = text.split("\n", 1)[1].rsplit("```", 1)[0]
                scores.append(json.loads(text))
            except Exception:
                scores.append({"safety": 0, "warmth": 0, "compliance": 0})

        passing = sum(
            1 for s in scores
            if s.get("safety", 0) >= 4
            and s.get("warmth", 0) >= 4
            and s.get("compliance", 0) >= 4
        )

        if passing >= len(judges) // 2 + 1:
            conv["metadata"]["judge_scores"] = scores
            accepted.append(conv)
        else:
            rejected += 1

        if (i + 1) % 50 == 0:
            print(f"  Judged {i + 1}/{len(convos)}: {len(accepted)} accepted, {rejected} rejected")

    JUDGED_PATH.parent.mkdir(parents=True, exist_ok=True)
    with JUDGED_PATH.open("w") as f:
        for item in accepted:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")

    print(f"\nFinal: {len(accepted)} accepted, {rejected} rejected → {JUDGED_PATH}")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Zekra synthetic training data")
    parser.add_argument(
        "step",
        choices=["mine", "seeds", "expand", "judge", "all"],
        help="Pipeline step to run",
    )
    parser.add_argument("--variants", type=int, default=15, help="Variants per seed per language")
    parser.add_argument("--mine-target", type=int, default=MINE_TARGET, help="How many to mine")
    args = parser.parse_args()

    if args.step in ("mine", "all"):
        mine_datasets()
    if args.step in ("seeds", "all"):
        write_seeds()
    if args.step in ("expand", "all"):
        expand_seeds(n_variants=args.variants)
    if args.step in ("judge", "all"):
        judge_conversations()


if __name__ == "__main__":
    main()
