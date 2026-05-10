"""Prepare face verification image pairs for fine-tuning.

Constructs five types of pairs:
  Positive (cross-age): same person at different ages (FG-NET)
  Positive (cross-pose): same person frontal vs profile (CFP-FP)
  Positive (occlusion): same person with/without mask (RMFRD)
  Hard negative: family members who look alike (FIW siblings/parent-child)
  Easy negative: unrelated people (cross-subject from FG-NET)

Splits subject-disjoint: identities (or FIW families) randomly held out for val.
A pair is dropped if its two identities land on different sides of the split.

CPLFW and MLFW are LFW-protocol benchmarks with their own pre-disjoint pairs.
We honor those: their pairs are appended verbatim to the val set as `held_out=True`,
giving a clean external benchmark untouched by training.

Outputs ShareGPT-format JSONL with image paths.

Usage:
    uv run python scripts/finetune/prepare_faces.py
"""

import csv
import json
import random
import re
from collections import defaultdict
from dataclasses import dataclass, field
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

# Pair targets — cap per pool (pre-split). Subject-disjoint splitting drops
# cross-split pairs; expect ~30-40% reduction. CPLFW + MLFW protocol pairs
# are appended to val on top, untouched by these caps.
#
# Targets are weighted by where buffalo_l is weakest, per
# notebooks/baseline_eval.ipynb. Cross-pose has separation 0.075 (vs 0.261
# for cross-age), so it gets the largest share. Easy-negs are cut hard
# because they're already at 100% TNR — adding more is wasted budget.
TARGET_POSITIVE = 3000              # FG-NET cross-age (least-broken positive condition)
TARGET_POSE_POSITIVE = 8000         # CFP-FP — biggest fine-tune target
TARGET_OCCLUSION_POSITIVE = 3500    # RMFRD masked×unmasked
TARGET_HARD_NEG = 6000              # FIW family (sibling-weighted, see below)
TARGET_EASY_NEG = 500               # FG-NET cross-subject (already solved)

# FG-NET: minimum age gap (years) for a positive pair to be useful
MIN_AGE_GAP = 5

# FIW relation codes that constitute a hard negative (look-alike, different people)
HARD_NEG_RELATIONS = {1, 2, 4}      # 1=Child, 2=Sibling, 4=Parent (per FIW mid.csv encoding)

# Within the FIW hard-neg pool, weight relation types by their difficulty
# for buffalo_l. Per the baseline diagnostic, siblings are 3-4× harder
# than parent-child (sibling TNR@0.4 = 93.5% vs parent-child = 99.8%),
# so we sample siblings disproportionately. Natural ratio is ~33% sib /
# 67% parent-child; this flips it to siblings-heavy.
FIW_SIBLING_RATIO = 0.70

# Cap images per identity-pair to avoid combinatorial blow-up while still
# escaping the previous "1 pair per MID-pair" under-utilization bug.
FIW_IMAGES_PER_MID = 3              # Up to 3 imgs per side → 9 pairs per related MID-pair
RMFRD_UNMASKED_PER_MASKED = 3       # Up to 3 unmasked variants per masked image

# Fraction of identities (or FIW families) reserved for val
VAL_RATIO = 0.1

# ---------------------------------------------------------------------------
# System prompt (used by VLM ShareGPT format only — embedder fine-tune ignores it)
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
# FacePair dataclass — replaces the old positional ImagePair tuple
# ===================================================================


@dataclass(frozen=True, slots=True)
class FacePair:
    """One image pair, with everything needed for subject-disjoint splitting.

    `group_1` / `group_2` are the IDs the splitter sees. For most datasets that's
    "<dataset>:<identity>"; for FIW it's the family ID, since siblings within a
    family are correlated and must not straddle the split.

    `held_out=True` skips the pair past subject splitting and routes it directly
    to val — used for CPLFW + MLFW protocol pairs whose identity-disjoint
    structure is already enforced by the upstream pairs file.
    """

    image_1: Path
    image_2: Path
    same_person: bool
    description: str
    group_1: str
    group_2: str
    held_out: bool = False
    relation: str | None = None  # FIW only: "siblings" or "parent-child"


