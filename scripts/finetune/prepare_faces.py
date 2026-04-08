"""Prepare face verification image pairs for Gemma 4 fine-tuning via Unsloth.

Constructs three types of pairs:
,Positive: same person at different ages (FG-NET)
,Hard negative: family members who look alike (FIW siblings/parent-child)
,Easy negative: unrelated people (cross-subject)

Outputs ShareGPT-format JSONL with image paths for Unsloth VLM training.

Usage:
    uv run python scripts/finetune/prepare_faces.py
"""

import csv
import json
import random
import re
from collections import defaultdict
from itertools import combinations
from pathlib import Path
from typing import Any

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

FGNET_DIR = Path("data/datasets/fgnet/FGNET/images")
FIW_DIR = Path("data/datasets/fiw/FIDs")
FIW_RIDS_PATH = Path("data/datasets/fiw/FIW_RIDs.csv")
OUTPUT_DIR = Path("data/finetune/prepared")

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

SEED = 42

# Target pair counts
TARGET_POSITIVE = 2500
TARGET_HARD_NEG = 2000
TARGET_EASY_NEG = 500

# FG-NET: minimum age gap (years) for positive pairs to be useful
MIN_AGE_GAP = 5

# FIW: relationship codes for hard negatives (look alike, different person)
HARD_NEG_RELATIONS = {1, 2, 4}  # Child, Sibling, Parent

VAL_RATIO = 0.1

# ---------------------------------------------------------------------------
# System prompt for face verification
# ---------------------------------------------------------------------------

SYSTEM_PROMPT = (
    "You are a face verification expert specializing in cross-age recognition. "
    "Given two photos, determine whether they show the same person at different ages. "
    "Consider that facial bone structure (brow ridge, jaw line, cheekbones) persists "
    "across ages, while skin texture, weight, and hair change. Be especially careful "
    "with family members who share genetic features,siblings or parent-child pairs "
    "can look very similar but are different people."
)


# ===================================================================
# FG-NET loader,parse filenames into (subject_id, age, path)
# ===================================================================

_FGNET_RE = re.compile(r"(\d{3})A(\d+)[a-z]?\.JPG", re.IGNORECASE)


def _parse_fgnet() -> dict[str, list[tuple[int, Path]]]:
    """Parse FG-NET images into {subject_id: [(age, path), ...]}."""
    subjects: dict[str, list[tuple[int, Path]]] = defaultdict(list)
    for img_path in sorted(FGNET_DIR.glob("*.JPG")):
        m = _FGNET_RE.match(img_path.name)
        if not m:
            continue
        subj_id, age_str = m.groups()
        subjects[subj_id].append((int(age_str), img_path))
    return dict(subjects)


# ===================================================================
# FIW loader,parse family structure and find related pairs
# ===================================================================


def _parse_fiw_family(family_dir: Path) -> list[tuple[Path, Path, int]]:
    """Parse one FIW family, return related member image pairs.

    Returns: [(img_a, img_b, relationship_code), ...]
    """
    mid_csv = family_dir / "mid.csv"
    if not mid_csv.exists():
        return []

    # Read relationship matrix
    with mid_csv.open() as f:
        reader = csv.DictReader(f)
        rows = list(reader)

    # Find pairs with hard-negative relationships
    pairs: list[tuple[Path, Path, int]] = []
    for row in rows:
        mid_a = row["MID"]
        for row_b in rows:
            mid_b = row_b["MID"]
            if mid_a >= mid_b:
                continue
            # Relationship of A to B
            rel_code = int(row.get(mid_b, 0) or 0)
            if rel_code not in HARD_NEG_RELATIONS:
                continue

            # Get images for each member
            dir_a = family_dir / f"MID{mid_a}"
            dir_b = family_dir / f"MID{mid_b}"
            if not dir_a.exists() or not dir_b.exists():
                continue

            imgs_a = sorted(dir_a.glob("*.jpg"))
            imgs_b = sorted(dir_b.glob("*.jpg"))
            if not imgs_a or not imgs_b:
                continue

            # One pair per member combo (pick first image each)
            pairs.append((imgs_a[0], imgs_b[0], rel_code))

    return pairs


# ===================================================================
# Pair construction
# ===================================================================

type ImagePair = tuple[Path, Path, bool, str]  # (img1, img2, same_person, description)

RELATION_LABELS = {1: "parent-child", 2: "siblings", 4: "parent-child"}


def build_positive_pairs(rng: random.Random) -> list[ImagePair]:
    """Same person at different ages from FG-NET."""
    subjects = _parse_fgnet()
    pairs: list[ImagePair] = []

    for subj_id, images in subjects.items():
        for (age_a, path_a), (age_b, path_b) in combinations(images, 2):
            gap = abs(age_a - age_b)
            if gap < MIN_AGE_GAP:
                continue
            desc = f"Same person (subject {subj_id}), age {age_a} vs {age_b} ({gap}yr gap)"
            pairs.append((path_a, path_b, True, desc))

    rng.shuffle(pairs)
    # Prioritize large age gaps — extract from last parenthetical "(Nyr gap)"
    pairs.sort(key=lambda p: int(p[3].rsplit("(", 1)[-1].split("yr")[0]), reverse=True)
    selected = pairs[:TARGET_POSITIVE]
    print(f"  Positive pairs: {len(pairs)} available, selected {len(selected)}")
    return selected


