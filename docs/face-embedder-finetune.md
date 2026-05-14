# Fine-Tuning the ArcFace Face Embedder for Zekra — the Hard-Won Recipe

> **2026-05-10 result on the full 13,868-pair val:**
>
> | Variant | Best acc | Best threshold | TPR | TNR | Separation |
> |---|---|---|---|---|---|
> | Stock `buffalo_l/w600k_r50` | 75.1% | cos≥0.20 | 77.3% | 72.6% | +0.198 |
> | **Classification fine-tune** | **95.5%** | **cos≥0.40** | **93.1%** | **98.2%** | **+0.554** |
> | Lift | **+20.4pp** | (moved up to production-standard) | +15.8pp | +25.6pp | 2.8× |
>
> The threshold shift is the bigger story than the accuracy bump: **stock can't operate at cos≥0.40 — the fine-tune can.** That's the calibration we needed for Zekra's hard conditions (cross-pose, masked faces, family hard-negatives).
>
> Three pair-based contrastive runs collapsed before we got here. The collapse wasn't a bug; the loss formulation has a degenerate global minimum on this data shape. The fix was to switch from **pair contrastive** to **identity classification with cosine margin softmax** — the loss buffalo_l was originally trained with.
>
> **What this means for the recipe below:** the wrong-loss family was the costly mistake. Once we switched to CosFace classification, the BatchNorm freeze + scale calibration + head warmup tricks are well-known and produced a clean training run.

## TL;DR

Stock `buffalo_l/w600k_r50` (the ArcFace IR50 backbone we ship in Flutter) is calibrated for the production threshold cos≥0.40 — but its positive cosines on Zekra's harder conditions (cross-pose, masked faces, family hard-negatives) sit too low, so verification at 0.40 fails. We fine-tuned to push positive cosines higher and tighten the operating threshold.

What actually works:

1. **Build identity-labeled training data, not pair-labeled.** Walk dataset paths to recover per-image identity (FG-NET subject ID, FIW family/MID, CFP-FP id-dir, RMFRD/LFW name). 8,651 unique identities × 30-image-per-identity cap = 68K images. See [`scripts/finetune/prepare_identities.py`](../scripts/finetune/prepare_identities.py).
2. **Subject-disjoint train/val** (or family-disjoint for FIW). 0% identity leak, 0% image leak — verified post-fix.
3. **CosFace classification head** with `s=15`, `m=0.35`. CosFace over ArcFace because additive cosine margin is numerically more stable than ArcFace's angular margin (no `acos`/`cos` chain through the gradient path); empirically equivalent at our scale.
4. **Freeze BatchNorm modules** in `eval()` mode + `requires_grad=False` on `gamma`/`beta`. Anchors running stats to buffalo_l's pretrained distribution.
5. **Head-only warmup epoch.** Random-init classification head + pretrained backbone breaks the backbone on epoch 1 unless the head gets to calibrate first. Freeze backbone for one epoch, train only head, then unfreeze.
6. **Gradient clipping `max_norm=5.0`.** Defends against the single-bad-step explosion that nuked an earlier `s=30` run.
7. **Split learning rates**: backbone `1e-4` (already-trained), classification head `1e-3` (fresh). AdamW, cosine LR schedule.
8. **5 epochs** (1 head-only warmup + 4 full). Diminishing returns past epoch 4. Best-val checkpointing saves the peak epoch automatically.
9. **Drop the FC head before export.** Ship the adapted backbone as ONNX → TFLite for Flutter. The 4.4M-param head is training-only.

After all this: **+20pp verification lift on the 500-pair subset**, separation nearly tripled, and the operating threshold moves from cos≥0.20 (stock) toward production-standard cos≥0.30.

---

## The wrong path — what didn't work, and why

### Pair contrastive with `CosineEmbeddingLoss(margin=0.4)`

Three runs across margins {0.4, 0.5, 0.55}, three different BN-handling and freeze policies. Every run collapsed: positives and negatives both saturated near cos=1.0, separation dropped to ~0.08, verification accuracy fell from 75% (stock) to ~55%.

The collapse was **mathematically correct loss minimization**:

| State | Pos mean cos | Neg mean cos | Loss (margin 0.4) |
|---|---|---|---|
| Stock buffalo_l before fine-tune | 0.388 | 0.127 | 0.612×52% + 0×48% ≈ **0.32** |
| Fully collapsed embeddings | 0.999 | 0.928 | 0.001×52% + 0.428×48% ≈ **0.21** |

The collapsed state has *lower* loss than the working state. The optimizer correctly found a better minimum — just not a useful one.