# ===================================================================
# FG-NET loader — parse filenames into (subject_id, age, path)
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
# FIW loader — parse family structure and find related pairs
# ===================================================================


def _parse_fiw_family(family_dir: Path, rng: random.Random) -> list[tuple[Path, Path, int, str, str]]:
    """Return image pairs for one FIW family: [(img_a, img_b, rel_code, mid_a, mid_b), ...].

    Walks the within-family relationship matrix in `mid.csv`. For each related
    pair of MIDs (relation in HARD_NEG_RELATIONS), samples up to
    FIW_IMAGES_PER_MID images from each MID and yields the cross-product —
    so a related MID-pair contributes up to FIW_IMAGES_PER_MID**2 pairs
    instead of the previous single pair from `imgs[0]`.
    """
    mid_csv = family_dir / "mid.csv"
    if not mid_csv.exists():
        return []

    with mid_csv.open() as f:
        rows = list(csv.DictReader(f))

    pairs: list[tuple[Path, Path, int, str, str]] = []
    for row in rows:
        mid_a = row["MID"]
        for row_b in rows:
            mid_b = row_b["MID"]
            # Lex-order to dedupe (a, b) vs (b, a). Hard-neg codes are
            # symmetric under the relation labels we care about, so reading
            # the relation from a→b is fine even when b→a's code differs.
            if mid_a >= mid_b:
                continue
            rel_code = int(row.get(mid_b, 0) or 0)
            if rel_code not in HARD_NEG_RELATIONS:
                continue

            dir_a = family_dir / f"MID{mid_a}"
            dir_b = family_dir / f"MID{mid_b}"
            if not dir_a.exists() or not dir_b.exists():
                continue

            imgs_a = sorted(dir_a.glob("*.jpg"))
            imgs_b = sorted(dir_b.glob("*.jpg"))
            if not imgs_a or not imgs_b:
                continue

            sampled_a = imgs_a if len(imgs_a) <= FIW_IMAGES_PER_MID else rng.sample(imgs_a, FIW_IMAGES_PER_MID)
            sampled_b = imgs_b if len(imgs_b) <= FIW_IMAGES_PER_MID else rng.sample(imgs_b, FIW_IMAGES_PER_MID)
            for img_a in sampled_a:
                for img_b in sampled_b:
                    pairs.append((img_a, img_b, rel_code, mid_a, mid_b))

    return pairs


# ===================================================================
# CFP-FP loader — celebrities in frontal-profile
# ===================================================================


def _parse_cfp_fp() -> dict[str, dict[str, list[Path]]]:
    """Parse CFP-FP into {identity_id: {"frontal": [...], "profile": [...]}}."""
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
# CPLFW / MLFW protocol-pair parsers
# ===================================================================


def _parse_cplfw_pairs(
    pairs_txt: Path,
    images_dir: Path,
) -> tuple[list[tuple[Path, Path, str]], list[tuple[Path, Path, str, str]]]:
    """Parse CPLFW pairs file (space-separated: filename1 filename2 label).

    Returns (positives, negatives) where:
      positives: [(img1, img2, person_name), ...]
      negatives: [(img1, img2, name_1, name_2), ...]
    """
    positives: list[tuple[Path, Path, str]] = []
    negatives: list[tuple[Path, Path, str, str]] = []

    def _resolve(filename: str) -> tuple[Path, str]:
        stem = filename.rsplit(".", 1)[0]
        parts = stem.rsplit("_", 1)
        name, idx = parts[0], int(parts[1])
        return images_dir / name / f"{name}_{idx:04d}.jpg", name

    with pairs_txt.open() as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            parts = line.split()
            if len(parts) != 3:
                continue
            img1, name1 = _resolve(parts[0])
            img2, name2 = _resolve(parts[1])
            if not (img1.exists() and img2.exists()):
                continue
            if parts[2] == "1":
                positives.append((img1, img2, name1))
            else:
                negatives.append((img1, img2, name1, name2))

    return positives, negatives