def build_hard_negatives(rng: random.Random) -> list[ImagePair]:
    """Family members from FIW (siblings, parent-child)."""
    pairs: list[ImagePair] = []

    for family_dir in sorted(FIW_DIR.iterdir()):
        if not family_dir.is_dir():
            continue
        for img_a, img_b, rel_code in _parse_fiw_family(family_dir):
            label = RELATION_LABELS.get(rel_code, "related")
            desc = f"Different people ({label}), family {family_dir.name}"
            pairs.append((img_a, img_b, False, desc))

    rng.shuffle(pairs)
    selected = pairs[:TARGET_HARD_NEG]
    print(f"  Hard negatives: {len(pairs)} available, selected {len(selected)}")
    return selected


def build_easy_negatives(rng: random.Random) -> list[ImagePair]:
    """Unrelated people,cross-subject pairs from FG-NET."""
    subjects = _parse_fgnet()
    subject_ids = list(subjects.keys())
    pairs: list[ImagePair] = []

    # Random pairs of different subjects
    for _ in range(TARGET_EASY_NEG * 3):  # oversample then trim
        if len(subject_ids) < 2:
            break
        id_a, id_b = rng.sample(subject_ids, 2)
        img_a = rng.choice(subjects[id_a])
        img_b = rng.choice(subjects[id_b])
        desc = f"Different people (unrelated), subject {id_a} vs {id_b}"
        pairs.append((img_a[1], img_b[1], False, desc))

    # Deduplicate by path pair
    seen: set[tuple[str, str]] = set()
    unique: list[ImagePair] = []
    for p in pairs:
        key = (str(p[0]), str(p[1]))
        if key not in seen:
            seen.add(key)
            unique.append(p)

    selected = unique[:TARGET_EASY_NEG]
    print(f"  Easy negatives: {len(unique)} unique, selected {len(selected)}")
    return selected


# ===================================================================
# Format as ShareGPT with image references
# ===================================================================

POSITIVE_RESPONSES = [
    "Yes, these appear to be the same person at different ages. The underlying facial bone structure, particularly the brow ridge, nose shape, and jaw line, remains consistent despite the age difference.",
    "Yes, this looks like the same person photographed years apart. The eye shape, ear structure, and overall facial proportions are a strong match, even though aging has changed the skin texture and hair.",
    "Yes, I believe these are the same person. The distinctive features (nose bridge, cheekbone placement, and eye spacing) persist across the age gap.",
]

NEGATIVE_RESPONSES = [
    "No, these appear to be different people. While there are some similarities (likely due to family resemblance), the bone structure differences, particularly in the jaw line and brow ridge, indicate these are two different individuals.",
    "No, these are different people. Despite a superficial resemblance, the facial proportions differ: the eye spacing, nose width, and chin shape are distinct between the two photos.",
    "No, I don't think these are the same person. The similarities you might notice are likely genetic family traits, but the underlying facial geometry is different.",
]


def format_pair(pair: ImagePair, rng: random.Random) -> dict[str, Any]:
    """Convert an image pair to ShareGPT format with image references."""
    img1, img2, same_person, _desc = pair

    responses = POSITIVE_RESPONSES if same_person else NEGATIVE_RESPONSES
    response = rng.choice(responses)

    return {
        "conversations": [
            {"from": "system", "value": SYSTEM_PROMPT},
            {
                "from": "human",
                "value": (
                    "<image>\n<image>\n"
                    "Are these photos of the same person? Consider that people's "
                    "appearance changes significantly with age, and that family "
                    "members can look very similar."
                ),
            },
            {"from": "gpt", "value": response},
        ],
        "images": [str(img1), str(img2)],
        "metadata": {"same_person": same_person, "description": _desc},
    }


# ===================================================================
# Main pipeline
# ===================================================================


def prepare() -> None:
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    rng = random.Random(SEED)

    print("Building image pairs...")
    positives = build_positive_pairs(rng)
    hard_negs = build_hard_negatives(rng)
    easy_negs = build_easy_negatives(rng)

    all_pairs = positives + hard_negs + easy_negs
    formatted = [format_pair(p, rng) for p in all_pairs]
    rng.shuffle(formatted)

    # Stats
    n_pos = sum(1 for f in formatted if f["metadata"]["same_person"])
    n_neg = len(formatted) - n_pos
    print(f"\nTotal: {len(formatted)} pairs ({n_pos} positive, {n_neg} negative)")

    # Train/val split
    val_size = int(len(formatted) * VAL_RATIO)
    val_data = formatted[:val_size]
    train_data = formatted[val_size:]

    for path, data in [
        (OUTPUT_DIR / "face_verify_train.jsonl", train_data),
        (OUTPUT_DIR / "face_verify_val.jsonl", val_data),
    ]:
        with path.open("w") as f:
            for item in data:
                f.write(json.dumps(item, ensure_ascii=False) + "\n")
        print(f"Wrote {len(data)} pairs → {path}")

    print(f"\nFinal: {len(train_data)} train + {len(val_data)} val")


if __name__ == "__main__":
    prepare()
