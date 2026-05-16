# Text-only LoRA → `.litertlm` recipe for Gemma 4 on-device

End-to-end reproduction of the working text-finetune `.litertlm` pipeline.

> **THE ONE RECIPE THAT WORKS (validated 2026-05-15 by independent Claude session):** copy `notebooks/merge_lora.ipynb` (the vision-LoRA notebook), point Phase 1 at your text LoRA, and run Phase 2 unchanged — including `--task image_text_to_text` and the `add_hf_tokenizer()` call. The bundle exports as multimodal even though your LoRA is text-only, and chat output is coherent.
>
> **What does NOT work today:** `--task text_generation` via `notebooks/merge_care_dialogue_lora.ipynb` or `merge_care_dialogue_lora_e2b.ipynb`. That pipeline produces 6+ broken bundles per the 2026-05-15 troubleshooting doc — half-formed `<\|tool_call>` envelopes, mixed-language token spam, emoji walls. The 2026-05-15 SP_Tokenizer splice fix recovers usable bundles via [`scripts/splice_lora_into_base.py`](../scripts/splice_lora_into_base.py), but the cleaner path is to never produce broken bundles in the first place.
>
> **Why the vision recipe works for text LoRAs:** `--task image_text_to_text` exports a multimodal-aware embedder + tokenizer.json that the `tf_lite_prefill_decode` runtime expects. `--task text_generation` exports a different embedder (SIGSEGVs in `embedding_lookup::EvalHybrid` on-device) AND a different tokenizer.json with subtle special-token differences from what the LoRA-merged transformer was trained against. The "text-only optimization" of `--task text_generation` is not viable on Gemma 4 in `litert-torch` today.
>
> Companion doc: [`fine-tuned-gemma4-on-device.md`](fine-tuned-gemma4-on-device.md) for the original vision-LoRA recipe (the recipe is now identical for text-only — just swap the LoRA source).

## TL;DR

1. Train your text-only LoRA with Unsloth (q/k/v/o on language layers, attention-only).
2. Merge with `model.save_pretrained_merged()`.
3. Use **`notebooks/merge_lora.ipynb`** for export+bundle — change Phase 1 cells to load your text LoRA, leave Phase 2 unchanged.
4. Result: 2.84 GB multimodal bundle that runs on Pixel 9 Pro GPU with full delegation.

If you have a broken bundle from `--task text_generation`, salvage with [`scripts/splice_lora_into_base.py --from-base SP_Tokenizer tf_lite_embedder tf_lite_per_layer_embedder`](../scripts/splice_lora_into_base.py). One-minute byte-level fix, no re-export.

---

## Phase 1 — Train + merge LoRA (host or Colab, GPU)

Same as the vision recipe; only the LoRA target modules differ. For text-only, attention-only:

```python
from unsloth import FastModel

model, tokenizer = FastModel.from_pretrained(
    "unsloth/gemma-4-E2B-it",
    load_in_4bit=True,
    full_finetuning=False,
)

model = FastModel.get_peft_model(
    model,
    finetune_vision_layers=False,      # text-only
    finetune_language_layers=True,
    finetune_attention_modules=True,
    finetune_mlp_modules=False,        # attention-only
    r=8, lora_alpha=16,
    target_modules=["q_proj", "k_proj", "v_proj", "o_proj"],
)

# ... your SFT / ORPO loop ...

# Critical: save_pretrained_merged dequantizes bnb-4bit → fp16.
# DO NOT use merge_and_unload() + save_pretrained() — that ships bnb-packed
# weights downstream-incompatible with litert-torch.
model.save_pretrained_merged("/content/merged", tokenizer)
```

Sanity-check the merged checkpoint is fp16 (not bnb-packed) before exporting:

```python
from safetensors import safe_open
with safe_open("/content/merged/model.safetensors", framework="pt") as f:
    for key in list(f.keys())[:3]:
        t = f.get_tensor(key)
        print(key, t.dtype, t.shape)
# expect: torch.float16, torch.Size([..., ...]) — multi-dim, not [N, 1]
```

