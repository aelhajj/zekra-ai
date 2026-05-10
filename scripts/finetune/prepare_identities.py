"""Prepare per-image identity labels for ArcFace classification fine-tuning.

The pair-based dataset from `prepare_faces.py` is the right shape for the
Gemma 4 VLM ("are these the same person?") but the wrong shape for fine-tuning
the ArcFace embedder. ArcFace is trained as a *classification* model with
one logit per identity and an angular-margin softmax loss — the embedding
head emerges as a side effect of training. Pair-based losses (CosineEmbedding,
contrastive) on top of an ArcFace IR50 collapse the embedding space because
the loss has a degenerate global minimum where all faces map to similar
embeddings.

This script walks every dataset's directory tree, recovers the per-image
identity from the path conventions, builds a single global identity-to-int
mapping, and emits one JSONL of (image_path, identity_string, identity_idx)
records for ArcFace classification training. The fine-tune cell trains a
classification head on these labels with ArcFace/CosFace angular margin loss,
then drops the head — the adapted backbone becomes the new embedder.

Verification evaluation post-training stays on the existing pair val set
from `prepare_faces.py`, so the quality metric (verification accuracy) is
unchanged across our experiments.

Output:
    data/finetune/prepared/face_identity_train.jsonl
    data/finetune/prepared/face_identity_map.json   (label space + stats)
"""

from __future__ import annotations

import json
import random
import re
from collections import defaultdict
from pathlib import Path

# ---------------------------------------------------------------------------
# Paths (mirrored from prepare_faces.py)
# ---------------------------------------------------------------------------

FGNET_DIR = Path("data/datasets/fgnet/FGNET/images")
FIW_DIR = Path("data/datasets/fiw/FIDs")
CFP_FP_DIR = Path("data/datasets/cfp_fp")
CPLFW_DIR = Path("data/datasets/cplfw")
RMFRD_DIR = Path("data/datasets/rmfrd")
MLFW_DIR = Path("data/datasets/mlfw")
OUTPUT_DIR = Path("data/finetune/prepared")

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

SEED = 42

# Drop identities with fewer than this many images. ArcFace classification
# benefits from at least a handful of images per class so the FC weight for
# that identity sees diverse intra-class variation. Identities with 1-2
# images are noise; we filter them out.
MIN_IMAGES_PER_IDENTITY = 3

# Cap images per identity to keep the zip size sane (RMFRD has ~210 imgs
# per identity, which would balloon the upload). 30 imgs/identity is well
# above what ArcFace needs for intra-class compactness; the surplus is
# noise from the perspective of the loss.
MAX_IMAGES_PER_IDENTITY = 30


# ---------------------------------------------------------------------------
# Per-dataset identity extraction
# ---------------------------------------------------------------------------

_FGNET_RE = re.compile(r"(\d{3})A\d+", re.IGNORECASE)


def fgnet_identities() -> list[tuple[Path, str]]:
    """FG-NET filenames: <subject_id>A<age>.JPG."""
    if not FGNET_DIR.exists():
        return []
    pairs: list[tuple[Path, str]] = []
    for image_path in sorted(FGNET_DIR.glob("*.JPG")):
        match = _FGNET_RE.match(image_path.stem)
        if match:
            pairs.append((image_path, f"fgnet:{match.group(1)}"))
    return pairs


def cfp_identities() -> list[tuple[Path, str]]:
    """CFP-FP layout: <id>/{frontal,profile}/<index>.jpg."""
    candidates = [
        CFP_FP_DIR / "Data" / "Images",
        CFP_FP_DIR / "cfp-dataset" / "Data" / "Images",
    ]
    images_dir = next((d for d in candidates if d.exists()), None)
    if images_dir is None:
        return []
    pairs: list[tuple[Path, str]] = []
    for identity_dir in sorted(images_dir.iterdir()):
        if not identity_dir.is_dir():
            continue
        identity = f"cfp:{identity_dir.name}"
        for sub in ("frontal", "profile"):
            sub_dir = identity_dir / sub
            if not sub_dir.exists():
                continue
            for image_path in sorted(sub_dir.glob("*.jpg")):
                pairs.append((image_path, identity))
    return pairs


