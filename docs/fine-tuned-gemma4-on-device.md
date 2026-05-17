# Running a Fine-Tuned Gemma 4 E2B On-Device — the Hard-Earned Recipe

> **2026-04-26 status (after a full day of iterating):**
> - **CPU + `--experimental_lightweight_conversion` ON + `dynamic_wi4_afp32` is the proven shipping path.** Quality is intact; first-token latency is reasonable for short chat prompts on Pixel 9 Pro Tensor G4.
> - **GPU + flag-dropped + `dynamic_wi4_afp32` *loads* with full delegation but produces a quality regression** in chat output. Confirmed via A/B test against the same fine-tuned LoRA running through Ollama on Mac (which works fine). The regression comes from int4 + MLIR canonical folding interacting badly with LoRA-merged scale × weight residuals — folding pre-multiplies the residuals before quantization, and int4 lacks the precision headroom to absorb the resulting distribution shift across 2B parameters and many layers.
> - **`--quantization_recipe weight_only_int8` (int8 weights, fp32 activations) is the queued next experiment.** Int8 has 16× more values per weight, which should preserve fine-tune quality through MLIR folding while keeping the GPU-friendly graph. Tradeoff: bundle ~5–6 GB instead of ~2.84 GB. Cell 24 in the notebook is already updated for this run.
>
> **What this means for the recipe below:** finding #8 (GPU rejection) was the first half of the GPU story. The second half — finding #8a — is that getting the GPU to *accept* the graph wasn't the same as getting *quality* on GPU. Both findings are documented; the working recipe defaults to CPU.

## TL;DR

We wanted to run a LoRA-fine-tuned Gemma 4 E2B model on a Pixel 9 Pro through `flutter_gemma` / LiteRT-LM. None of the public tooling supports this end-to-end. Here's what actually works *for shipping*:

1. Train LoRA with Unsloth (any config — language + vision + MLP is fine).
2. Merge with `save_pretrained_merged` → clean HF checkpoint.
3. Export to `.tflite` via `litert-torch` with two required patches (vision exportable for Gemma 4 + `transformers` pooler static-slice).
4. **Pass `--experimental_lightweight_conversion`** for the shipping bundle — keeps the LoRA-merged scale × weight residuals as separate ops the int4 quantizer scales correctly. Quality is preserved at the cost of CPU-only execution (the GPU OpenCL delegate refuses the unfolded `MUL(const, const)` ops; LiteRT-LM's "fully delegated" assertion then fails engine init on GPU).
5. Skip `litert-torch`'s `package_model` step entirely.
6. Build the `.litertlm` bundle yourself, splicing the audio stack + sentinels + speculative drafter **from the official `litert-community/gemma-4-E2B-it-litert-lm` base bundle**, since our LoRA never touched them.
7. Use the official `llm_metadata.pb` bytes verbatim.
8. **Run on CPU backend** (`PreferredBackend.cpu` in flutter_gemma) until the int8 GPU experiment validates.

Result: `LiteRT-LM engine initialized successfully` on CPU (XNNPack) + our fine-tuned model generating tokens on-device with chat-quality intact and useful TTFT for short prompts.

---

## The stack (and why it's fragile)

| Layer | What we use | Why it hurts |
|---|---|---|
| Training | Unsloth + PEFT | Custom kernels, bnb-4bit packing, vision+language+MLP target modules |
| Merge | `model.save_pretrained_merged()` | Works, but output config carries quant hints litert-torch chokes on |
| Export | `litert-torch export_hf` | Gemma 4 vision exportable is stubbed; pooler uses boolean indexing JAX can't trace; `package_model` hits a Gemma 3 metadata builder that reads `None.size['height']` |
| Quantize | `ai_edge_quantizer` (int4 language, int8 vision) | Vision recipe hits a numpy broadcast bug on batch_matmul |
| Bundle | `ai_edge_litert.internal.litertlm_builder` | Enum missing `END_OF_VISION` / `MTP_DRAFTER`; dataclass fields drift between versions (`data_reader` → `data_writer`) |
| Runtime | LiteRT-LM via `flutter_gemma 0.13.5` | GPU delegate compatibility hinges on MLIR canonical folding — the lightweight conversion flag has to be off |

The root cause across all of this: Google's [`litert-community/gemma-4-E2B-it-litert-lm`](https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm) reference bundle was built with **internal tooling that isn't in the public `litert-torch`**. Their GitHub issue [#995 "Add Gemma-4 support with LoRA export"](https://github.com/google-ai-edge/litert-torch/issues/995) was closed "filed prematurely, will revisit later." So anyone going this route today is filling in missing pieces by hand.

---

## The key insight: splice from the base bundle

Google ships a working `.litertlm` for the base Gemma 4 E2B. That bundle has 12 sections. Our open-source export produces a 7-section bundle missing:

- `audio_encoder_hw` (94 MB)
- `audio_adapter` (9 MB)
- `end_of_audio` sentinel (7 KB)
- `end_of_vision` sentinel (7 KB)
- `mtp_drafter` (44 MB, speculative decoding)

**Our LoRA doesn't touch audio, doesn't touch sentinels, doesn't touch the drafter.** So we can extract those sections from the official bundle byte-for-byte and splice them into our bundle. The "stubs" aren't synthetic — they're Google's actual bytes.

This is the move that makes the public tooling viable for a fine-tuned Gemma 4.

---

## Hard-won findings

### 1. LLM metadata must be binary proto, not JSON

First attempts hand-rolled the `LlmMetadata` proto with guessed values (`start_token.token_str = "<bos>"`, stop tokens `[1, 107]`, `llm_model_type.gemma3.*`). Engine crashed on load.

Extracting the real proto from the official bundle showed:

```
start_token { token_ids { ids: 2 } }       # integer, not string
stop_tokens { token_ids { ids: 1 } }
stop_tokens { token_ids { ids: 50 } }
stop_tokens { token_ids { ids: 106 } }     # not 107
llm_model_type { }                          # EMPTY — no gemma3, no gemma4
jinja_prompt_template: "<huge Gemma 4 chat template>"
```

Lesson: don't guess. The 12 KB `llm_metadata.pb` from the official bundle works; bytes are in [`models/gemma4-e2b-base/llm_metadata.pb`](../models/gemma4-e2b-base/llm_metadata.pb).

### 2. Section order matters

The official bundle emits `prefill_decode` **last**, after vision and sentinels. Our first builds put it first. The runtime reads sections in index order and some checks depend on the order.

Final order (mirrors official):

```
[0]  LlmMetadataProto
[1]  HF_Tokenizer_Zlib
[2]  tf_lite_embedder
[3]  tf_lite_per_layer_embedder
[4]  tf_lite_audio_encoder_hw  (cpu)   ← spliced from base
[5]  tf_lite_audio_adapter     (cpu)   ← spliced from base
[6]  tf_lite_end_of_audio              ← spliced from base
[7]  tf_lite_vision_encoder
[8]  tf_lite_vision_adapter    (cpu)
[9]  tf_lite_end_of_vision             ← spliced from base
[10] tf_lite_prefill_decode
[11] tf_lite_mtp_drafter       (cpu)   ← spliced from base
```

### 3. The Python builder's enum is incomplete

`ai_edge_litert.internal.litertlm_builder.TfLiteModelType` has `END_OF_AUDIO` but **not** `END_OF_VISION`. It has nothing for `MTP_DRAFTER`. Can't emit those sections through the public API.

Workaround: bypass `add_tflite_model()` and append to `builder._sections` directly with a raw model_type string:

```python
def add_section(builder, tflite_path, model_type_str, backend_constraint=None):
    metadata = [Metadata(key="model_type", value=model_type_str, dtype=DType.STRING)]
    if backend_constraint:
        metadata.append(Metadata(key="backend_constraint", value=backend_constraint, dtype=DType.STRING))
    builder._sections.append(_SectionObject(metadata=metadata, data_type=..., data_writer=...))
```

### 4. `_SectionObject` fields drift between versions

Different `ai_edge_litert` releases use `data_reader`, `data_writer`, or `data`. Version shipped with Colab's current default uses `data_writer` (a callback taking a stream). Introspect at runtime:

```python
_SECTION_FIELDS = [f.name for f in dataclasses.fields(_SectionObject)]
if "data_writer" in _SECTION_FIELDS:
    kwargs["data_writer"] = lambda stream: shutil.copyfileobj(open(path, "rb"), stream)
elif "data_reader" in _SECTION_FIELDS:
    kwargs["data_reader"] = lambda: open(path, "rb").read()
elif "data" in _SECTION_FIELDS:
    kwargs["data"] = open(path, "rb").read()
```

### 5. Export-pipeline patches litert-torch requires for Gemma 4

litert-torch's Gemma 4 vision exportable is missing the actual forward pass and the `transformers` pooler layer uses boolean indexing JAX can't trace. Cell 20 of our notebook applies both patches at import time:

```python
# Patch 1: write a custom Gemma4VisionEncoder/Adapter using the Gemma 3n path
# Patch 2: replace `hidden_states[pooler_mask]` with a static slice `[:256]`
```

Full patch bodies are in [`notebooks/merge_lora.ipynb`](../notebooks/merge_lora.ipynb) cell 20.

### 6. Vision encoder quantization has an ai_edge_quantizer bug

The default `weight_only_wi8_afp32` recipe for vision encoder triggers a numpy broadcast error on `batch_matmul` ops in SigLIP. Pass empty recipe in `litert-torch export_hf`:

```
--vision_encoder_quantization_recipe ""
```

Note: this *does* still quantize on some runs (a timing-dependent race, we never fully isolated it), but at least the export completes. Resulting vision encoder is ~140 MB int8, matching the official.

### 7. The quantized output sits in a temp directory

`litert-torch`'s `package_model` step fails (its Gemma 3 metadata builder tries `image_processor.size['height']` and our processor's `size` is None). Before it fails, it moves unquantized `.tflite` files to the top-level output, but leaves `*_quantized.tflite` in the temp subdirectory. Our bundle builder promotes them:

```python
tmp_dirs = sorted(d for d in os.listdir(LITERT_OUTPUT_DIR) if d.startswith("tmp"))
if tmp_dirs:
    for f in os.listdir(tmp_dirs[-1]):
        if f.endswith(".tflite") or f == "tokenizer.json":
            shutil.copy2(...)
```

### 8. GPU backend rejection — diagnosed and resolved 2026-04-26

**The problem (history, ~2026-04-21):** LiteRT-LM engine init failed on GPU with:

```
INTERNAL: ERROR: [llm_litert_compiled_model_executor.cc:1955]
└ ERROR: [litert_compiled_model.h:836]
```

Verbose logcat (`adb shell setprop log.tag.tflite VERBOSE` etc.) revealed the real error:

```
E tflite: Following operations are not supported by GPU delegate:
E tflite: MUL: Expected 1 const input tensor(s), but node has 2 const input(s).
E tflite: 785 operations will run on the GPU, and the remaining 81 operations will run on the CPU.
E tflite: Hint fully delegated to single delegate is set, but the graph is not fully delegated.
```

The fine-tuned `prefill_decode.tflite` had 81 `MUL(const, const)` ops — residual scale × weight multiplications from the LoRA-merged weights — that the OpenCL delegate refuses (it requires `MUL` to have exactly one constant input). LiteRT-LM asserts *fully* delegated to a single backend, so partial CPU partitions caused engine init to fail.

**Root cause:** the `--experimental_lightweight_conversion` flag in `litert-torch export_hf` skips MLIR canonical folding passes. MLIR would normally fold those `MUL(const, const)` ops at export time — the lightweight flag suppresses that pass.

**The fix:** drop the flag. Confirmed 2026-04-26 on Pixel 9 Pro:

```
I/LiteRtLmEngine: Initializing LiteRT-LM engine with backend: GPU
I/tflite: Replacing 865 out of 865 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 0.
I/tflite: Replacing 1533 out of 1533 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 1.
```

Full delegation, single partition per subgraph, no CPU fallback. Generation runs on GPU.

**Tradeoffs of dropping the flag:**
- Cell 24 export takes ~25 min instead of ~16 min (full MLIR passes vs lightweight)
- Higher Colab RAM use during conversion (T4 still works)
- `prefill_decode` section grows from 818 MB (base) to 1162 MB (fine-tuned with folded constants materialized)

The flag was inherited from a litert-torch tutorial without testing it OFF. There was no documented reason to keep it; once tested, the hypothetical downside (export OOM/timeout) didn't materialize on T4.

**Failed alternative path (preserved for future readers):** post-export Python folding via `tflite.ModelT.Pack()` was attempted on 2026-04-26 before the flag-drop fix. Both candidate schema packages (`pip install tflite`, `tensorflow.lite.python.schema_py_generated`) had broken buffer round-trip on Colab — the second silently dropped 97-99% of buffer data, producing a 0.18 GB corrupt bundle. The upstream MLIR fix sidestepped this entirely.

### 8a. The GPU "fix" works structurally but regresses chat quality (2026-04-26)

After dropping the flag and confirming GPU full delegation, on-device chat quality dropped noticeably — the model produced flat/template-y replies, occasional language switching mid-sentence, and in one case a burst of training-data leakage ("PBoxLayout.selectAllProofing" + foreign-script tokens). Two A/B tests isolated the cause:

1. The *same* fine-tuned weights running through Ollama on Mac (GGUF path, no LiteRT export) → coherent, expected quality.
2. The *same* Flutter + Pixel + system prompt with the **lightweight-flag-ON CPU bundle** → coherent, expected quality.
3. The *same* Flutter + Pixel + system prompt with the **flag-OFF GPU bundle** → degraded.

So: not the fine-tune, not the device, not the prompt. The flag-OFF export pipeline is the regression for fine-tuned weights on int4 quantization. **The MLIR canonical folding pass and the int4 quantizer interact badly when LoRA-merged scale × weight residuals are present.** Roughly:

- **With the flag on (lightweight)**: original `scale` and `weight` survive as separate constants. Quantizer sees the original distribution → picks int4 scales appropriate for that distribution → runtime computes `scale × weight × activation` with reasonable precision.
- **With the flag off (full canonical)**: MLIR folds `scale × weight = product` at fp32 export time. Quantizer sees a *different* distribution (the products) → picks different int4 scales → runtime computes `product × activation`. The folded product distribution is the LoRA-modified one; int4's 16 values per weight don't have enough headroom to represent it without precision drift compounding across 2B params and many layers.

This is genuinely subtle: the fold is mathematically equivalent at fp32 but not at int4. The "experimental" in the flag name probably reflects this exact gotcha.

**The next experiment (cell 24 in the notebook is already updated to run it):**

```bash
litert-torch export_hf <merged> <out> \
    --externalize_embedder \
    --quantization_recipe weight_only_int8 \   # was: dynamic_wi4_afp32
    --vision_encoder_quantization_recipe "" \
    --task image_text_to_text
# (no --experimental_lightweight_conversion — keep the GPU-friendly folded graph)
```

Hypothesis: int8 has 16× more values per weight, giving enough headroom for the folded LoRA distribution to quantize cleanly. Bundle grows from ~2.84 GB to ~5–6 GB. If quality is preserved, GPU is unlocked for fine-tuned bundles. If not → the int4 + folding interaction is unfixable in the public toolchain and we ship CPU.

**Until that experiment runs, ship CPU.** The fine-tuned model on Pixel 9 Pro CPU is functional and useful for chat-length inputs.

---

## Final recipe

### Training (any standard LoRA config works)

```python
from unsloth import FastVisionModel

model, processor = FastVisionModel.from_pretrained(
    "unsloth/gemma-4-E2B-it",
    load_in_4bit=True,
)
model = FastVisionModel.get_peft_model(
    model,
    finetune_vision_layers=True,
    finetune_language_layers=True,
    finetune_attention_modules=True,
    finetune_mlp_modules=True,
    r=32,
    lora_alpha=32,
)
# ... train on your task ...
model.save_pretrained_merged("/content/merged", processor.tokenizer)
```

Key: `save_pretrained_merged` (not `merge_and_unload` + `save_pretrained` — the latter keeps bnb-4bit packing).

### Export

Restart the runtime (Unsloth pins incompatible torch), install:

```bash
pip install torch==2.11.0 transformers==5.5.4 tensorflow==2.21.0 safetensors==0.7.0 "protobuf>=7.34,<8"
pip install "litert-torch @ git+https://github.com/google-ai-edge/litert-torch.git@main"
```

Apply patches (full code in notebook cell 20): Gemma 4 vision exportable + `transformers` pooler static slice.

Strip `quantization_config` from the merged model's `config.json`.

```bash
litert-torch export_hf /path/to/merged /content/export \
    --externalize_embedder \
    --experimental_lightweight_conversion \
    --quantization_recipe dynamic_wi4_afp32 \
    --vision_encoder_quantization_recipe "" \
    --task image_text_to_text
```

**Pass `--experimental_lightweight_conversion`** for the shipping bundle — this is the CPU path, and it preserves quality on int4 (see finding #8a). For GPU experiments (int8 or otherwise), drop the flag — but expect to revalidate quality before shipping.

The final `Package model` step will fail with `TypeError: 'NoneType' object is not subscriptable`. That's fine — we don't use it.

### Bundle

See [`notebooks/merge_lora.ipynb`](../notebooks/merge_lora.ipynb) cell 26 (cell 25 now holds a disabled post-export folding workaround that's no longer needed since the flag-drop fix). The core structure:

```python
# 1. Promote quantized tflites + tokenizer.json from the temp dir
# 2. Splice in 5 sections from the official base bundle (audio + sentinels + drafter)
# 3. Bundle in official order with correct metadata bytes
```

Extract the base sections once (locally) from the official 2.58 GB bundle:

```bash
python notebooks/extract_tflite.py gemma-4-E2B-it.litertlm 4 audio_encoder_hw.tflite
python notebooks/extract_tflite.py gemma-4-E2B-it.litertlm 5 audio_adapter.tflite
python notebooks/extract_tflite.py gemma-4-E2B-it.litertlm 6 end_of_audio.tflite
python notebooks/extract_tflite.py gemma-4-E2B-it.litertlm 9 end_of_vision.tflite
python notebooks/extract_tflite.py gemma-4-E2B-it.litertlm 11 mtp_drafter.tflite
```

### Deploy

```dart
// flutter/lib/services/gemma_service.dart
_model = await FlutterGemma.getActiveModel(
  maxTokens: 2048,
  preferredBackend: PreferredBackend.cpu,  // until int8 GPU experiment validates
);
```

Push via `adb`:

```bash
adb push model.litertlm /data/local/tmp/model.litertlm
adb shell "run-as com.your.app cp /data/local/tmp/model.litertlm app_flutter/model.litertlm"
```

(Requires a debuggable build. Release APKs block `run-as`.)

---

### 9. Tokenizer section must be `SP_Tokenizer` spliced from base — never `add_hf_tokenizer`

Discovered 2026-05-15 after six fine-tune bundles (E2B wi8 + wi4 variants) all shipped a broken tokenizer section that produced token-distribution salad on-device — identical pathology across every quantization recipe, the giveaway that the bug is upstream of quantization.

The merge notebook's `build_custom_bundle` was calling `builder.add_hf_tokenizer(tokenizer.json)` against the HF `tokenizer.json` saved by Unsloth's `save_pretrained_merged`. That writes an `HF_Tokenizer_Zlib` section (zlib-wrapped HF fast tokenizer). Base Gemma 4 ships an `SP_Tokenizer` section (SentencePiece, 4.7 MB on E2B). The two encode the same vocabulary but produce subtly different ID sequences for the same input — whitespace handling, special-token boundaries, and merge rules diverge. The LoRA-merged `prefill_decode` was trained against the base SP vocabulary, so feeding it HF-flavored IDs at runtime yields wrong vocab IDs → garbage logits.

Two sibling scripts already documented this and dodged it:

- `scripts/rebuild_care_bundle.py:195` — *"SP tokenizer from base — write directly into builder._sections since add_hf_tokenizer would zlib-wrap it as HF, which is wrong."*
- `scripts/splice_lora_into_base.py:260` — *"convenience methods … re-frame and re-compress … parser panics (verified 2026-05-12 with HF_Tokenizer_Zlib)."*

The merge notebook diverged from the proven pattern when it was first written.

**Fix (cell 26, 2026-05-15):** add `"SP_Tokenizer": "sp_tokenizer.bin"` to `_WANTED`; resolve it in `extract_base_sections` by `dtype_name` (no `model_type` kv on tokenizer sections); splice raw bytes into `builder._sections` with `data_type=schema.AnySectionDataType.SP_Tokenizer`. Same pattern already used for `LlmMetadataProto`. Drop the `add_hf_tokenizer` call.

**Salvage path for already-exported bundles:** `scripts/splice_lora_into_base.py --from-base SP_Tokenizer tf_lite_embedder tf_lite_per_layer_embedder` produces a corrected bundle by swapping those three sections from base — no Colab re-export needed. ~1 minute per bundle.

**Validation gate:** `python notebooks/inspect_litertlm.py <bundle> | head -8` must show `[1] SP_Tokenizer (4.7 MB)` before considering a bundle ready. If it says `HF_Tokenizer_Zlib`, the bundle is broken.

### 10. Base uses a custom mixed INT2 / INT4 / INT8 recipe — not matchable via canned recipes

Reverse-engineered the official base bundle's `tf_lite_prefill_decode` byte-level on 2026-05-15. Composition:

| dtype | weight bytes | role |
|---|---|---|
| INT2 | 383.8 MB | `decode_softmax` (the materialized LM head, [262144, 1536]) |
| INT4 | 351.5 MB | transformer matmul weights |
| INT8 | 41.3 MB | small weights (norms, biases) |
| FP32 | 1.1 MB | residual constants |

No canned `ai_edge_quantizer.recipe` function produces this mix — all the public recipes are uniform single-bit-width (wi8 / wi4 / static_wi8_ai8 / etc.). The recipe DSL itself supports per-pattern bit-widths, but Google's exact mix likely required calibration data we don't have.

Also: **our litert-torch export keeps Gemma 4's tied embeddings** (the LM head is computed at runtime via the embedder section, which we already splice from base verbatim). Base's converter unfolds tied embeddings into a separate materialized `decode_softmax` to enable independent INT2 quantization. That trick doesn't apply to our trace as-is.

Full byte-level breakdown, side-by-side comparison of base vs our `wi4`/`wi8` exports, and the actionable plan are in [`docs/litertlm-bundle-quantization-2026-05-15.md`](litertlm-bundle-quantization-2026-05-15.md).

## Paths we considered but didn't need

The recipe above is what works. For completeness — and to spare anyone hitting the same dead-ends:

- **Post-export Python folding (cell 25 in the notebook).** Tried before the upstream MLIR fix was found. Both candidate schema packages had broken buffer round-trip on Colab: `pip install tflite` doesn't expose `ModelT` at top level, and `tensorflow.lite.python.schema_py_generated` silently dropped 97-99% of `buffer<uint8>` payloads on `Pack()`. Cell 25 stays in the notebook as a disabled record (`FOLD_MUL_CONST = False`).
- **Runtime LoRA on top of Google's official base bundle.** The "ship just the LoRA as a `.bin`, leave the base bundle untouched" approach. Architecturally elegant for adapter hot-swap and smaller artifacts, but the conversion path from HF LoRA → LiteRT-LM runtime `.bin` for **Gemma 4** isn't publicly documented (only Gemma 2B has been demonstrated). Deferred — may revisit once Google publishes a Gemma 4 converter.
- **MediaPipe `.task` format pivot.** Gemma 4 isn't on MediaPipe LLM Inference's supported list (only Gemma-3, Gemma-3n, Gemma-2, Phi-2 as of 2026-04-26).
- **`weight_only_int8` recipe swap (Gemini's suggestion).** Would have eliminated dynamic activation-scaling ops but doubled bundle size to ~5-6 GB. The lightweight-flag drop made it unnecessary.
- **Flatbuffer graph surgery.** Last-resort plan to hand-rewrite individual rejected ops in the `.tflite`. Only viable for a *single* localized op — the original 81 MULs were a recipe-level pattern, not localized, so this never had a real shot.
- **`google/gemma-4-E2B-it` instead of `unsloth/`.** Unsloth mirrors Google's bf16 weights byte-for-byte; switching the source repo doesn't change anything export-side.

## Open questions we didn't answer

- **Why does `end_of_vision` + `mtp_drafter` splicing work at all?** The runtime accepts arbitrary `model_type` strings in `model_type` metadata even if the builder enum doesn't know them. Is this guaranteed?
- **Speculative decoding acceptance rate** with the base drafter + fine-tuned main model is unknown — probably lower than if we'd trained a matching drafter, but haven't benchmarked.
- **On-device GPU latency** — not yet benchmarked on the new GPU-working bundle. Per Google's published numbers, base Gemma 4 E2B hits 0.3 s TTFT and 52 t/s decode on Snapdragon 8 Gen 3. We expect similar order of magnitude on Pixel 9 Pro Tensor G4.

---

## Credits and sources

- Google's [`litert-community/gemma-4-E2B-it-litert-lm`](https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm) — the reference bundle we leaned on.
- [`google-ai-edge/litert-torch`](https://github.com/google-ai-edge/litert-torch) — the public export path (incomplete for Gemma 4 LoRA, patched into usability in our notebook).
- [`google-ai-edge/LiteRT-LM`](https://github.com/google-ai-edge/LiteRT-LM) — the runtime. Reading the public C++ for `llm_litert_compiled_model_executor_factory.cc` is what finally let us reason about the Dynamic/Static executor split.
- [`DenisovAV/flutter_gemma`](https://github.com/DenisovAV/flutter_gemma) — the Flutter wrapper that actually consumes the bundle.
- [Unsloth](https://github.com/unslothai/unsloth) — training + merge path.