---

## Phase 2 — Export with `litert-torch` (Colab, ~25 min on T4 / A100)

### 2a. Pinned dependencies

```bash
pip install -q torch==2.11.0 torchvision==0.26.0 torchao==0.17.0 \
    transformers==5.5.4 tensorflow==2.21.0 safetensors==0.7.0 \
    "protobuf>=7.34,<8" \
    "litert-torch @ git+https://github.com/google-ai-edge/litert-torch.git@main"
```

These are tested-working as of 2026-04-26. The PyPI `litert-torch==0.8.0` caps `torch<2.10` but the export code paths need 2.11+. Always install from GitHub `main`.

### 2b. Strip `quantization_config` from the merged `config.json`

Unsloth leaves a `quantization_config` block that trips `litert-torch`'s assertion:

```python
import json, os
config_path = "/content/merged/config.json"
with open(config_path) as f:
    config = json.load(f)
config.pop("quantization_config", None)
with open(config_path, "w") as f:
    json.dump(config, f, indent=2)
```

### 2c. Apply both `litert-torch` patches

Even for `--task text_generation`, **both** patches are required because `litert-torch`'s `exportables.py` imports `model_ext/gemma4/vision_exportable.py` at module-load time regardless of task. The shipped vision_exportable is stubbed and breaks the import. The pooler patch edits `transformers/models/gemma4/modeling_gemma4.py` — without it, the bundle exports successfully but **SEGVs at runtime in `tflite::ops::builtin::embedding_lookup::EvalHybrid` during the first prefill** (verified 2026-05-12).

The full patch code lives in `notebooks/merge_lora.ipynb` cell 20 and `notebooks/merge_care_dialogue_lora.ipynb` cell 24. Two functions get registered:

- `LiteRTExportableModuleForGemma4VisionEncoder` — borrows from the Gemma 3n path
- `LiteRTExportableModuleForGemma4VisionAdapter` — same

And one `transformers` source edit:

```python
# In transformers/models/gemma4/modeling_gemma4.py — JAX/MLIR can't trace
# `hidden_states[pooler_mask]`. Replace with a static slice:
#   hidden_states = hidden_states.squeeze(0)[:256]
# (mask is fixed [True]*256+[False]*24 for our 224x224 / 280-token input)
```

### 2d. Run the export

```bash
litert-torch export_hf /content/merged /content/text-export \
    --externalize_embedder \
    --quantization_recipe dynamic_wi4_afp32 \
    --task text_generation \
    --keep_temporary_files=True
```

**Key flag choices for text-only:**

| Flag | Value | Why |
|---|---|---|
| `--task` | `text_generation` | No vision encoder/adapter sections in the export (~5 min faster, no `--vision_encoder_quantization_recipe` needed) |
| `--externalize_embedder` | always | Required for Gemma 4's PLE architecture (assertion error without it) |
| `--quantization_recipe` | `dynamic_wi4_afp32` | int4 weights, fp32 activations. Fits on Pixel; matches base bundle's main-language-model recipe. Other choices: `weight_only_wi8_afp32` (~8 GB, OOMs Android lowmemorykiller), `weight_only_wi4_afp32` (~4 GB, untested as of 2026-05-15) |
| `--keep_temporary_files` | `True` | Preserves the `tmp*` subdir with the per-layer tflites the custom bundler needs |
| `--experimental_lightweight_conversion` | **omit** | Letting MLIR canonical folding run is required for GPU eligibility (folds the 81 LoRA scale*weight residual MULs the OpenCL delegate would otherwise reject). Quality holds with `dynamic_wi4_afp32` on E2B in fresh sessions — see [`fine-tuned-gemma4-on-device.md`](fine-tuned-gemma4-on-device.md) finding #8a |

**Expected outcome:** `litert-torch`'s `package_model` step at the end **will fail** with `TypeError: 'NoneType' object is not subscriptable` (its Gemma 3 metadata builder reads `image_processor.size['height']` on None). Ignore — we promote the `*_quantized.tflite` files from the `tmp*` dir before that step crashes and build our own bundle. The `model_quantized.tflite` (the prefill_decode) and `tokenizer.json` are what we need.