def _parse_flat_pairs(
    pairs_txt: Path,
    images_dir: Path,
) -> tuple[list[tuple[Path, Path, str]], list[tuple[Path, Path, str, str]]]:
    """Parse MLFW pairs file (tab-separated: filename1 filename2 label).

    Files like 'Carl_Reiner_0001_0000.jpg' live flat in `aligned/`.
    Person name = filename minus the trailing two underscore-separated indices.
    """
    positives: list[tuple[Path, Path, str]] = []
    negatives: list[tuple[Path, Path, str, str]] = []

    def _name_of(filename: str) -> str:
        return Path(filename).stem.rsplit("_", 2)[0]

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
            if not (img1.exists() and img2.exists()):
                continue
            name1 = _name_of(parts[0])
            name2 = _name_of(parts[1])
            if parts[2] == "1":
                positives.append((img1, img2, name1))
            else:
                negatives.append((img1, img2, name1, name2))

    return positives, negatives


# ===================================================================
# RMFRD loader — real-world masked face recognition
# ===================================================================


def _parse_rmfrd() -> dict[str, dict[str, list[Path]]]:
    """Parse RMFRD into {identity: {"masked": [...], "unmasked": [...]}}."""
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

RELATION_LABELS = {1: "parent-child", 2: "siblings", 4: "parent-child"}


def build_positive_pairs(rng: random.Random) -> list[FacePair]:
    """FG-NET cross-age positives. Same subject across ≥MIN_AGE_GAP years."""
    subjects = _parse_fgnet()
    pairs: list[FacePair] = []

    for subj_id, images in subjects.items():
        group = f"fgnet:{subj_id}"
        for (age_a, path_a), (age_b, path_b) in combinations(images, 2):
            gap = abs(age_a - age_b)
            if gap < MIN_AGE_GAP:
                continue
            desc = f"Same person (subject {subj_id}), age {age_a} vs {age_b} ({gap}yr gap)"
            pairs.append(FacePair(path_a, path_b, True, desc, group, group))

    rng.shuffle(pairs)
    # Prioritize larger age gaps — they're the harder, more useful positives
    pairs.sort(
        key=lambda p: int(p.description.rsplit("(", 1)[-1].split("yr")[0]),
        reverse=True,
    )
    selected = pairs[:TARGET_POSITIVE]
    print(f"  Positive pairs (FG-NET cross-age): {len(pairs)} available, selected {len(selected)}")
    return selected


def build_easy_negatives(rng: random.Random) -> list[FacePair]:
    """FG-NET cross-subject easy negatives. Two unrelated subjects."""
    subjects = _parse_fgnet()
    subject_ids = list(subjects.keys())
    if len(subject_ids) < 2:
        return []

    pairs: list[FacePair] = []
    seen: set[tuple[str, str]] = set()
    # Oversample then dedupe — pair-level dedup, since after subject-disjoint
    # splitting we want as many distinct combos as we can keep.
    for _ in range(TARGET_EASY_NEG * 4):
        id_a, id_b = rng.sample(subject_ids, 2)
        img_a = rng.choice(subjects[id_a])
        img_b = rng.choice(subjects[id_b])
        key = (str(img_a[1]), str(img_b[1]))
        if key in seen:
            continue
        seen.add(key)
        desc = f"Different people (unrelated), subject {id_a} vs {id_b}"
        pairs.append(FacePair(img_a[1], img_b[1], False, desc, f"fgnet:{id_a}", f"fgnet:{id_b}"))

    selected = pairs[:TARGET_EASY_NEG]
    print(f"  Easy negatives (FG-NET cross-subject): {len(pairs)} unique, selected {len(selected)}")
    return selected


