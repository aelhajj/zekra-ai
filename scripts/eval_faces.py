"""Evaluate face matching pipeline.

Tests: can the pipeline identify younger photos of known people, and correctly
reject photos of unknown people?

Setup: seed_demo.py must have run first (1 profile photo per person in KG).
This script queries with ALL remaining FG-NET photos and checks accuracy.

Usage:
    uv run python scripts/eval_faces.py
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import kuzu

from backend.config import settings
from backend.graph.schema import init_schema
from backend.graph.store import GraphStore
from backend.vision import FaceEmbedder
from backend.vision.search import CONFIDENCE_HIGH, CONFIDENCE_LOW, search_by_vector

FGNET_DIR = Path("data/datasets/fgnet/FGNET/images")

# Known subjects (in the KG) — same as seed_demo.py
KNOWN = {
    "001": "p_ahmad",
    "002": "p_sarah",
    "003": "p_omar",
    "010": "p_dr_hana",
    "020": "p_neighbor",
}

# Profile photos already in KG — skip these (they'd match at 1.0)
PROFILE_AGES = {"001": 43, "002": 36, "003": 61, "010": 18, "020": 36}

# Distractor subjects (NOT in the KG) — should return no match
DISTRACTORS = ["004", "005", "006", "007", "008"]


def _parse_fgnet_filename(filename: str) -> tuple[str, int]:
    stem = Path(filename).stem
    subject = stem[:3]
    age_str = stem[4:].rstrip("abcdefgh")
    return subject, int(age_str)


def main() -> None:
    db_path = settings.packs_dir / "zekra.kuzu"
    if not db_path.exists():
        print("Run seed_demo.py first.")
        return

    db = kuzu.Database(str(db_path))
    conn = kuzu.Connection(db)
    init_schema(conn)
    store = GraphStore(conn)
    embedder = FaceEmbedder()

    # --- Test known subjects (younger photos) ---
    print("=" * 60)
    print("KNOWN SUBJECTS — younger photos → should identify correctly")
    print("=" * 60)

    known_results = {
        "top1_correct": 0,
        "top3_correct": 0,
        "no_candidates": 0,
        "wrong": 0,
        "skipped": 0,
    }
    known_by_gap: dict[int, list[tuple[bool, float]]] = {}

    for subject, person_id in KNOWN.items():
        profile_age = PROFILE_AGES[subject]
        paths = sorted(FGNET_DIR.glob(f"{subject}A*.JPG"))

        for path in paths:
            _, age = _parse_fgnet_filename(path.name)
            if age == profile_age and path.stem.endswith(str(age)):
                continue  # skip the profile photo itself

            vec = embedder.embed(str(path))
            age_gap = abs(profile_age - age)

            if vec is None:
                known_results["skipped"] += 1
                continue

            candidates = search_by_vector(store, vec)
            if not candidates:
                known_results["no_candidates"] += 1
                known_by_gap.setdefault(age_gap, []).append((False, 0.0))
                print(f"  MISS  {path.name} (age {age}, gap {age_gap}yr) → no candidates")
                continue

            top1_id = candidates[0].person_id
            top1_score = candidates[0].score
            any_correct = any(c.person_id == person_id for c in candidates)

            if top1_id == person_id:
                known_results["top1_correct"] += 1
                if any_correct:
                    known_results["top3_correct"] += 1
                known_by_gap.setdefault(age_gap, []).append((True, top1_score))
                print(
                    f"  OK    {path.name} (age {age}, gap {age_gap}yr) → {candidates[0].person_name} ({top1_score:.3f})"
                )
            else:
                if any_correct:
                    known_results["top3_correct"] += 1
                known_results["wrong"] += 1
                known_by_gap.setdefault(age_gap, []).append((False, top1_score))
                print(
                    f"  WRONG {path.name} (age {age}, gap {age_gap}yr) → {candidates[0].person_name} ({top1_score:.3f}), expected {person_id}"
                )

    # --- Test distractor subjects (unknown people) ---
    print()
    print("=" * 60)
    print("UNKNOWN SUBJECTS — should return no high-confidence match")
    print("=" * 60)

    distractor_results = {
        "correct_reject": 0,
        "false_positive_high": 0,
        "false_positive_low": 0,
        "skipped": 0,
    }

    for subject in DISTRACTORS:
        paths = sorted(FGNET_DIR.glob(f"{subject}A*.JPG"))
        for path in paths:
            vec = embedder.embed(str(path))
            if vec is None:
                distractor_results["skipped"] += 1
                continue

            candidates = search_by_vector(store, vec)
            if not candidates:
                distractor_results["correct_reject"] += 1
                continue

            top_score = candidates[0].score
            if top_score >= CONFIDENCE_HIGH:
                distractor_results["false_positive_high"] += 1
                print(f"  FP-HIGH {path.name} → {candidates[0].person_name} ({top_score:.3f})")
            elif top_score >= CONFIDENCE_LOW:
                distractor_results["false_positive_low"] += 1
                print(f"  FP-LOW  {path.name} → {candidates[0].person_name} ({top_score:.3f})")
            else:
                distractor_results["correct_reject"] += 1

    # --- Summary ---
    print()
    print("=" * 60)
    print("SUMMARY")
    print("=" * 60)

    total_known = (
        known_results["top1_correct"] + known_results["wrong"] + known_results["no_candidates"]
    )
    if total_known:
        print(
            f"\nKnown subjects ({total_known} queries, {known_results['skipped']} skipped — no face detected):"
        )
        print(
            f"  Top-1 accuracy:  {known_results['top1_correct']}/{total_known} ({known_results['top1_correct'] / total_known * 100:.0f}%)"
        )
        print(
            f"  Top-3 accuracy:  {known_results['top3_correct']}/{total_known} ({known_results['top3_correct'] / total_known * 100:.0f}%)"
        )
        print(f"  No candidates:   {known_results['no_candidates']}")
        print(f"  Wrong top-1:     {known_results['wrong']}")

    # Accuracy by age gap
    if known_by_gap:
        print("\n  Accuracy by age gap:")
        for gap in sorted(known_by_gap):
            results = known_by_gap[gap]
            correct = sum(1 for ok, _ in results if ok)
            avg_score = sum(s for _, s in results) / len(results)
            print(
                f"    {gap:2d}yr gap: {correct}/{len(results)} ({correct / len(results) * 100:.0f}%) avg_score={avg_score:.3f}"
            )

    total_distractor = (
        distractor_results["correct_reject"]
        + distractor_results["false_positive_high"]
        + distractor_results["false_positive_low"]
    )
    if total_distractor:
        print(
            f"\nUnknown subjects ({total_distractor} queries, {distractor_results['skipped']} skipped):"
        )
        print(f"  Correct rejects:     {distractor_results['correct_reject']}/{total_distractor}")
        print(
            f"  False positive HIGH: {distractor_results['false_positive_high']}/{total_distractor}"
        )
        print(
            f"  False positive LOW:  {distractor_results['false_positive_low']}/{total_distractor}"
        )

    # Threshold recommendation
    print(f"\nCurrent thresholds: HIGH={CONFIDENCE_HIGH}, LOW={CONFIDENCE_LOW}")


if __name__ == "__main__":
    main()