---

## Phase 3 — Build the `.litertlm` bundle (THE FIX)

This is where text-only fine-tunes broke from 2026-04-26 → 2026-05-15. The original vision-LoRA recipe used `builder.add_hf_tokenizer(...)` which writes an `HF_Tokenizer_Zlib` section. That works for the vision-LoRA bundle because... actually it shouldn't have worked there either, and likely contributed to the "model is dumb" perception during the 2026-04-26 marathon. For text-only it always produces gibberish on-device because the prefill_decode expects SentencePiece IDs.

**The fix: splice the official `SP_Tokenizer` section byte-for-byte from base**, exactly like we already do for audio + sentinels + drafter.

### 3a. Extract base sections (run once, idempotent)

```python
from pathlib import Path
from ai_edge_litert.internal import litertlm_core
from ai_edge_litert.internal import litertlm_header_schema_py_generated as schema

WANTED = {
    "SP_Tokenizer":               "sp_tokenizer.bin",   # ← THE FIX
    "LlmMetadataProto":           "llm_metadata.pb",
    "tf_lite_embedder":           "embedder.tflite",
    "tf_lite_per_layer_embedder": "per_layer_embedder.tflite",
    "tf_lite_audio_encoder_hw":   "audio_encoder_hw.tflite",
    "tf_lite_audio_adapter":      "audio_adapter.tflite",
    "tf_lite_end_of_audio":       "end_of_audio.tflite",
    "tf_lite_vision_encoder":     "vision_encoder.tflite",
    "tf_lite_vision_adapter":     "vision_adapter.tflite",
    "tf_lite_end_of_vision":      "end_of_vision.tflite",
    "tf_lite_mtp_drafter":        "mtp_drafter.tflite",
}

def _decode_kv_value(kv):
    v = kv.Value()
    if v is None:
        return None
    obj = schema.VdataCreator(kv.ValueType(), v)
    val = getattr(obj, "value", None)
    return val.decode(errors="replace") if isinstance(val, bytes) else val


def extract_base_sections(base_path: str, out_dir: str) -> Path:
    out = Path(out_dir); out.mkdir(parents=True, exist_ok=True)
    data = Path(base_path).read_bytes()
    assert data[:8] == b"LITERTLM"
    header_end = int.from_bytes(data[24:32], "little")
    meta = schema.LiteRTLMMetaData.GetRootAs(
        data[litertlm_core.HEADER_BEGIN_BYTE_OFFSET:header_end], 0)
    sec = meta.SectionMetadata()

    for i in range(sec.ObjectsLength()):
        obj = sec.Objects(i)
        begin, end = obj.BeginOffset(), obj.EndOffset()
        dtype_name = litertlm_core.any_section_data_type_to_string(obj.DataType())

        section_id = dtype_name if dtype_name in ("LlmMetadataProto", "SP_Tokenizer") else None
        if section_id is None:
            for j in range(obj.ItemsLength()):
                kv = obj.Items(j)
                if kv.Key() and kv.Key().decode() == "model_type":
                    section_id = _decode_kv_value(kv)
                    break

        if section_id and section_id in WANTED:
            (out / WANTED[section_id]).write_bytes(data[begin:end])

    return out

extract_base_sections(
    "models/gemma4-e2b-base/gemma-4-E2B-it.litertlm",
    "/content/base-sections",
)
```

### 3b. Build the bundle — splice tokenizer + embedder + audio + vision + drafter from base