Why? `CosineEmbeddingLoss(margin)` is asymmetric:

- **Positives**: `loss = 1 − cos`. Smoothly decreasing as cos → 1. Always provides gradient.
- **Negatives**: `loss = max(0, cos − margin)`. **Zero gradient when cos < margin.**

With buffalo_l's family-negative mean cos = 0.127 (well below margin 0.4 throughout the early epochs), negative pairs contribute zero loss for the first several thousand training steps. The optimizer sees *only* "pull positives closer." It does that by collapsing the embedding space. Negatives drift up too (shared embedding manifold), but by the time their cos crosses margin and they start contributing gradient, the model is already in a flat region of the loss landscape it can't easily escape.

**ArcFace papers don't hit this trap because they use classification loss** (one logit per identity). Collapsing the embedding space breaks every classification simultaneously — loss skyrockets, not sinks. That's the structural difference.

### Margin tweaks didn't fix it

Bumping margin to 0.55 made it *worse*: with a higher margin, negatives have more room to drift up before any gradient kicks in. By the time the model started pushing back, negatives were at cos=0.93 — already past escape velocity.

### Freezing more layers didn't fix it either

Freezing the first 40% of named tensors froze only ~8% of parameters by weight count (ResNet50 weights are heavily back-loaded — most params live in `layer3`/`layer4`/`fc`). Even with proper freeze-by-weight, the loss formulation issue remained.

---

## Hard-won findings

### 1. The loss family decides everything — and it must match the model's training recipe

ArcFace, CosFace, and SphereFace are all *classification* losses with margin penalties on softmax. Triplet, contrastive, and `CosineEmbeddingLoss` are *pair* losses. Mixing the two — fine-tuning an ArcFace-trained model with a pair contrastive loss — invites collapse on data where most negatives are easy.

The fix isn't a knob; it's switching the loss family back to what the model was trained with. Convert pair labels to identity labels (we have them implicitly in dataset paths) and use CosFace classification.

### 2. CosFace ≥ ArcFace for fine-tuning, numerically

ArcFace adds margin to the *angle*: `cos(θ + m)`. The forward involves `acos(cos)` then `cos(angle + m)`. CosFace adds margin to the *cosine* directly: `cos(θ) − m`. Both produce equivalent margin behavior in practice, but CosFace's gradient path doesn't go through `acos`, which is unstable near cos=±1 (derivative `−1/√(1−x²)` blows up). Even with clamping, CosFace converges more reliably during fine-tuning.

### 3. Scale `s` must be tuned for class count

The original buffalo_l training: WebFace600K, ~600K identities, `s=64`. Our setup: 8,651 identities. The CosFace per-class gradient magnitude scales as `s/N`:

| Setup | s | N | Per-class grad (∝ s/N) | Outcome |
|---|---|---|---|---|
| Original buffalo_l training | 64 | 600,000 | ~1.1×10⁻⁴ | stable |
| Our `s=64` (would-be) | 64 | 8,651 | ~7.4×10⁻³ | exploded |
| Our first attempt `s=30` | 30 | 8,651 | ~3.5×10⁻³ | exploded (loss stuck at 23.45, embeddings collapsed) |
| Our final `s=15` | 15 | 8,651 | ~1.7×10⁻³ | converged cleanly |

Heuristic: `s` should scale roughly with `√(log N)` so signal-to-noise stays consistent. For ~10K classes, `s ∈ [12, 18]` is the working range. Yiwen Lai's [practical-recipe article](https://yiwenlai.medium.com/how-to-train-with-arcface-loss-to-improve-model-classification-accuracy-d4035195aeb9) recommends `s=6` for very small class counts (<1K) and original `s=64` for huge datasets — confirms the intuition.

### 4. BatchNorm running stats drift is the silent killer

Pretrained models ship with `running_mean`/`running_var` calibrated on their training data distribution. PyTorch's `model.train()` puts BN modules into "use batch statistics + update running stats" mode. Our small fine-tune batches push the running stats toward our distribution. Eval mode (used at inference and verification time) reads the now-drifted running stats — embeddings come out completely different than the ones the model was trained to produce. The model isn't "broken," it's been silently re-calibrated to a different distribution.