def fiw_identities() -> list[tuple[Path, str]]:
    """FIW layout: F<family>/MID<n>/<image>.jpg. Each MID is one person."""
    if not FIW_DIR.exists():
        return []
    pairs: list[tuple[Path, str]] = []
    for family_dir in sorted(FIW_DIR.iterdir()):
        if not family_dir.is_dir():
            continue
        for mid_dir in sorted(family_dir.iterdir()):
            if not (mid_dir.is_dir() and mid_dir.name.startswith("MID")):
                continue
            identity = f"fiw:{family_dir.name}/{mid_dir.name}"
            for image_path in sorted(mid_dir.glob("*.jpg")):
                pairs.append((image_path, identity))
    return pairs


def rmfrd_identities() -> list[tuple[Path, str]]:
    """RMFRD layout: AFDB_{masked,face}_dataset/<name>/<image>.jpg.

    Treat masked and unmasked images of the same name as ONE identity — the
    classification head should learn the same logit for them, so the embedder
    learns to map both to similar features. That's the whole point of the
    mask-robust fine-tune.
    """
    pairs: list[tuple[Path, str]] = []
    for sub in ("AFDB_masked_face_dataset", "AFDB_face_dataset"):
        root = RMFRD_DIR / sub
        if not root.exists():
            continue
        for name_dir in sorted(root.iterdir()):
            if not name_dir.is_dir():
                continue
            identity = f"rmfrd:{name_dir.name}"
            for image_path in sorted(name_dir.glob("*.jpg")):
                pairs.append((image_path, identity))
    return pairs


def cplfw_identities() -> list[tuple[Path, str]]:
    """CPLFW layout: aligned/<Name>/<Name>_NNNN.jpg.

    LFW celebrities. We use the `lfw:` prefix so CPLFW and MLFW images of
    the same celebrity share one identity (which is true — same person,
    different occlusion conditions).
    """
    aligned = CPLFW_DIR / "aligned"
    if not aligned.exists():
        return []
    pairs: list[tuple[Path, str]] = []
    for name_dir in sorted(aligned.iterdir()):
        if not name_dir.is_dir():
            continue
        identity = f"lfw:{name_dir.name}"
        for image_path in sorted(name_dir.glob("*.jpg")):
            pairs.append((image_path, identity))
    return pairs


def mlfw_identities() -> list[tuple[Path, str]]:
    """MLFW layout: aligned/<Name>_idx_idx.jpg (flat dir, name in filename).

    Same `lfw:` prefix as CPLFW — pictures of the same celebrity across the
    two datasets are merged into one identity.
    """
    aligned = MLFW_DIR / "aligned"
    if not aligned.exists():
        return []
    pairs: list[tuple[Path, str]] = []
    for image_path in sorted(aligned.glob("*.jpg")):
        name = re.sub(r"_\d+_\d+$", "", image_path.stem)
        pairs.append((image_path, f"lfw:{name}"))
    return pairs


# ---------------------------------------------------------------------------
# Main pipeline
# ---------------------------------------------------------------------------