```python
import shutil, dataclasses
from ai_edge_litert.internal import litertlm_builder
from ai_edge_litert.internal.litertlm_builder import _SectionObject, Metadata, DType

_SECTION_FIELDS = [f.name for f in dataclasses.fields(_SectionObject)]


def _add_section(builder, path, model_type_str, *,
                 data_type=schema.AnySectionDataType.TFLiteModel,
                 backend_constraint=None):
    """Bypasses TfLiteModelType enum for sections it doesn't cover
    (SP_Tokenizer, end_of_vision, mtp_drafter, embedders)."""
    metadata = []
    if model_type_str:
        metadata.append(Metadata(key="model_type", value=model_type_str, dtype=DType.STRING))
    if backend_constraint:
        metadata.append(Metadata(key="backend_constraint", value=backend_constraint, dtype=DType.STRING))
    kwargs = {"metadata": metadata, "data_type": data_type}
    if "data_writer" in _SECTION_FIELDS:
        kwargs["data_writer"] = lambda stream, _p=path: shutil.copyfileobj(open(_p, "rb"), stream)
    elif "data_reader" in _SECTION_FIELDS:
        kwargs["data_reader"] = lambda _p=path: open(_p, "rb").read()
    elif "data" in _SECTION_FIELDS:
        kwargs["data"] = open(path, "rb").read()
    else:
        raise RuntimeError(f"Unknown _SectionObject fields: {_SECTION_FIELDS}")
    builder._sections.append(_SectionObject(**kwargs))


def build_text_finetune_bundle(local_export_dir: str, base_sections_dir: str,
                                output_path: str) -> Path:
    """Build a 12-section bundle. Only `tf_lite_prefill_decode` comes from our
    LoRA-merged export; everything else is byte-spliced from base."""

    local = Path(local_export_dir)
    base  = lambda f: f"{base_sections_dir}/{f}"

    # Promote *_quantized.tflite from any tmp* subdir (litert-torch leaves them there)
    for sub in sorted(p for p in local.iterdir() if p.is_dir() and p.name.startswith("tmp")):
        for f in sub.iterdir():
            if f.suffix == ".tflite" or f.name == "tokenizer.json":
                dst = local / f.name
                if not dst.exists():
                    shutil.copy2(f, dst)

    builder = litertlm_builder.LitertLmFileBuilder()
    builder.add_system_metadata(Metadata("author", "Zekra (text LoRA, SP-tokenizer-spliced)", DType.STRING))
    builder.add_llm_metadata(base("llm_metadata.pb"))

    # ── THE FIX — SP_Tokenizer, byte-spliced from base. Do NOT call add_hf_tokenizer().
    _add_section(builder, base("sp_tokenizer.bin"),
                 model_type_str=None,
                 data_type=schema.AnySectionDataType.SP_Tokenizer)

    # Base — language embedders (LoRA didn't touch them; ours crash embedding_lookup::EvalHybrid on-device)
    _add_section(builder, base("embedder.tflite"),           "tf_lite_embedder")
    _add_section(builder, base("per_layer_embedder.tflite"), "tf_lite_per_layer_embedder")

    # Base — audio stack
    _add_section(builder, base("audio_encoder_hw.tflite"), "tf_lite_audio_encoder_hw", backend_constraint="cpu")
    _add_section(builder, base("audio_adapter.tflite"),    "tf_lite_audio_adapter",    backend_constraint="cpu")
    _add_section(builder, base("end_of_audio.tflite"),     "tf_lite_end_of_audio")

    # Base — vision stack
    builder.add_tflite_model(base("vision_encoder.tflite"),
                             litertlm_builder.TfLiteModelType.VISION_ENCODER)
    _add_section(builder, base("vision_adapter.tflite"),   "tf_lite_vision_adapter",   backend_constraint="cpu")
    _add_section(builder, base("end_of_vision.tflite"),    "tf_lite_end_of_vision")

    # Ours — main language model (the only LoRA-affected section)
    builder.add_tflite_model(str(local / "model_quantized.tflite"),
                             litertlm_builder.TfLiteModelType.PREFILL_DECODE)

    # Base — speculative drafter
    _add_section(builder, base("mtp_drafter.tflite"), "tf_lite_mtp_drafter", backend_constraint="cpu")

    Path(output_path).parent.mkdir(parents=True, exist_ok=True)
    with open(output_path, "wb") as f:
        builder.build(f)
    return Path(output_path)


build_text_finetune_bundle(
    local_export_dir="/content/text-export",
    base_sections_dir="/content/base-sections",
    output_path="/content/text-finetune.litertlm",
)
```

