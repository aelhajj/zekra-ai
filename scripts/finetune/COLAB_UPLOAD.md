# Colab Setup — Face Verify Adapter Training

How to upload the training data and run [face_recognition_finetune.ipynb](../../notebooks/face_recognition_finetune.ipynb) on Google Colab's free T4 GPU.

## Why Colab and not local

Unsloth is CUDA-only (Triton kernels, bitsandbytes 4-bit). This Mac has no NVIDIA GPU. Unsloth's own MLX training support is "coming soon" as of April 2026 — the community `mlx-tune` alternative (renamed from `unsloth-mlx`) is unofficial and risky for a hackathon deliverable. Colab's free T4 (16 GB) comfortably runs the official Unsloth Gemma 4 E2B Vision path.

## One-time setup

### Prereqs

- Google account with Colab access
- Google Drive with enough space (~3 GB for the dataset zip)
- Prepared data on disk from [prepare_faces.py](prepare_faces.py):
  - `data/finetune/prepared/face_verify_train.jsonl`
  - `data/finetune/prepared/face_verify_val.jsonl`

### Step 1 — Rewrite JSONL with Drive-relative paths

[prepare_faces.py](prepare_faces.py) writes paths like `data/datasets/fgnet/FGNET/images/001A02.JPG`, relative to the repo root. On Colab the dataset unzips under `/content/zekra-face-pairs/`, so paths need to be relative to *that* root (e.g. `fgnet/FGNET/images/001A02.JPG`).

Run this one-liner from the repo root to rewrite both splits:

```python
uv run python -c "
import json
from pathlib import Path

src_dir = Path('data/finetune/prepared')
dst_dir = Path('data/finetune/prepared/colab')
dst_dir.mkdir(parents=True, exist_ok=True)

for split in ('train', 'val'):
    src = src_dir / f'face_verify_{split}.jsonl'
    dst = dst_dir / f'face_verify_{split}.jsonl'
    with src.open() as fin, dst.open('w') as fout:
        for line in fin:
            record = json.loads(line)
            record['images'] = [p.replace('data/datasets/', '') for p in record['images']]
            fout.write(json.dumps(record) + '\n')
    print(f'Wrote {dst}')
"
```

### Step 2 — Create the zip for Drive upload

```bash
mkdir -p colab-upload
cp data/finetune/prepared/colab/face_verify_train.jsonl colab-upload/
cp data/finetune/prepared/colab/face_verify_val.jsonl   colab-upload/
cp -r data/datasets/fgnet  colab-upload/
cp -r data/datasets/fiw    colab-upload/
cp -r data/datasets/cfp_fp colab-upload/
cp -r data/datasets/cplfw  colab-upload/
cp -r data/datasets/rmfrd  colab-upload/
cp -r data/datasets/mlfw   colab-upload/

cd colab-upload && zip -r ../zekra-face-pairs.zip . && cd ..
```

Final layout inside the zip:

```
zekra-face-pairs/
├── face_verify_train.jsonl
├── face_verify_val.jsonl
├── fgnet/FGNET/images/*.JPG        # Cross-age positives
├── fiw/FIDs/F####/MID#/*.jpg       # Family hard negatives
├── cfp_fp/Data/Images/{id}/...     # Cross-pose (frontal vs profile)
├── cplfw/aligned/{name}/*.jpg      # Cross-pose LFW pairs
├── rmfrd/AFDB_*_dataset/{id}/*.jpg # Masked face recognition
└── mlfw/aligned/{name}/*.jpg       # Masked LFW pairs
```

Expected size: ~3 GB (RMFRD's 90K unmasked images dominate).

### Step 3 — Upload to Google Drive

Upload `zekra-face-pairs.zip` to the root of your Google Drive. The notebook's first cell mounts Drive and unzips it.

## Per-run: open and run the notebook

1. Upload [face_recognition_finetune.ipynb](../../notebooks/face_recognition_finetune.ipynb) to Colab
2. **Runtime → Change runtime type → GPU (T4)**. **TPU will NOT work** — Unsloth is CUDA-only.
3. **Run all**

The first cell mounts Drive and unzips the dataset (~1 min, skips if already unzipped).

## Expected run

- Install cell: ~1–2 min
- Base model download: ~1–2 min (cached on subsequent runs in the same session)
- Face cropping: ~3–5 min (skips already-cropped files)
- Training: ~1–1.5 hours for 3 epochs on ~7500 pairs, batch 2, grad accum 4, T4
- Total: ~1.5 hours end-to-end

## Known gotcha

Unsloth docs warn: **loss of 13–15 is normal for Gemma 4 VLM fine-tuning**. Don't stop training on loss value alone — watch held-out eval loss and the smoke accuracy at the end.