def build_pose_positives(rng: random.Random) -> list[FacePair]:
    """CFP-FP frontal-vs-profile positives. CPLFW is held out as benchmark val."""
    pairs: list[FacePair] = []

    cfp = _parse_cfp_fp()
    for identity_id, images in cfp.items():
        group = f"cfp:{identity_id}"
        for frontal in images["frontal"]:
            for profile in images["profile"]:
                desc = f"Same person (CFP-FP id {identity_id}), frontal vs profile"
                pairs.append(FacePair(frontal, profile, True, desc, group, group))

    rng.shuffle(pairs)
    selected = pairs[:TARGET_POSE_POSITIVE]
    print(f"  Pose positives (CFP-FP): {len(pairs)} available, selected {len(selected)}")
    return selected


def build_occlusion_positives(rng: random.Random) -> list[FacePair]:
    """RMFRD masked-vs-unmasked positives. MLFW is held out as benchmark val."""
    pairs: list[FacePair] = []

    rmfrd = _parse_rmfrd()
    for identity, images in rmfrd.items():
        group = f"rmfrd:{identity}"
        unmasked_pool = images["unmasked"]
        for masked in images["masked"]:
            sample_size = min(RMFRD_UNMASKED_PER_MASKED, len(unmasked_pool))
            partners = rng.sample(unmasked_pool, sample_size) if sample_size > 0 else []
            for unmasked in partners:
                desc = f"Same person ({identity}), masked vs unmasked (RMFRD)"
                pairs.append(FacePair(masked, unmasked, True, desc, group, group))

    rng.shuffle(pairs)
    selected = pairs[:TARGET_OCCLUSION_POSITIVE]
    print(f"  Occlusion positives (RMFRD): {len(pairs)} available, selected {len(selected)}")
    return selected


def build_hard_negatives(rng: random.Random) -> list[FacePair]:
    """FIW family hard negatives, sibling-weighted per FIW_SIBLING_RATIO.

    Group is family-level — siblings within a family stay together in the
    subject-disjoint split. Pool is split by relation (sibling vs
    parent-child) before sampling so we can hit FIW_SIBLING_RATIO without
    relying on the natural ~33/67 ratio dragging us toward the easier
    relation type. If either sub-pool runs short of its target, the
    shortfall pulls from the other to keep the total at TARGET_HARD_NEG.
    """
    sibling_pool: list[FacePair] = []
    parent_child_pool: list[FacePair] = []

    for family_dir in sorted(FIW_DIR.iterdir()):
        if not family_dir.is_dir():
            continue
        family_id = family_dir.name
        group = f"fiw:{family_id}"
        for img_a, img_b, rel_code, _mid_a, _mid_b in _parse_fiw_family(family_dir, rng):
            label = RELATION_LABELS.get(rel_code, "related")
            desc = f"Different people ({label}), family {family_id}"
            pair = FacePair(img_a, img_b, False, desc, group, group, relation=label)
            if rel_code == 2:
                sibling_pool.append(pair)
            else:  # codes 1 and 4 → parent-child (child-of and parent-of)
                parent_child_pool.append(pair)

    rng.shuffle(sibling_pool)
    rng.shuffle(parent_child_pool)

    sibling_target = int(TARGET_HARD_NEG * FIW_SIBLING_RATIO)
    parent_target = TARGET_HARD_NEG - sibling_target

    sibling_selected = sibling_pool[:sibling_target]
    parent_selected = parent_child_pool[:parent_target]

    # Backfill from the other pool if either ran short of its target
    sibling_short = sibling_target - len(sibling_selected)
    parent_short = parent_target - len(parent_selected)
    if sibling_short > 0:
        parent_selected.extend(parent_child_pool[parent_target:parent_target + sibling_short])
    if parent_short > 0:
        sibling_selected.extend(sibling_pool[sibling_target:sibling_target + parent_short])

    selected = sibling_selected + parent_selected
    rng.shuffle(selected)

    print(
        f"  Hard negatives (FIW): {len(sibling_pool)} sibling + "
        f"{len(parent_child_pool)} parent-child available, "
        f"selected {len(sibling_selected)} sibling + {len(parent_selected)} parent-child "
        f"= {len(selected)}"
    )
    return selected