### 3c. Verify the bundle

```bash
python notebooks/inspect_litertlm.py /content/text-finetune.litertlm | head -16
```

Expected output (the load-bearing line is `[1] SP_Tokenizer`, NOT `HF_Tokenizer_Zlib`):

```
=== Sections (12) ===
  [0] LlmMetadataProto:    (0.0 MB)
  [1] SP_Tokenizer:        (4.7 MB)   ← MUST be SP, not HF_Tokenizer_Zlib
  [2] tf_lite_embedder:    (103.8 MB) ← from base verbatim
  [3] tf_lite_per_layer_embedder: (1284.5 MB) ← from base verbatim
  [4] tf_lite_audio_encoder_hw:  (94.1 MB) ← cpu, from base
  [5] tf_lite_audio_adapter:     (9.4 MB) ← cpu, from base
  [6] tf_lite_end_of_audio:      (0.0 MB) ← from base
  [7] tf_lite_vision_encoder:    (219.1 MB) ← from base
  [8] tf_lite_vision_adapter:    (4.7 MB) ← cpu, from base
  [9] tf_lite_end_of_vision:     (0.0 MB) ← from base
  [10] tf_lite_prefill_decode:   (1140 MB) ← OURS (LoRA-merged)
  [11] tf_lite_mtp_drafter:      (44.3 MB) ← cpu, from base
```

If `[1]` says `HF_Tokenizer_Zlib` → the splice fix wasn't applied → bundle will spit gibberish on-device. Re-build cell 3b or use the salvage script (next section).

---

## The actually-working shipping recipe (2026-05-15) — face-shell + care-wi8 splice

Phase 3 above (SP_Tokenizer splice from base) produces a bundle that loads cleanly but had two persistent runtime issues for care-dialogue LoRA: `dyn-wi4-e2b` ANRs the app on the first chat turn (generation too slow), and `dyn-wi8` produced token salad on its own. Tested 8 care variants this way — none worked.

What works: **take the proven face-LoRA bundle's structure and splice in only the care-LoRA's `prefill_decode`**, at **wi8 precision (not wi4)**. The face LoRA's bundle has fine-tuned embedders (204 MB vs base's 104 MB) at a less aggressive quant recipe; those produce well-behaved activations going into the LoRA-merged-and-quantized prefill_decode. wi8 (vs wi4) on the care prefill_decode is required for persona signal to survive quantization — wi4 muted the care persona to base-Gemma identity.

### Inputs

- `models/gemma4-e2b-faces/model.litertlm` — the proven-working GPU face-LoRA bundle (2.84 GB, `dynamic_wi4_afp32`, flag-OFF). Do not regenerate — this is the canonical shell.
- `models/gemma4-e2b-care-fixed/model-dyn-wi8.litertlm` — care-dialogue LoRA-merged + `dynamic_wi8_afp32` export. On its own this bundle produced picnic (broken HF_Tokenizer_Zlib at section [1]); spliced this way it works because we use face's tokenizer + face's embedders.

### Splice command

```bash
python scripts/splice_lora_into_base.py \
  --lora-bundle models/gemma4-e2b-care-fixed/model-dyn-wi8.litertlm \
  --base-bundle models/gemma4-e2b-faces/model.litertlm \
  --output     models/gemma4-e2b-care-fixed/model-faceshell-care-wi8.litertlm \
  --from-base  LlmMetadataProto HF_Tokenizer_Zlib \
               tf_lite_embedder tf_lite_per_layer_embedder \
               tf_lite_audio_encoder_hw tf_lite_audio_adapter tf_lite_end_of_audio \
               tf_lite_vision_encoder tf_lite_vision_adapter tf_lite_end_of_vision \
               tf_lite_mtp_drafter
```