def prepare() -> None:
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    rng = random.Random(SEED)

    sources = [
        ("fgnet", fgnet_identities),
        ("cfp",   cfp_identities),
        ("fiw",   fiw_identities),
        ("rmfrd", rmfrd_identities),
        ("cplfw", cplfw_identities),
        ("mlfw",  mlfw_identities),
    ]

    print("Extracting per-image identity labels...")
    print(f"  {'source':<8} {'images':>7}  {'identities':>12}")
    print("  " + "-" * 35)

    all_pairs: list[tuple[Path, str]] = []
    for name, fn in sources:
        items = fn()
        if not items:
            print(f"  {name:<8} {'(missing)':>7}")
            continue
        all_pairs.extend(items)
        unique_ids = len({identity for _, identity in items})
        print(f"  {name:<8} {len(items):>7}  {unique_ids:>12}")

    print(f"\nTotal raw: {len(all_pairs)} images, "
          f"{len({i for _, i in all_pairs})} unique identities (before merge)")

    # Group by identity (this is where lfw:* across CPLFW + MLFW merge)
    by_identity: dict[str, list[Path]] = defaultdict(list)
    for image_path, identity in all_pairs:
        by_identity[identity].append(image_path)

    print(f"After merging across datasets: {len(by_identity)} unique identities.")

    # Filter identities with too few images, then cap the rest at MAX
    filtered: dict[str, list[Path]] = {}
    capped_total = 0
    for identity, imgs in by_identity.items():
        if len(imgs) < MIN_IMAGES_PER_IDENTITY:
            continue
        if len(imgs) > MAX_IMAGES_PER_IDENTITY:
            imgs = rng.sample(imgs, MAX_IMAGES_PER_IDENTITY)
            capped_total += 1
        filtered[identity] = imgs
    dropped = len(by_identity) - len(filtered)
    print(f"Dropped {dropped} identities with <{MIN_IMAGES_PER_IDENTITY} images.")
    print(f"Capped {capped_total} identities at {MAX_IMAGES_PER_IDENTITY} images each "
          f"(reduces zip size — surplus images contribute diminishing returns to ArcFace).")

    # Distribution stats per dataset (post-filter)
    print("\nPost-filter per-source breakdown:")
    print(f"  {'source':<8} {'images':>7}  {'identities':>12}  {'imgs/id':>8}")
    print("  " + "-" * 45)
    by_source: dict[str, list[tuple[str, int]]] = defaultdict(list)
    for identity, imgs in filtered.items():
        source = identity.split(":", 1)[0]
        by_source[source].append((identity, len(imgs)))
    for source in sorted(by_source):
        rows = by_source[source]
        total_imgs = sum(n for _, n in rows)
        median = sorted(n for _, n in rows)[len(rows) // 2]
        print(f"  {source:<8} {total_imgs:>7}  {len(rows):>12}  {median:>7}")

    # Assign integer labels (sorted for reproducibility)
    sorted_identities = sorted(filtered.keys())
    identity_to_label = {identity: index for index, identity in enumerate(sorted_identities)}

    # Build per-image entries
    entries: list[dict] = []
    for identity, image_paths in filtered.items():
        label = identity_to_label[identity]
        for image_path in image_paths:
            entries.append({
                "image_path": str(image_path),
                "identity": identity,
                "label": label,
            })
    rng.shuffle(entries)

    # Write
    train_path = OUTPUT_DIR / "face_identity_train.jsonl"
    map_path = OUTPUT_DIR / "face_identity_map.json"

    with train_path.open("w") as f:
        for entry in entries:
            f.write(json.dumps(entry) + "\n")

    with map_path.open("w") as f:
        json.dump(
            {
                "num_identities": len(sorted_identities),
                "num_images": len(entries),
                "min_images_per_identity": MIN_IMAGES_PER_IDENTITY,
                "identity_to_label": identity_to_label,
                "per_source_identities": {
                    source: len(rows) for source, rows in by_source.items()
                },
            },
            f,
            indent=2,
        )

    print(f"\nFinal:")
    print(f"  {len(entries)} images, {len(sorted_identities)} identities → "
          f"{len(entries) / len(sorted_identities):.1f} avg images/identity")
    print(f"  Wrote {train_path}")
    print(f"  Wrote {map_path}")
    print()
    print("Verification eval continues to use data/finetune/prepared/face_verify_val.jsonl")
    print("(unchanged — pair-based, identity-disjoint by subject-level split).")


if __name__ == "__main__":
    prepare()
