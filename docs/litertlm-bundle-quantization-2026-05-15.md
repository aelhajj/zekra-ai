# LiteRT-LM bundle analysis — tokenizer bug + base quant recipe (2026-05-15)

Reverse-engineering of the official Gemma 4 E2B `.litertlm` bundle and what it tells us about our LoRA-merged exports. Surfaced two separate problems today:

1. **Tokenizer bug** — every fine-tune export this week shipped a wrong tokenizer section, producing token-distribution salad on-device. Fixed via byte-level splice from base. Recipe-independent.
2. **Quantization recipe gap** — base uses a mixed INT2/INT4/INT8 scheme; our exports are uniform-bit-width and ~3× larger than base. Partially closable; some of the gap is structural (export-pipeline trace differences), not a recipe choice.

Companion to [`fine-tuned-gemma4-on-device.md`](fine-tuned-gemma4-on-device.md) (the export-pipeline recipe) and [`decisions.md`](decisions.md) (2026-05-15 SP_Tokenizer-splice entry).

## TL;DR

- Bundle inspector: `python notebooks/inspect_litertlm.py <path>` lists 12 sections and decoded metadata.
- Per-tensor analysis: `python -c "import tensorflow as tf; tf.lite.Interpreter(model_path=…)"` reads tensor dtypes + quant params; the flatbuffers schema in `tensorflow/lite/python/schema_py_generated.py` reads inline + external buffer sizes for on-disk byte accounting.
- All commands run against extracted `tf_lite_prefill_decode` sections under `/tmp/quant_inspect/`.

---

## 1. The tokenizer bug

### Symptom

Four `.litertlm` bundles exported via `notebooks/merge_care_dialogue_lora_e2b.ipynb` (`model-dyn-wi8`, `model-dyn-wi8-auto`, `model-wo-wi8`, `model-wo-wi8-auto`, plus `model-dyn-wi4-e2b{,-auto}`) all produced incoherent output on-device: half-formed `<|tool_call>` envelopes, mixed-language token spam, emoji walls. **Identical pathology across every quantization recipe** — that's the giveaway that the bug is upstream of quantization.

### Diagnosis

`notebooks/inspect_litertlm.py` on the base bundle:

```
[1] SP_Tokenizer: bytes 32768..4721781 (4.7 MB)
```

On every care bundle:

```
[1] HF_Tokenizer_Zlib: bytes 32768..5578304 (5.5 MB)
```

Base ships SentencePiece. Our bundles ship a zlib-wrapped HuggingFace `tokenizer.json`. The `tf_lite_prefill_decode` (the LoRA-merged transformer) is byte-identical-vocab to base — our LoRA only touched q/k/v/o attention modules, not the embed table — so it expects Google's SentencePiece tokenization. Feeding it HF-flavored IDs (subtly different special-token handling, whitespace, normalizer) → wrong vocab IDs → garbage logits.

Root cause in the merge notebook (cell 26 pre-fix):

```python
builder.add_hf_tokenizer(str(tok_path))   # writes HF_Tokenizer_Zlib section
```

Sibling scripts already documented this and dodged it:

- [`scripts/rebuild_care_bundle.py:195`](../scripts/rebuild_care_bundle.py) — *"SP tokenizer from base — write directly into builder._sections since add_hf_tokenizer would zlib-wrap it as HF, which is wrong."*
- [`scripts/splice_lora_into_base.py:260`](../scripts/splice_lora_into_base.py) — *"convenience methods … re-frame and re-compress … parser panics (verified 2026-05-12 with HF_Tokenizer_Zlib)."*

The merge notebook diverged from the proven pattern and ate ~10 GB of Colab export time on six bundles that were never going to work.

### Fix

Two paths, both validated:

**A. Re-export (cell 26 patched 2026-05-15)** — add `"SP_Tokenizer": "sp_tokenizer.bin"` to `_WANTED`, resolve it by `dtype_name` in `extract_base_sections`, splice raw bytes into `builder._sections` with `data_type=schema.AnySectionDataType.SP_Tokenizer`. Same pattern as `LlmMetadataProto`. No `add_hf_tokenizer` call.