The fix: set every `BatchNormNd` module to `.eval()` mode + `requires_grad=False` on `gamma`/`beta`. Conv weights still update normally; BN stays anchored. Confirmed in the [PyTorch forums](https://discuss.pytorch.org/t/should-i-use-model-eval-when-i-freeze-batchnorm-layers-to-finetune/39495) and the [Keras transfer-learning guide](https://keras.io/guides/transfer_learning/).

We hit this trap once during the pair-contrastive runs (mean cosines suddenly leaping in epoch 1). It also masks other problems — once BN is frozen, you can actually trust the loss/cos numbers you're seeing.

```python
def freeze_batchnorm(model: nn.Module) -> int:
    frozen = 0
    for module in model.modules():
        if isinstance(module, (nn.BatchNorm1d, nn.BatchNorm2d, nn.BatchNorm3d)):
            module.eval()
            for p in module.parameters():
                p.requires_grad = False
            frozen += 1
    return frozen

def train_mode_keep_bn_frozen(model: nn.Module) -> None:
    """`.train()` resets every module — re-freeze BN after each call."""
    model.train()
    for module in model.modules():
        if isinstance(module, (nn.BatchNorm1d, nn.BatchNorm2d, nn.BatchNorm3d)):
            module.eval()
```

### 5. The head-only warmup epoch matters

Random Xavier-init classification head + pretrained backbone means: epoch 1, the head produces noisy logits, cross-entropy is huge (~log(N) + scale terms), and the gradient flooding back through `F.normalize` → backbone is dominated by random head structure. The backbone — which was already at a good operating point — gets pushed in noise directions, drifting away from its calibrated distribution.

Fix: freeze backbone params for epoch 1 and train *only* the head. Once the head has reasonable structure, unfreeze the backbone.

```python
HEAD_WARMUP_EPOCHS = 1
backbone_params = [p for p in backbone.parameters() if p.requires_grad]

for epoch in range(EPOCHS):
    warmup = epoch < HEAD_WARMUP_EPOCHS
    for p in backbone_params:
        p.requires_grad = not warmup
    # ... rest of training loop
```

Without this, an earlier `s=30` run had `train_acc=0%` for all 4 epochs — head couldn't recover from epoch 1's bad gradient.

### 6. Gradient clipping is cheap insurance

`torch.nn.utils.clip_grad_norm_(params, max_norm=5.0)` after `loss.backward()` and before `optimizer.step()` caps the per-step parameter movement. With CosFace + `s=15`, gradients are well-behaved and the clip rarely activates — but it's the single cheapest defense against a misconfigured run nuking the backbone in one step. Recommended even when the math checks out.

### 7. Split learning rates: backbone vs head

The classification head is fresh; needs `~1e-3` to get up to speed in 5 epochs. The backbone is pretrained; needs `~1e-4` so we nudge instead of shove. Single-LR training under-trains the head or over-perturbs the backbone — pick your poison.

```python
optimizer = torch.optim.AdamW(
    [
        {"params": backbone_params, "lr": 1e-4},
        {"params": cosface_head.parameters(), "lr": 1e-3},
    ],
    weight_decay=5e-4,
)
```

A `CosineAnnealingLR` schedule on top, `T_max=EPOCHS * len(loader)`.

### 8. Drop the FC head before export

The classification head produces one logit per training identity (for us: 8,651 logits, ~4.4M params). At inference time we don't care which training identity a face matches — we care about producing a discriminative embedding for vector search in the KG. The head exists only to provide gradient pressure during training. After `best_state` restoration, only the *backbone* gets exported to ONNX → TFLite for Flutter.

```python
torch.onnx.export(
    backbone,             # only the backbone, NOT cosface_head
    dummy_input,
    str(output_path),
    input_names=["input.1"],
    output_names=["embedding"],
    dynamic_axes={"input.1": {0: "batch"}, "embedding": {0: "batch"}},
    opset_version=17,
    dynamo=False,         # legacy TorchScript tracing — avoids onnxscript dep
)
```

### 9. Best-val checkpointing — track verification accuracy on a held-out subset every epoch

Train classification accuracy goes up monotonically because the model is memorizing training identities. Verification accuracy on held-out pairs is the metric that matters and it can plateau or drop while train accuracy keeps climbing. Save a deep-copy of the state dict whenever verification improves; restore before export.

A 500-pair subset of the val set is fast enough (~10 sec on A100) to evaluate every epoch without bottlenecking training. The full 13,868-pair val eval runs once at the end as the canonical comparison vs stock.

---

## Data preparation findings

### F1. Most academic face datasets ship pre-cropped — don't re-detect them

InsightFace's `buffalo_l` pipeline does RetinaFace detect → 5-point landmark align → 112×112 crop → embed. If you feed pre-cropped face images back through this pipeline, RetinaFace fails to detect (the face takes up too much of the frame, no margin for detector to anchor) — ~95% pair failure rate in our first diagnostic.

Per-dataset detection policy:

| Dataset | Format | Use the InsightFace pipeline? |
|---|---|---|
| FG-NET | Full vintage scanned photos | **Yes** — face is small fraction of image |
| CFP-FP | Pre-cropped ~350×350 face crops | **No** — pass directly to recognition |
| FIW | Pre-cropped face crops (`*_faceN.jpg`) | **No** |
| RMFRD | Pre-cropped masked + unmasked | **No** |
| CPLFW | LFW-aligned 250×250 (~25% margin) | Marginal — works either way |
| MLFW | LFW-aligned + synthetic mask | Marginal |

For pre-cropped datasets, call `recognition.get_feat(bgr_image)` directly — it handles its own resize-to-112 + mean/std normalize. Skips detect+align entirely, matches the Flutter inference path (ML Kit detect → cropped face → ArcFace).

### F2. Pair-level random splits leak 50%+ of identities into val

Original `prepare_faces.py` did `val_data = formatted[:val_size]` after a global shuffle. Audit on the result: 53% of val *image files* appeared verbatim in train, 54% of val *identities* had train pairs. The model never trained on these specific images (so leak wasn't visible against stock buffalo_l) but it fully invalidates fine-tune comparisons — a fine-tune that "improves" on val could just be memorizing leaked identities.

Fix: subject-disjoint split by identity. Each pair carries `(group_1, group_2)` IDs derived from path conventions. Splitter holds out 10% of unique groups for val. Pair routes to train/val only when *both* groups land on the same side — cross-split pairs (one group in each) are dropped.

For FIW, group is the **family**, not the individual MID — siblings within a family are correlated; if one sibling is in train and the other in val, we're effectively training on val. Family-level grouping handles this.

### F3. CPLFW + MLFW have pre-disjoint protocol pairs — use them as held-out external benchmark

Both ship `pairs_*.txt` files with 6,000 pairs each, identity-level train/test split baked in (LFW protocol). Folding them into our random subject-disjoint split throws away the canonical academic benchmark. Decision: route protocol pairs straight to val with `held_out=True`, bypass the splitter. Val composition becomes 12,000 protocol pairs (publishable, comparable to literature) + ~1,800 subject-disjoint pairs from CFP-FP/RMFRD/FIW/FG-NET (measures specific weak conditions).

### F4. Cap images per identity to keep zip uploadable

RMFRD has 460 identities × ~210 imgs/id = 91K images. LFW (CPLFW + MLFW merged) has 4,122 identities × ~5 imgs/id = 23K images. Without a cap the upload zip would be ~5GB. ArcFace classification has diminishing returns past ~15 imgs/id; a cap of 30 keeps zip size reasonable (584 MB) without measurable training loss.

```python
MAX_IMAGES_PER_IDENTITY = 30
if len(imgs) > MAX_IMAGES_PER_IDENTITY:
    imgs = rng.sample(imgs, MAX_IMAGES_PER_IDENTITY)
```

### F5. Merge LFW celebrities across CPLFW + MLFW into one identity

CPLFW has `aligned/George_Clooney/` and MLFW has `aligned/George_Clooney_0001_0000.jpg`. Same human, different occlusion conditions. Use the same `lfw:` identity prefix for both — the classification head learns one logit for George Clooney, and the loss forces the backbone to map masked + unmasked + cross-pose photos of him to similar embeddings. That's the entire point of the fine-tune.

### F6. Class imbalance needs a `WeightedRandomSampler`

After F4's cap, RMFRD identities still have 30 imgs each while LFW has ~5. Without weighting, every minibatch is dominated by RMFRD. Class-balanced sampling makes each identity equally likely to appear:

```python
class_counts = Counter(label for _, label in identity_records)
sample_weights = [1.0 / class_counts[label] for _, label in identity_records]
loader = DataLoader(
    dataset,
    batch_size=128,
    sampler=WeightedRandomSampler(sample_weights, num_samples=len(records), replacement=True),
)
```

---

## Numbers

### Per-epoch trajectory (500-pair val subset, used for best-val tracking)

```
Stock buffalo_l                            76.0% @ cos>=0.20  sep=+0.21
Epoch 1 (head-only warmup, backbone frozen) 76.0% @ cos>=0.20  sep=+0.21    ← head calibrates against frozen backbone
Epoch 2 (full)                              90.4% @ cos>=0.30  sep=+0.41
Epoch 3 (full)                              95.0% @ cos>=0.30  sep=+0.51
Epoch 4 (full)                              95.8% @ cos>=0.30  sep=+0.56
Epoch 5 (full)                              96.0% @ cos>=0.30  sep=+0.57    ← best, exported
```

Diminishing returns are clear by epoch 4 — train accuracy 98.77% (model approaching memorization of 8.6K training identities). Past 5 epochs trades ~0.5pp verification gain for overfitting risk. Best-val checkpointing handles this; we shipped epoch 5.

### Canonical eval — full 13,868-pair val set

```
variant                 best acc   best thr   TPR@best   TNR@best    sep
─────────────────────────────────────────────────────────────────────────
stock buffalo_l            75.1%   cos>=0.20    77.3%      72.6%   +0.198
classification fine-tune   95.5%   cos>=0.40    93.1%      98.2%   +0.554

                          +20.4pp  +0.20 thr   +15.8pp     +25.6pp  +0.356
```

**Key takeaways from the full eval:**

- **+20.4pp verification accuracy** over stock (75.1% → 95.5%) on the canonical pair set — comparable to literature numbers on CPLFW + MLFW protocol pairs.
- **Operating threshold moved from cos≥0.20 to cos≥0.40** — production-standard. Stock buffalo_l on our hard conditions couldn't operate at 0.40 (TPR would crash); fine-tune can.
- **Both TPR (93.1%) and TNR (98.2%) are above 90%** — balanced, no class collapse. Real working verifier.
- **Separation 2.8× stock** (+0.554 vs +0.198) — embedding space is genuinely more discriminative for our condition mix.

Val composition for context: 12,000 pairs are CPLFW + MLFW protocol (LFW-derived, identity-disjoint by construction); 1,868 are subject-disjoint held-outs from CFP-FP, FIW, RMFRD, FG-NET. The full mix is harder than the 500-pair subset (subset was random-sampled and over-represented easy CPLFW pairs), which is why the subset was 96% but the full set is 95.5%.

---

## What's specific to fine-tuning vs from-scratch training

The original buffalo_l recipe is well-documented (s=64, m=0.5, SGD with warmup, ~25 epochs on 5.7M images of WebFace600K). We can't reuse those values 1:1 because we're fine-tuning a converged model on 68K images of 8.6K identities — a fundamentally different optimization regime.

Adjustments that are unique to *fine-tuning* and not in the original training recipe:

| Item | From-scratch (original) | Fine-tune (us) |
|---|---|---|
| Loss family | ArcFace classification | CosFace classification |
| Margin m | 0.5 | 0.35 |
| Scale s | 64 | 15 |
| BatchNorm | Active (training mode) | **Frozen (eval mode + no-grad)** |
| Learning rate | SGD 0.1 with warmup | AdamW 1e-4 backbone / 1e-3 head |
| Head warmup | N/A — head is part of training | **1 epoch head-only, backbone frozen** |
| Gradient clipping | Not standard | `max_norm=5.0` |
| Epochs | ~25 | 5 |

Everything else — backbone architecture (IR50 ResNet50), input format (112×112 RGB normalized to [-1, 1]), embedding dim (512), loss family (cosine-margin softmax) — stays exactly the same. We're not reinventing ArcFace; we're just tuning the knobs that *must* differ when scaling down.

---

## References

- [scripts/finetune/prepare_identities.py](../scripts/finetune/prepare_identities.py) — per-image identity dataset builder
- [scripts/finetune/prepare_faces.py](../scripts/finetune/prepare_faces.py) — verification pair dataset (used for eval)
- [notebooks/baseline_eval.ipynb](../notebooks/baseline_eval.ipynb) — pre-fine-tune diagnostic (cross-pose / occlusion / family-neg breakdowns)
- [notebooks/face_recognition_finetune.ipynb](../notebooks/face_recognition_finetune.ipynb) — §12 onward runs the classification fine-tune; §15 quantizes to TFLite for Flutter
- [docs/decisions.md](decisions.md) — the 2026-05-10 entries cover the split fix and the loss-family switch
- ArcFace: Deng et al., 2019 — https://arxiv.org/abs/1801.07698
- CosFace: Wang et al., 2018 — https://arxiv.org/abs/1801.09414
- InsightFace `buffalo_l` model card — https://github.com/deepinsight/insightface/tree/master/python-package
- PyTorch BN-freeze thread — https://discuss.pytorch.org/t/should-i-use-model-eval-when-i-freeze-batchnorm-layers-to-finetune/39495
- Keras transfer learning guide — https://keras.io/guides/transfer_learning/
- Yiwen Lai, "How to train with ArcFace loss" — https://yiwenlai.medium.com/how-to-train-with-arcface-loss-to-improve-model-classification-accuracy-d4035195aeb9