def build_held_out_protocol_pairs() -> list[FacePair]:
    """CPLFW + MLFW LFW-protocol pairs — appended to val verbatim."""
    pairs: list[FacePair] = []

    # CPLFW: cross-pose, person-named subdirectories
    cplfw_pairs_txt = CPLFW_DIR / "pairs_CPLFW.txt"
    cplfw_images = CPLFW_DIR / "aligned"
    if not cplfw_images.exists():
        cplfw_images = CPLFW_DIR / "lfw"
    if not cplfw_images.exists():
        cplfw_images = CPLFW_DIR

    if cplfw_pairs_txt.exists():
        positives, negatives = _parse_cplfw_pairs(cplfw_pairs_txt, cplfw_images)
        for img1, img2, name in positives:
            pairs.append(FacePair(
                img1, img2, True,
                f"Same person ({name}), cross-pose (CPLFW)",
                f"cplfw:{name}", f"cplfw:{name}", held_out=True,
            ))
        for img1, img2, name1, name2 in negatives:
            pairs.append(FacePair(
                img1, img2, False,
                f"Different people, cross-pose (CPLFW)",
                f"cplfw:{name1}", f"cplfw:{name2}", held_out=True,
            ))
        print(f"  CPLFW protocol: {len(positives)} pos + {len(negatives)} neg held-out pairs")
    else:
        print("  CPLFW: not downloaded, skipping")

    # MLFW: masked LFW, flat aligned/ directory
    mlfw_pairs_txt = MLFW_DIR / "pairs.txt"
    if not mlfw_pairs_txt.exists():
        mlfw_pairs_txt = MLFW_DIR / "pairs_MLFW.txt"
    mlfw_images = MLFW_DIR / "aligned"
    if not mlfw_images.exists():
        mlfw_images = MLFW_DIR / "lfw"
    if not mlfw_images.exists():
        mlfw_images = MLFW_DIR

    if mlfw_pairs_txt.exists():
        positives, negatives = _parse_flat_pairs(mlfw_pairs_txt, mlfw_images)
        for img1, img2, name in positives:
            pairs.append(FacePair(
                img1, img2, True,
                f"Same person ({name}), masked (MLFW)",
                f"mlfw:{name}", f"mlfw:{name}", held_out=True,
            ))
        for img1, img2, name1, name2 in negatives:
            pairs.append(FacePair(
                img1, img2, False,
                f"Different people, masked (MLFW)",
                f"mlfw:{name1}", f"mlfw:{name2}", held_out=True,
            ))
        print(f"  MLFW protocol: {len(positives)} pos + {len(negatives)} neg held-out pairs")
    else:
        print("  MLFW: not downloaded, skipping")

    return pairs


# ===================================================================
# Subject-disjoint split
# ===================================================================