**B. Salvage existing bundles (no re-export)** — `scripts/splice_lora_into_base.py` accepts `--from-base SP_Tokenizer tf_lite_embedder tf_lite_per_layer_embedder` and produces a corrected bundle by swapping just those three sections from base. Fast (~1 min per bundle, byte-level splice). Produces `models/gemma4-e2b-care-fixed/<variant>.litertlm`.

After salvage:

```
$ python notebooks/inspect_litertlm.py models/gemma4-e2b-care-fixed/model-dyn-wi8.litertlm
  [0] LlmMetadataProto       (0.0 MB)   ← from LoRA bundle
  [1] SP_Tokenizer            (4.7 MB)  ← from base verbatim (the fix)
  [2] tf_lite_embedder       (103.8 MB) ← from base verbatim
  [3] tf_lite_per_layer_emb  (1284.5 MB) ← from base verbatim
  …
  [10] tf_lite_prefill_decode (2302.0 MB) ← our LoRA-merged transformer
```

### On-device validation (Pixel 9 Pro, GPU)

```
backend: GPU
Replacing 865 out of 865 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 0.
Replacing 1533 out of 1533 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 1.
GemmaService: model loaded
GemmaService: warm-up done in 4001ms
```

Full GPU delegation, no rejection. Chat reply to "hi" was `Hello Hello Hello 😊👋😊👋` — repetitive but coherent (no envelope leak, no language spam). Quality concerns now distinct from the tokenizer bug; see §3.

---

## 2. Base recipe — INT2 / INT4 / INT8 mixed

### Approach

Extract `tf_lite_prefill_decode` from each bundle, walk the flatbuffer's `Buffer` table, sum `data` (inline) + `size` (external offset) bytes by the dtype of the first tensor referencing each buffer.

Schema: `tensorflow/lite/python/schema_py_generated.py` exposes `Model.GetRootAs(...)` → `Buffers(i).DataLength()` (inline) + `Buffers(i).Size()` (external blob length). `tf.lite.Interpreter.get_tensor_details()` reports sub-byte storage (INT4, INT2) as INT8 because the runtime packs them into byte buffers — only the schema-level enum exposes the real dtype.

### Findings — `tf_lite_prefill_decode` byte accounting

| | total weights | INT2 | INT4 | INT8 | FP32 |
|---|---|---|---|---|---|
| **base E2B** (`gemma-4-E2B-it.litertlm`) | 778 MB | 383.8 MB | 351.5 MB | 41.3 MB | 1.1 MB |
| `care-fixed/dyn-wi4-e2b` (ours) | 1140.9 MB | — | 1139.7 MB | — | 1.1 MB |
| `care-fixed/dyn-wi8` (ours) | 2280.6 MB | — | — | 2279.5 MB | 1.1 MB |
| `care-fixed/wo-wi8` (ours) | 2280.6 MB | — | — | 2279.5 MB | 1.1 MB |

Base composition unpacked:

- **INT2: 100.7 MB single tensor** — `LanguageModel.decode_graph/LanguageModel.decode_softmax/...` — the materialized LM-head output projection. Shape `[262144, 1536]` (vocab × hidden); at 2 bits/elem packs to ~100 MB.
- **INT4: ~350 MB** distributed across transformer matmul weights. Largest single INT4 tensor is 4.7 MB.
- **INT8: ~41 MB** for smaller weights (RMSNorm scales, biases).
- **FP32: 1.1 MB** for tiny constants.

### `ai_edge_quantizer` recipe matching

`ai_edge_quantizer.recipe` exports these canned functions, all single-bit-width:

| recipe | weight bits | compute precision | granularity |
|---|---|---|---|
| `weight_only_wi8_afp32` | 8 | FLOAT | CHANNELWISE |
| `dynamic_wi8_afp32` | 8 | INTEGER | CHANNELWISE |
| `dynamic_legacy_wi8_afp32` | 8 | INTEGER | CHANNELWISE (block_size=0, min_weight_elements=1024) |
| `weight_only_wi4_afp32` | 4 | FLOAT | CHANNELWISE |
| `dynamic_wi4_afp32` | 4 | INTEGER | CHANNELWISE |
| `static_wi8_ai8` | 8 | INTEGER (activations int8) | CHANNELWISE |
| `static_wi8_ai16` | 8 | INTEGER (activations int16) | CHANNELWISE |

**No canned recipe matches base's mixed INT2/INT4/INT8 scheme.** The recipe DSL itself supports it — recipes are lists of `{regex, operation, op_config}` rules with per-rule `num_bits` — but base's mix is custom, likely produced by Google internally with calibration data we don't have.

---

## 3. The architectural wrinkle — our prefill_decode has no separate LM head

### Discovery

The INT2 trick in base targets a `[262144, 1536]` tensor in `decode_softmax`. Listing our `dyn-wi4-e2b` prefill_decode's 2D weights ≥1 M elements:

| shape | count | role (inferred from tensor name) |
|---|---|---|
| `(6144, 1536)` | 28 | MLP gate/up_proj, small-attention layers |
| `(1536, 6144)` | 14 | MLP down_proj, small-attention layers |
| `(1536, 2048)` | 12 | attention o_proj, small-attention layers |
| `(2048, 1536)` | 12 | attention q/k/v_proj, small-attention layers |
| `(4096, 1536)` | 2 | attention q/k/v_proj, full-attention layers |
| `(1536, 4096)` | 2 | attention o_proj, full-attention layers |
| `(8960, 1536)` | 1 | one full-attention MLP up/gate (intermediate=8960) |

No `262144`-row tensor. Tensor names start with `…LiteRTExportableModuleForDecoderOnlyLMPrefillExternalEmbedder/Gemma4TextModel_language_model/Gemma4TextDecoderLayer_<N>/…`. The `ExternalEmbedder` in the path name is the giveaway — our litert-torch export preserves Gemma 4's tied-embeddings, so the LM head logits come from a transposed lookup against `tf_lite_embedder` (the embed table, in a separate bundle section we already splice from base verbatim).

Google's converter unfolds the tied-embeddings into a separately-materialized `decode_softmax` and quantizes that to INT2 independently. That optimization isn't expressible by switching `ai_edge_quantizer` recipes — it requires changing the trace.

**Practical implication.** "Apply INT2 to the LM head" doesn't apply to our pipeline as-is. The LM head logits already use base's verbatim embedder bytes (no degradation). The ~100 MB savings base gets from INT2 LM head are not available to us via the recipe alone.

### Remaining size gap

After removing the LM head from the comparison:

- base transformer (INT4 + INT8 + FP32): ~394 MB
- our wi4 transformer (all INT4): ~1140 MB
- ratio: 2.9×

Same bit width, ~3× larger. This is not a recipe issue. Candidate causes (not yet investigated):

1. Sliding-window vs full-attention layers stored separately in our trace, shared in Google's converter.
2. Unsloth merge artifacts — `save_pretrained_merged` writes fp16; round-trip through litert-torch's quantizer may produce non-MLIR-foldable patterns.
3. Different transformer-block fusion choices (e.g., gate/up concat vs separate; QKV concat vs separate).

The first lead is the cheapest to verify: count distinct `Gemma4TextDecoderLayer_<N>` indices in our prefill_decode tensor names and compare to base's. If our trace has 2-3× more layer instances than base, it's a structural duplication; if counts match, it's a fusion / weight-sharing difference per layer.

---

## 3a. Are there other Gemma 4 E2B LiteRT bundles to compare against?

Surveyed 2026-05-15. Google publishes **exactly one** Gemma 4 E2B `.litertlm` bundle: [`litert-community/gemma-4-E2B-it-litert-lm`](https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm) — the 2.58 GB bundle already at `models/gemma4-e2b-base/`. No `-int4`, `-int8`, or alternative-precision variant.

