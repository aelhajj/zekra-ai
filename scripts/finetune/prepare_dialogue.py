"""Filter and format care dialogue datasets for Gemma 4 fine-tuning via Unsloth.

Loads all 5 source datasets, applies quality/safety/relevance filters,
prepends the Zekra system prompt, and outputs ShareGPT-format JSONL.

Usage:
    uv run python scripts/finetune/prepare_dialogue.py
    uv run python scripts/finetune/prepare_dialogue.py --target 5000
    uv run python scripts/finetune/prepare_dialogue.py --stats-only
"""

import argparse
import json
import random
from collections import Counter

from scripts.finetune.constants import (
    OUTPUT_DIR,
    SEED,
    SYSTEM_PROMPT,
    TARGET_SAMPLES,
    VAL_RATIO,
)
from scripts.finetune.filters import (
    conv_text,
    has_banned_phrase,
    has_clinical_content,
    keep_conversation,
    relevance_score,
)
from scripts.finetune.loaders import ALL_LOADERS, Conversation

# ---------------------------------------------------------------------------
# Pipeline
# ---------------------------------------------------------------------------


def _add_system_prompt(conv: Conversation) -> Conversation:
    """Prepend Zekra system prompt to conversation."""
    return [{"from": "system", "value": SYSTEM_PROMPT}, *conv]


SOURCE_CAPS: dict[str, float] = {
    # Cap each source to prevent one dataset dominating.
    # Fractions of target — sum > 1.0 so smaller sources fill their quota.
    "empathetic_dialogues": 0.25,  # multi-turn empathy — high value
    "mentalchat16k": 0.20,  # counselor-client single-turn
    "mental_health_counseling": 0.15,  # real licensed professionals — gold
    "synthetic_therapy": 0.35,  # volume, therapeutic patterns
    "mental_health_chatbot": 0.05,  # small but diverse
}


def load_and_filter(
    target: int = TARGET_SAMPLES,
    verbose: bool = True,
) -> tuple[list[dict], dict[str, dict]]:
    """Load all datasets, filter, rank by relevance, sample with source caps.

    Returns:
        (formatted_samples, stats_per_source)
    """
    stats: dict[str, dict] = {}
    per_source: dict[str, list[tuple[int, Conversation]]] = {}

    for name, loader in ALL_LOADERS.items():
        raw = 0
        kept = 0
        banned = 0
        clinical = 0
        quality_fail = 0
        source_scored: list[tuple[int, Conversation]] = []

        for conv in loader():
            raw += 1
            text = conv_text(conv)

            if has_banned_phrase(text):
                banned += 1
                continue
            if has_clinical_content(text):
                clinical += 1
                continue
            if not keep_conversation(conv):
                quality_fail += 1
                continue

            kept += 1
            score = relevance_score(text)
            source_scored.append((score, conv))

        per_source[name] = source_scored
        stats[name] = {
            "raw": raw,
            "kept": kept,
            "banned": banned,
            "clinical": clinical,
            "quality_fail": quality_fail,
            "keep_rate": f"{kept / raw:.1%}" if raw else "0%",
        }
        if verbose:
            print(f"  {name}: {raw:,} raw -> {kept:,} kept ({stats[name]['keep_rate']})")

    # Source-aware sampling: take top-by-relevance from each source up to cap
    rng = random.Random(SEED)
    selected: list[tuple[int, str, Conversation]] = []

    for name, items in per_source.items():
        cap_frac = SOURCE_CAPS.get(name, 0.1)
        cap = int(target * cap_frac)
        # Sort by relevance descending, shuffle for tie-breaking
        rng.shuffle(items)
        items.sort(key=lambda x: x[0], reverse=True)
        for score, conv in items[:cap]:
            selected.append((score, name, conv))

    # If under target (small sources didn't fill quota), backfill from remainder
    if len(selected) < target:
        used = {id(conv) for _, _, conv in selected}
        remainder = []
        for name, items in per_source.items():
            for score, conv in items:
                if id(conv) not in used:
                    remainder.append((score, name, conv))
        rng.shuffle(remainder)
        remainder.sort(key=lambda x: x[0], reverse=True)
        selected.extend(remainder[: target - len(selected)])

    # Final shuffle
    rng.shuffle(selected)

    if verbose:
        total_available = sum(len(v) for v in per_source.values())
        print(f"\nTotal passing filters: {total_available:,}")
        print(f"Selected {len(selected):,} (target: {target:,})")

        source_counts = Counter(s for _, s, _ in selected)
        print("\nSource distribution in selected:")
        for name, count in source_counts.most_common():
            print(f"  {name}: {count:,} ({count / len(selected):.1%})")

        scores = [s for s, _, _ in selected]
        if scores:
            print(
                f"\nRelevance scores: min={min(scores)}, max={max(scores)}, "
                f"median={sorted(scores)[len(scores) // 2]}, "
                f"mean={sum(scores) / len(scores):.1f}"
            )

    # Format with system prompt
    formatted = []
    for _score, source, conv in selected:
        formatted.append(
            {
                "conversations": _add_system_prompt(conv),
                "metadata": {"source": source, "relevance_score": _score},
            }
        )

    return formatted, stats


def prepare(target: int = TARGET_SAMPLES, stats_only: bool = False) -> None:
    """Run the full preparation pipeline."""
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    print("Loading and filtering care dialogue datasets...\n")
    formatted, stats = load_and_filter(target=target)

    if stats_only:
        print("\n--- Stats only mode, no files written ---")
        return

    if not formatted:
        print("No conversations passed filters. Check your datasets.")
        return

    # Shuffle and split
    rng = random.Random(SEED)
    rng.shuffle(formatted)

    val_size = int(len(formatted) * VAL_RATIO)
    val_data = formatted[:val_size]
    train_data = formatted[val_size:]

    # Write JSONL
    for path, data in [
        (OUTPUT_DIR / "care_dialogue_train.jsonl", train_data),
        (OUTPUT_DIR / "care_dialogue_val.jsonl", val_data),
    ]:
        with path.open("w") as f:
            for item in data:
                f.write(json.dumps(item, ensure_ascii=False) + "\n")
        print(f"\nWrote {len(data):,} conversations -> {path}")

    print(f"\nFinal: {len(train_data):,} train + {len(val_data):,} val = {len(formatted):,} total")

    # Write stats summary
    stats_path = OUTPUT_DIR / "care_dialogue_stats.json"
    summary = {
        "target": target,
        "total_selected": len(formatted),
        "train": len(train_data),
        "val": len(val_data),
        "sources": stats,
    }
    with stats_path.open("w") as f:
        json.dump(summary, f, indent=2)
    print(f"Wrote stats -> {stats_path}")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(description="Prepare care dialogue data for Zekra fine-tuning")
    parser.add_argument(
        "--target",
        type=int,
        default=TARGET_SAMPLES,
        help=f"Target number of samples (default: {TARGET_SAMPLES})",
    )
    parser.add_argument(
        "--stats-only",
        action="store_true",
        help="Print filter stats without writing files",
    )
    args = parser.parse_args()

    prepare(target=args.target, stats_only=args.stats_only)


if __name__ == "__main__":
    main()
