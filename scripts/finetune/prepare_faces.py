"""Prepare face verification image pairs for Gemma 4 fine-tuning via Unsloth.

Constructs five types of pairs:
  Positive (cross-age): same person at different ages (FG-NET)
  Positive (cross-pose): same person frontal vs profile (CFP-FP, CPLFW)
  Positive (occlusion): same person with/without mask (RMFRD, MLFW)
  Hard negative: family members who look alike (FIW siblings/parent-child)
  Easy negative: unrelated people (cross-subject)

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
CFP_FP_DIR = Path("data/datasets/cfp_fp")
CPLFW_DIR = Path("data/datasets/cplfw")
RMFRD_DIR = Path("data/datasets/rmfrd")
MLFW_DIR = Path("data/datasets/mlfw")
OUTPUT_DIR = Path("data/finetune/prepared")

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

SEED = 42

# Target pair counts
TARGET_POSITIVE = 2500
TARGET_POSE_POSITIVE = 1500
TARGET_OCCLUSION_POSITIVE = 1000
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
# CFP-FP loader — celebrities in frontal-profile
# ===================================================================


def _parse_cfp_fp() -> dict[str, dict[str, list[Path]]]:
    """Parse CFP-FP images into {identity_id: {"frontal": [...], "profile": [...]}}.

    Handles common layout: cfp_fp/Data/Images/{id}/frontal/*.jpg + profile/*.jpg
    or cfp_fp/cfp-dataset/Data/Images/...
    """
    # Find the Images directory — may be nested under cfp-dataset/
    candidates = [
        CFP_FP_DIR / "Data" / "Images",
        CFP_FP_DIR / "cfp-dataset" / "Data" / "Images",
    ]
    images_dir = next((d for d in candidates if d.exists()), None)
    if images_dir is None:
        print("  CFP-FP: not downloaded, skipping")
        return {}

    identities: dict[str, dict[str, list[Path]]] = {}
    for identity_dir in sorted(images_dir.iterdir()):
        if not identity_dir.is_dir():
            continue
        identity_id = identity_dir.name
        frontal_dir = identity_dir / "frontal"
        profile_dir = identity_dir / "profile"
        frontals = sorted(frontal_dir.glob("*.jpg")) if frontal_dir.exists() else []
        profiles = sorted(profile_dir.glob("*.jpg")) if profile_dir.exists() else []
        if frontals and profiles:
            identities[identity_id] = {"frontal": frontals, "profile": profiles}

    return identities


# ===================================================================
# Pair list parsers
# ===================================================================


def _parse_cplfw_pairs(
    pairs_txt: Path,
    images_dir: Path,
) -> tuple[list[tuple[Path, Path]], list[tuple[Path, Path]]]:
    """Parse CPLFW pairs file (space-separated: filename1.jpg filename2.jpg label).

    Filenames like Name_Idx.jpg are resolved to images_dir/Name/Name_0001.jpg.
    """
    positives: list[tuple[Path, Path]] = []
    negatives: list[tuple[Path, Path]] = []

    def _resolve(filename: str) -> Path:
        # "Ingrid_Betancourt_1.jpg" → name="Ingrid_Betancourt", idx=1
        stem = filename.rsplit(".", 1)[0]  # drop .jpg
        parts = stem.rsplit("_", 1)
        name, idx = parts[0], int(parts[1])
        return images_dir / name / f"{name}_{idx:04d}.jpg"

    with pairs_txt.open() as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            parts = line.split()
            if len(parts) != 3:
                continue
            img1 = _resolve(parts[0])
            img2 = _resolve(parts[1])
            if img1.exists() and img2.exists():
                if parts[2] == "1":
                    positives.append((img1, img2))
                else:
                    negatives.append((img1, img2))

    return positives, negatives


def _parse_flat_pairs(
    pairs_txt: Path,
    images_dir: Path,
) -> tuple[list[tuple[Path, Path]], list[tuple[Path, Path]]]:
    """Parse pairs file where filenames are resolved directly in a flat directory.

    Format: filename1<tab>filename2<tab>label (1=same, 0=different).
    Used by MLFW where images are flat in aligned/ (no per-person subdirs).
    """
    positives: list[tuple[Path, Path]] = []
    negatives: list[tuple[Path, Path]] = []

    with pairs_txt.open() as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            parts = line.split("\t")
            if len(parts) != 3:
                continue
            img1 = images_dir / parts[0]
            img2 = images_dir / parts[1]
            if img1.exists() and img2.exists():
                if parts[2] == "1":
                    positives.append((img1, img2))
                else:
                    negatives.append((img1, img2))

    return positives, negatives


def _parse_lfw_pairs(
    pairs_txt: Path,
    images_dir: Path,
) -> tuple[list[tuple[Path, Path]], list[tuple[Path, Path]]]:
    """Parse an LFW-protocol pairs.txt file.

    Returns (positive_pairs, negative_pairs) as lists of (img1, img2) tuples.

    LFW pair format:
      Positive: name\tidx1\tidx2
      Negative: name1\tidx1\tname2\tidx2
    """
    positives: list[tuple[Path, Path]] = []
    negatives: list[tuple[Path, Path]] = []

    def _resolve(name: str, idx: int) -> Path:
        return images_dir / name / f"{name}_{idx:04d}.jpg"

    with pairs_txt.open() as f:
        lines = [line.strip() for line in f if line.strip()]

    for line in lines:
        parts = line.split("\t")
        if len(parts) == 3:
            # Positive: name idx1 idx2
            name, idx1, idx2 = parts
            img1 = _resolve(name, int(idx1))
            img2 = _resolve(name, int(idx2))
            if img1.exists() and img2.exists():
                positives.append((img1, img2))
        elif len(parts) == 4:
            # Negative: name1 idx1 name2 idx2
            name1, idx1, name2, idx2 = parts
            img1 = _resolve(name1, int(idx1))
            img2 = _resolve(name2, int(idx2))
            if img1.exists() and img2.exists():
                negatives.append((img1, img2))
        # Skip header lines (e.g. fold count)

    return positives, negatives


# ===================================================================
# RMFRD loader — real-world masked face recognition
# ===================================================================


def _parse_rmfrd() -> dict[str, dict[str, list[Path]]]:
    """Parse RMFRD into {identity: {"masked": [...], "unmasked": [...]}}.

    Expected layout:
      rmfrd/AFDB_masked_face_dataset/{identity}/*.jpg
      rmfrd/AFDB_face_dataset/{identity}/*.jpg
    """
    masked_root = RMFRD_DIR / "AFDB_masked_face_dataset"
    unmasked_root = RMFRD_DIR / "AFDB_face_dataset"

    if not masked_root.exists() or not unmasked_root.exists():
        print("  RMFRD: not downloaded, skipping")
        return {}

    masked_ids = {d.name for d in masked_root.iterdir() if d.is_dir()}
    unmasked_ids = {d.name for d in unmasked_root.iterdir() if d.is_dir()}
    shared_ids = sorted(masked_ids & unmasked_ids)

    identities: dict[str, dict[str, list[Path]]] = {}
    for identity in shared_ids:
        masked = sorted((masked_root / identity).glob("*.jpg"))
        unmasked = sorted((unmasked_root / identity).glob("*.jpg"))
        if masked and unmasked:
            identities[identity] = {"masked": masked, "unmasked": unmasked}

    return identities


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


def build_pose_positives(rng: random.Random) -> list[ImagePair]:
    """Same person, frontal vs profile from CFP-FP and CPLFW."""
    pairs: list[ImagePair] = []

    # CFP-FP: pair frontal with profile for each identity
    cfp = _parse_cfp_fp()
    for identity_id, images in cfp.items():
        for frontal in images["frontal"]:
            for profile in images["profile"]:
                desc = f"Same person (CFP-FP id {identity_id}), frontal vs profile"
                pairs.append((frontal, profile, True, desc))

    rng.shuffle(pairs)
    cfp_count = len(pairs)

    # CPLFW: positive pairs from LFW-protocol pairs file
    cplfw_pairs_txt = CPLFW_DIR / "pairs_CPLFW.txt"
    cplfw_images = CPLFW_DIR / "aligned"
    # Try alternative layout
    if not cplfw_images.exists():
        cplfw_images = CPLFW_DIR / "lfw"
    if not cplfw_images.exists():
        cplfw_images = CPLFW_DIR

    if cplfw_pairs_txt.exists():
        positives, _negatives = _parse_cplfw_pairs(cplfw_pairs_txt, cplfw_images)
        for img1, img2 in positives:
            person_name = img1.parent.name
            desc = f"Same person ({person_name}), cross-pose (CPLFW)"
            pairs.append((img1, img2, True, desc))
    else:
        positives = []
        print("  CPLFW: not downloaded, skipping")

    rng.shuffle(pairs)
    selected = pairs[:TARGET_POSE_POSITIVE]
    print(
        f"  Pose positives: {cfp_count} CFP-FP + {len(positives)} CPLFW = "
        f"{len(pairs)} available, selected {len(selected)}"
    )
    return selected


def build_occlusion_positives(rng: random.Random) -> list[ImagePair]:
    """Same person, with/without mask from RMFRD and MLFW."""
    pairs: list[ImagePair] = []

    # RMFRD: pair masked with unmasked for same identity
    rmfrd = _parse_rmfrd()
    for identity, images in rmfrd.items():
        for masked in images["masked"]:
            # Pick one unmasked per masked to avoid combinatorial explosion
            unmasked = rng.choice(images["unmasked"])
            desc = f"Same person ({identity}), masked vs unmasked (RMFRD)"
            pairs.append((masked, unmasked, True, desc))

    rng.shuffle(pairs)
    rmfrd_count = len(pairs)

    # MLFW: positive pairs from LFW-protocol pairs file
    mlfw_pairs_txt = MLFW_DIR / "pairs.txt"
    if not mlfw_pairs_txt.exists():
        mlfw_pairs_txt = MLFW_DIR / "pairs_MLFW.txt"
    mlfw_images = MLFW_DIR / "aligned"
    if not mlfw_images.exists():
        mlfw_images = MLFW_DIR / "lfw"
    if not mlfw_images.exists():
        mlfw_images = MLFW_DIR

    if mlfw_pairs_txt.exists():
        positives, _negatives = _parse_flat_pairs(mlfw_pairs_txt, mlfw_images)
        for img1, img2 in positives:
            person_name = img1.name.rsplit("_", 2)[0]
            desc = f"Same person ({person_name}), masked (MLFW)"
            pairs.append((img1, img2, True, desc))
    else:
        positives = []
        print("  MLFW: not downloaded, skipping")

    rng.shuffle(pairs)
    selected = pairs[:TARGET_OCCLUSION_POSITIVE]
    print(
        f"  Occlusion positives: {rmfrd_count} RMFRD + {len(positives)} MLFW = "
        f"{len(pairs)} available, selected {len(selected)}"
    )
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

POSE_POSITIVE_RESPONSES = [
    "Yes, these appear to be the same person photographed from different angles. The ear shape, jaw line curvature, and hairline pattern are consistent between the frontal and profile views.",
    "Yes, I believe this is the same person. The nose bridge profile, brow ridge, and chin projection match between the two angles despite the significant pose difference.",
    "Yes, despite one being a side view, the underlying facial structure matches: the forehead slope, nose shape, and jaw angle are consistent across both photos.",
]

OCCLUSION_POSITIVE_RESPONSES = [
    "Yes, despite the face covering, the visible features match: the eye shape, brow ridge, and forehead structure are consistent between the masked and unmasked photos.",
    "Yes, these appear to be the same person. The periocular region (eye shape, eyebrow pattern, and upper nose bridge) is a strong match despite the mask obscuring the lower face.",
    "Yes, I believe this is the same person. Even with partial occlusion, the visible facial geometry — particularly the eye spacing, brow structure, and forehead — is consistent.",
]


def _pick_response(same_person: bool, description: str, rng: random.Random) -> str:
    """Select a response template based on pair type."""
    if not same_person:
        return rng.choice(NEGATIVE_RESPONSES)
    if "frontal vs profile" in description or "cross-pose" in description:
        return rng.choice(POSE_POSITIVE_RESPONSES)
    if "masked" in description:
        return rng.choice(OCCLUSION_POSITIVE_RESPONSES)
    return rng.choice(POSITIVE_RESPONSES)


def format_pair(pair: ImagePair, rng: random.Random) -> dict[str, Any]:
    """Convert an image pair to ShareGPT format with image references."""
    img1, img2, same_person, _desc = pair

    response = _pick_response(same_person, _desc, rng)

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
    pose_positives = build_pose_positives(rng)
    occlusion_positives = build_occlusion_positives(rng)
    hard_negs = build_hard_negatives(rng)
    easy_negs = build_easy_negatives(rng)

    all_pairs = positives + pose_positives + occlusion_positives + hard_negs + easy_negs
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