Other Google E2B artifacts on HF:

- [`google/gemma-4-E2B-it-assistant`](https://huggingface.co/google/gemma-4-E2B-it-assistant) — a 78 M-parameter `gemma4_assistant` model. This is the speculative-decoding **draft model**, partner to the main E2B (corresponds to the `mtp_drafter` section in the main bundle, which we already get from base verbatim). Not a quant variant.

Community E2B litertlm uploads:

- Most are byte-identical reuploads of the canonical `litert-community` bundle under personal namespaces (samirsayyed/, aufklarer/, huggingworld/, …).
- **[`nqd145/Gemma-4-E2B-it-abliterated-litertlm`](https://huggingface.co/nqd145/Gemma-4-E2B-it-abliterated-litertlm)**: an abliterated (uncensored) E2B fine-tune. File size: **5.07 GB**. The README confirms `dynamic_wi8_afp32` (same canned `ai_edge_quantizer` recipe as our `model-dyn-wi8`), exported via a "safetensors-to-litertlm" pipeline (not litert-torch). Their bundle lands ~1.2 GB larger than our wi8 fix likely because they re-exported `tf_lite_embedder` + `tf_lite_per_layer_embedder` at INT8 rather than splicing base's bytes (we splice those, saving ~1.2 GB on disk). Useful confirmation: **nobody outside Google has reproduced the INT2/INT4/INT8 mixed recipe** in a public bundle — vanilla `dynamic_wi8_afp32` is the standard community path.

So matching base more closely is not blocked by missing prior art we could just copy — it's a real engineering task (custom recipe + calibration data, or trace-pipeline changes).

## 4. What's actionable today

Ranked by feasibility, with honest scope:

**A. Ship `dynamic_wi4_afp32` instead of `wi8`.** The wi4 bundles already exist (`models/gemma4-e2b-care/model-dyn-wi4-e2b{,-auto}.litertlm`), already spliced (`models/gemma4-e2b-care-fixed/`). 2.7 GB vs wi8's 3.8 GB; same SP_Tokenizer fix. Quality vs wi8 not yet measured on-device.

**B. Investigate the 3× transformer bloat.** Dump distinct `DecoderLayer_<N>` indices in our wi4 prefill_decode and compare against base's. If layer count matches, the duplication is intra-layer; if not, the trace is wrong. If we can close even half of this gap, the bundle drops below base's size at INT4.

**C. Skip INT2-on-LM-head.** Not applicable until the trace is changed to materialize a separate `decode_softmax`. Postpone.

**D. Custom mixed-recipe.** Possible via the regex DSL in `ai_edge_quantizer`, but the tensor-name regexes need to match real names (the prefixes are `litert_torch.generative…`, not `LanguageModel.decode_graph…`). Requires per-pattern testing in Colab. Lower priority than B.

---

## Appendix — repro commands

```bash
# Tokenizer section type at [1]
python notebooks/inspect_litertlm.py models/gemma4-e2b-base/gemma-4-E2B-it.litertlm | head -8
python notebooks/inspect_litertlm.py models/gemma4-e2b-care/model-dyn-wi8.litertlm | head -8

# Salvage one bundle
python scripts/splice_lora_into_base.py \
  --lora-bundle models/gemma4-e2b-care/model-dyn-wi8.litertlm \
  --base-bundle models/gemma4-e2b-base/gemma-4-E2B-it.litertlm \
  --output     models/gemma4-e2b-care-fixed/model-dyn-wi8.litertlm \
  --from-base tf_lite_embedder tf_lite_per_layer_embedder SP_Tokenizer

# Extract prefill_decode for byte-level inspection
python notebooks/extract_tflite.py models/gemma4-e2b-base/gemma-4-E2B-it.litertlm 10 /tmp/quant_inspect/base_prefill_decode.tflite

# Per-dtype byte accounting (snippet in this doc's repro section)
# Sum Buffer.DataLength + Buffer.Size by dtype-of-first-tensor-referencing-buffer.
```
