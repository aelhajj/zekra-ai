# Kaggle Setup — Face Verify Adapter Training

How to upload the training data and run [kaggle_face_verify.ipynb](kaggle_face_verify.ipynb) on Kaggle's free T4 GPU.

## Why Kaggle and not local

Unsloth is CUDA-only (Triton kernels, bitsandbytes 4-bit). This Mac has no NVIDIA GPU. Unsloth's own MLX training support is "coming soon" as of April 2026 — the community `mlx-tune` alternative (renamed from `unsloth-mlx`) is unofficial and risky for a hackathon deliverable. Kaggle's free T4 x1 (16 GB) comfortably runs the official Unsloth Gemma 4 E2B Vision path.

## Hardware matrix

| Accelerator | Free on Kaggle | Works with Unsloth? | Use it? |
|---|---|---|---|
| **T4 x1** (16 GB) | Yes, 30h/week | Yes | **✓ default** |
| T4 x2 (2 × 16 GB) | Yes, same quota | Yes, but needs multi-GPU config we don't have | no — overkill for E2B |
| P100 (16 GB) | Yes | Yes | alternative to T4 |
| **TPU v3-8** | Yes, separate 20h/week | **No — Unsloth is CUDA-only** | — |

Gemma 4 *itself* supports TPU (it's Google's model, JAX/Flax native). But Unsloth's 1.5× speedup and 60% VRAM savings only exist on the CUDA path, so going TPU means giving up the whole reason we picked Unsloth in the first place. Stay on T4.

## One-time setup

### Prereqs

- Kaggle account
- `kaggle` CLI: `uv tool install kaggle`
- API token at `~/.kaggle/kaggle.json` (Kaggle → Account → Create New API Token)
- Prepared data on disk from [prepare_faces.py](prepare_faces.py):
  - `data/finetune/prepared/face_verify_train.jsonl`
  - `data/finetune/prepared/face_verify_val.jsonl`

### Step 1 — Rewrite JSONL with Kaggle-relative paths

[prepare_faces.py](prepare_faces.py) writes paths like `data/datasets/fgnet/FGNET/images/001A02.JPG`, relative to the repo root. On Kaggle the dataset mounts under `/kaggle/input/zekra-face-pairs/`, so paths need to be relative to *that* root (e.g. `fgnet/FGNET/images/001A02.JPG`).

Run this one-liner from the repo root to rewrite both splits:

```python
uv run python -c "
import json
from pathlib import Path

src_dir = Path('data/finetune/prepared')
dst_dir = Path('data/finetune/prepared/kaggle')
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

### Step 2 — Stage the upload directory

```bash
mkdir -p kaggle-upload
cp data/finetune/prepared/kaggle/face_verify_train.jsonl kaggle-upload/
cp data/finetune/prepared/kaggle/face_verify_val.jsonl   kaggle-upload/
cp -r data/datasets/fgnet kaggle-upload/
cp -r data/datasets/fiw   kaggle-upload/
```

Final layout:

```
kaggle-upload/
├── face_verify_train.jsonl
├── face_verify_val.jsonl
├── fgnet/FGNET/images/*.JPG
└── fiw/FIDs/F####/MID#/*.jpg
```

Expected size: ~1.5 GB (mostly FIW).

### Step 3 — Create the Kaggle dataset

```bash
cd kaggle-upload
kaggle datasets init -p .
```

Edit the generated `dataset-metadata.json`:

```json
{
  "title": "Zekra Face Pairs",
  "id": "<your-kaggle-username>/zekra-face-pairs",
  "licenses": [{"name": "other"}]
}
```

FG-NET and FIW have their own licenses — keep the dataset **private** until you've reviewed them. `"other"` is the safest license label for Kaggle.

### Step 4 — Upload

```bash
kaggle datasets create -p . --dir-mode zip
```

First upload takes ~5 minutes for the full 1.5 GB. Subsequent updates are faster with `kaggle datasets version -p . -m "update"`.

## Per-run: create and run the notebook

1. Kaggle → **Code** → **New Notebook**
2. **Add Data** → search `zekra-face-pairs` → Add
3. Notebook settings (right sidebar):
   - **Accelerator**: GPU T4 x1
   - **Internet**: On
4. **File** → **Import Notebook** → upload [kaggle_face_verify.ipynb](kaggle_face_verify.ipynb) from this repo
5. If your dataset slug differs from `zekra-face-pairs`, update `DATASET_ROOT` in Cell 6
6. **Run all**

## Expected run

- Install cell: ~1–2 min
- Base model download: ~1–2 min (cached on subsequent runs in the same session)
- Training: ~2–3 hours for 3 epochs on 4500 pairs, batch 2, grad accum 4, T4 x1
- Uses ~10% of the weekly 30h GPU budget per full run

## Known gotcha

Unsloth docs warn: **loss of 13–15 is normal for Gemma 4 VLM fine-tuning**. Don't stop training on loss value alone — watch held-out eval loss and the smoke accuracy at the end.