Output: 3.98 GB. Section [1] = `HF_Tokenizer_Zlib` (face's — `SP_Tokenizer` fix from Phase 3 is NOT required when face's HF tokenizer is what surrounds the prefill_decode; the earlier SP/HF distinction mattered for the standalone care bundle, not for this splice).

### Verified on-device (2026-05-15 21:41, Pixel 9 Pro)

```
backend: GPU
Replacing 865/865 + 1533/1533 nodes (LITERT_CL) — full GPU delegation, single partition each
GemmaService: model loaded
GemmaService: session started (12 tools)
GemmaService: warm-up done in 2663ms
```

Chat turn 1: clean, in-character Zekra reply.

### Why this works when the SP_Tokenizer splice didn't

| section | Phase-3 SP splice path | Face-shell splice path |
|---|---|---|
| `[1] tokenizer` | base `SP_Tokenizer` (4.7 MB) | face's `HF_Tokenizer_Zlib` (5.5 MB) |
| `[2] embedder` | base (103.8 MB) | face's fine-tuned (204.5 MB, less aggressive quant) |
| `[3] per_layer_embedder` | base (1284.5 MB) | face's (1177.6 MB) |
| `[10] prefill_decode` | care `dyn-wi4` (1162 MB, ANR'd) or care `dyn-wi8` (2302 MB, picnic standalone) | care `dyn-wi8` (2302 MB, works in this shell) |

The Phase-3 path mismatches base's aggressively-quantized embedder output with the LoRA-merged-and-quantized prefill_decode input. The numerical interaction triggers slow dequant paths on GPU (ANR at wi4) or wrong logits (picnic at wi8). The face shell's embedder was exported by the same `litert-torch` pipeline as the care `prefill_decode`, so the cross-section numerical conventions are compatible.

### Constraint — E2B-only

`wi8 prefill_decode` for E4B would be ~4.5 GB just for the language model, plus embedders + audio + vision = ~7-8 GB total. Android `lowmemorykiller` already killed this size class once (memory `project_e2b_is_ondevice_target`). On-device is E2B-only territory. Use HF Inference for E4B.

### Open question — persona stability across long conversations

Verified `warm-up done` + at least one clean chat turn on 2026-05-15. Long-conversation persona stability, tool-calling reliability across many turns, and behavioral fidelity vs the Mac/Ollama reference are not yet measured. Treat as "the first bundle that runs and sounds Zekra-shaped," not "production-ready."

---

## Salvage path — fix existing broken bundles without re-export

If you have already-exported bundles with the HF tokenizer and don't want to burn another 25-min Colab cycle:

```bash
python scripts/splice_lora_into_base.py \
  --lora-bundle  models/gemma4-e2b-care/model-dyn-wi4-e2b.litertlm \
  --base-bundle  models/gemma4-e2b-base/gemma-4-E2B-it.litertlm \
  --output       models/gemma4-e2b-care-fixed/model-dyn-wi4-e2b.litertlm \
  --from-base    SP_Tokenizer tf_lite_embedder tf_lite_per_layer_embedder
```

~1 minute per bundle. Byte-level splice — no quantization, no re-export. Validated on six bundles 2026-05-15.

---

## Deploying to Pixel + verifying engine init

Use the [`deploy-zekra-bundle`](../.claude/skills/deploy-zekra-bundle/SKILL.md) skill — it handles `adb install -r` (preserves data), `run-as` copy into `app_flutter/`, verbose logcat, and grep for the success patterns.

Quick manual recipe:

```bash
adb push <bundle.litertlm> /data/local/tmp/model.litertlm
adb shell "run-as com.zekra.zekra cp /data/local/tmp/model.litertlm app_flutter/model.litertlm"
adb shell "am force-stop com.zekra.zekra"
adb shell "setprop log.tag.LiteRtLmEngine VERBOSE; setprop log.tag.tflite VERBOSE"
adb logcat -c
adb shell "monkey -p com.zekra.zekra -c android.intent.category.LAUNCHER 1"

# After ~30s
adb logcat -d | grep -E "Replacing.*node|backend:|GemmaService" | head -10
```

Expected (GPU success):

```
I/LiteRtLmEngine: Initializing LiteRT-LM engine with backend: GPU
I/tflite: Replacing 865/865 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 0.
I/tflite: Replacing 1533/1533 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 1.
GemmaService: model loaded
```

---

## Common failure modes — quick reference

| Symptom | Cause | Fix |
|---|---|---|
| Half-formed `<\|tool_call>` envelopes, mixed-language token spam | `HF_Tokenizer_Zlib` instead of `SP_Tokenizer` at section [1] | Splice SP_Tokenizer from base (Phase 3) or re-bundle via [`scripts/splice_lora_into_base.py`](../scripts/splice_lora_into_base.py) |
| Bundle exports OK but SEGV in `embedding_lookup::EvalHybrid` during prefill | Quantized embedder bytes are wi4-packed in a way the runtime mis-decodes | Splice base's `tf_lite_embedder` + `tf_lite_per_layer_embedder` byte-for-byte (Phase 3) |
| Bundle exports but SEGV in pooler at runtime | Patch 2 (`hidden_states[pooler_mask]` → static slice) wasn't applied | Re-run cell 24 of `merge_care_dialogue_lora.ipynb` to apply both patches before export |
| `litert-torch` import error on Gemma 4 vision_exportable | Patch 1 (custom Gemma4VisionEncoder/Adapter) wasn't applied | Same — apply both patches even for `--task text_generation` |
| `package_model` step at end of export fails with `'NoneType' object is not subscriptable` | Expected — Gemma 3 metadata builder doesn't handle Gemma 4 | Ignore. We promote `*_quantized.tflite` from `tmp*` and bundle ourselves |
| Engine init fails on GPU with `INTERNAL: ERROR: [llm_litert_compiled_model_executor.cc:1955]` | `--experimental_lightweight_conversion` was passed → 81 unfolded `MUL(const,const)` ops the GPU rejects | Re-export without that flag. Letting MLIR canonical folding run is mandatory for GPU |
| Bundle loads but Android lowmemorykiller kills engine init | `weight_only_wi8_afp32` produces ~8 GB bundle that exceeds Pixel RAM headroom | Use `dynamic_wi4_afp32` (~3.8 GB) instead |
| `flutter install --debug` wiped my bundle | Yes — it uninstalls first. Always re-push after `flutter install` | Use `adb install -r` to preserve app data on iteration |

---

## What about E4B?

E4B `dynamic_wi4_afp32` produces token-loop garbage even with all of the above fixes (verified 2026-05-12). The accumulated int4 quantization error across ~4B params overruns int4's precision budget. Ship E2B.

---

## Sources

- [`fine-tuned-gemma4-on-device.md`](fine-tuned-gemma4-on-device.md) — original vision-LoRA recipe, finding #8 and #8a (the GPU/MLIR/quantization story)
- [`litertlm-bundle-quantization-2026-05-15.md`](litertlm-bundle-quantization-2026-05-15.md) — the SP_Tokenizer bug diagnosis + base recipe analysis
- [`scripts/splice_lora_into_base.py`](../scripts/splice_lora_into_base.py) — salvage script for already-broken bundles
- [`scripts/rebuild_care_bundle.py`](../scripts/rebuild_care_bundle.py) — also splices SP_Tokenizer correctly; reference impl
- [`notebooks/merge_lora.ipynb`](../notebooks/merge_lora.ipynb) — vision-LoRA merge notebook (cell 20 patches, cell 24 export, cell 26 bundle)
- [`notebooks/merge_care_dialogue_lora.ipynb`](../notebooks/merge_care_dialogue_lora.ipynb) — text-only merge notebook; **cell 26 currently has the `add_hf_tokenizer` bug** — apply the Phase 3b fix above before next export
- Auto-memory: `project_litert_export_working.md`, `project_litertlm_export_history.md`, `project_litertlm_tokenizer_splice.md`