def split_subject_disjoint(
    pairs: list[FacePair],
    val_ratio: float,
    rng: random.Random,
) -> tuple[list[FacePair], list[FacePair], int]:
    """Subject-disjoint split. Pairs straddling train/val identity sets are dropped.

    `held_out=True` pairs bypass the splitter and go straight to val. For the
    rest, we collect all unique groups, hold out a `val_ratio` fraction, and
    route each pair to train or val only when *both* its groups land on the
    same side of the split.

    Returns (train, val, dropped_cross_split).
    """
    held_out_pairs = [p for p in pairs if p.held_out]
    splittable = [p for p in pairs if not p.held_out]

    all_groups = sorted({g for p in splittable for g in (p.group_1, p.group_2)})
    rng.shuffle(all_groups)
    n_val = int(len(all_groups) * val_ratio)
    val_groups = set(all_groups[:n_val])

    train_pairs: list[FacePair] = []
    val_pairs: list[FacePair] = []
    dropped = 0
    for pair in splittable:
        in_val = pair.group_1 in val_groups and pair.group_2 in val_groups
        in_train = pair.group_1 not in val_groups and pair.group_2 not in val_groups
        if in_val:
            val_pairs.append(pair)
        elif in_train:
            train_pairs.append(pair)
        else:
            dropped += 1

    val_pairs.extend(held_out_pairs)
    return train_pairs, val_pairs, dropped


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
    if not same_person:
        return rng.choice(NEGATIVE_RESPONSES)
    if "frontal vs profile" in description or "cross-pose" in description:
        return rng.choice(POSE_POSITIVE_RESPONSES)
    if "masked" in description:
        return rng.choice(OCCLUSION_POSITIVE_RESPONSES)
    return rng.choice(POSITIVE_RESPONSES)


def format_pair(pair: FacePair, rng: random.Random) -> dict[str, Any]:
    """ShareGPT format with derived metadata for downstream eval slicing."""
    response = _pick_response(pair.same_person, pair.description, rng)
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
        "images": [str(pair.image_1), str(pair.image_2)],
        "metadata": {
            "same_person": pair.same_person,
            "description": pair.description,
            "group_1": pair.group_1,
            "group_2": pair.group_2,
            "held_out": pair.held_out,
            "relation": pair.relation,
        },
    }


# ===================================================================
# Main pipeline
# ===================================================================


def prepare() -> None:
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    rng = random.Random(SEED)

    print("Building image pairs...")
    splittable_pools = (
        build_positive_pairs(rng)
        + build_pose_positives(rng)
        + build_occlusion_positives(rng)
        + build_hard_negatives(rng)
        + build_easy_negatives(rng)
    )
    held_out_pool = build_held_out_protocol_pairs()
    all_pairs = splittable_pools + held_out_pool

    n_pos = sum(1 for p in all_pairs if p.same_person)
    n_neg = len(all_pairs) - n_pos
    print(f"\nTotal raw: {len(all_pairs)} pairs ({n_pos} positive, {n_neg} negative; "
          f"{len(held_out_pool)} held-out from CPLFW + MLFW)")

    train_pairs, val_pairs, dropped = split_subject_disjoint(all_pairs, VAL_RATIO, rng)
    print(f"\nSubject-disjoint split: {len(train_pairs)} train, {len(val_pairs)} val "
          f"({dropped} cross-split pairs dropped)")

    rng.shuffle(train_pairs)
    rng.shuffle(val_pairs)

    train_data = [format_pair(p, rng) for p in train_pairs]
    val_data = [format_pair(p, rng) for p in val_pairs]

    for path, data in [
        (OUTPUT_DIR / "face_verify_train.jsonl", train_data),
        (OUTPUT_DIR / "face_verify_val.jsonl", val_data),
    ]:
        with path.open("w") as f:
            for item in data:
                f.write(json.dumps(item, ensure_ascii=False) + "\n")
        print(f"Wrote {len(data)} pairs → {path}")

    # Per-source breakdown so you can see at a glance where each split's pairs come from.
    print("\nVal composition (where pairs came from):")
    src_counts: dict[str, int] = defaultdict(int)
    for pair in val_pairs:
        src_counts[pair.group_1.split(":", 1)[0] + (" (held-out)" if pair.held_out else "")] += 1
    for src, count in sorted(src_counts.items(), key=lambda kv: -kv[1]):
        print(f"  {src:<25} {count}")

    print(f"\nFinal: {len(train_data)} train + {len(val_data)} val")


if __name__ == "__main__":
    prepare()
