# LiteRT Export Attempts Log

Running log of every attempt to get our fine-tuned Gemma 4 E2B model running on-device via flutter_gemma / LiteRT-LM. Update this file **before** starting a new attempt so we stop going in circles.

## Goal

Export the fine-tuned Gemma 4 E2B model (LoRA merged via Unsloth) to a `.litertlm` bundle that loads and runs inference on a Pixel 9 Pro through flutter_gemma 0.13.5.

## Confirmed facts (don't re-litigate)

- **Runtime LoRA is attention-only** (`q_proj`, `v_proj`, `k_proj`, `o_proj`). Vision-tower, MLP, and embedding LoRAs cannot be hot-swapped — they must be merged into base before export. Confirmed 2026-04-19 against Google AI Edge docs ([LLM Inference guide for Android](https://ai.google.dev/edge/mediapipe/solutions/genai/llm_inference/android)).
- Pixel 9 Pro + flutter_gemma 0.13.5 + LiteRT-LM run Gemma 4 E2B correctly when given the official `litert-community/gemma-4-E2B-it-litert-lm` bundle (validated 2026-04-19).
- The official bundle contains 12 sections: `LlmMetadataProto`, `SP_Tokenizer`, 8 `TFLiteModel` sections, and **2 sentinels** (`end_of_audio`, `end_of_vision`).
- The Python `ai_edge_litert.internal.litertlm_builder.TfLiteModelType` enum has **only `END_OF_AUDIO`**, no `END_OF_VISION`. The open-source builder physically can't emit the end-of-vision sentinel.
- `litert-torch`'s `package_model` also does not emit sentinels.
- Official base bundle: 2.58 GB. Our fine-tuned export: 3.26 GB (700 MB oversized — quantization not fully applied to vision_encoder/embedder).
- The official `llm_metadata.pb` has `llm_model_type { }` **empty** (no gemma3/gemma4 hint), stop_tokens `[1, 50, 106]`, start_token `2`.
- The LoRA is trained with Unsloth `FastVisionModel.get_peft_model` with `finetune_vision_layers=True, finetune_language_layers=True, finetune_attention_modules=True, finetune_mlp_modules=True, r=32`.
- Device model dir: `/data/data/com.zekra.zekra/app_flutter/model.litertlm`. Requires **debug APK** (`run-as`) to write, release APK blocks it.

## Reference files

- `models/gemma4-e2b-base/gemma-4-E2B-it.litertlm` — official base bundle (2.58 GB, gitignored)
- `models/gemma4-e2b-base/llm_metadata.pb` — extracted official LLM metadata (12 KB, commit in repo)
- `notebooks/inspect_litertlm.py` — parses any `.litertlm`, dumps sections, decodes metadata, optionally saves raw metadata bytes
- `notebooks/merge_lora.ipynb` — the merge + export notebook (changes iterate here)

## Open questions

1. Is the fine-tune **itself** broken, or is the export broken? Haven't tested inference on the merged HF model post-`save_pretrained_merged` yet.
2. Why is our `vision_encoder.tflite` 3× larger than the official (672 MB vs 219 MB) — is `--quantization_recipe dynamic_wi4_afp32` not reaching it?
3. Does the runtime actually require `end_of_vision` / `end_of_audio` sentinels, or does it tolerate missing ones (warnings observed suggest tolerance, but we haven't isolated this)?

---

## Iteration log

Format: date (local), commit SHA, what changed, bundle outcome, lesson.

### 2026-04-16 — notebook scaffolded
- Commit: `93cb931`
- Initial notebook for merging the LoRA into base via Unsloth `FastVisionModel.from_pretrained` + `model.merge_and_unload()`.
- Outcome: saved model in bnb packed format — unusable downstream.
- Fix: switch to Unsloth `save_pretrained_merged` (properly dequantizes 4-bit → fp16).

### 2026-04-18 11:09 — `da2637a` — first export attempt
- litert-torch `export_hf` command added.
- Outcome: failed during export.
- Reason: `quantization_config` field in `config.json` from Unsloth tripped up litert-torch.
- Fix: strip `quantization_config` from `config.json` before export (still in cell 20).

### 2026-04-18 11:38 — `2ad4dbd` — unquantized export attempt
- Removed `--quantization_recipe` to rule out quantization as the failure.
- Outcome: OOM / slow on Colab free tier.

### 2026-04-18 12:08 — `23654c0` — reduce RAM
- Tried smaller batch / different flags.
- Outcome: still RAM-limited.

### 2026-04-18 13:14 — `f5d641a` — quantized version (int4 weights)
- Added `--quantization_recipe dynamic_wi4_afp32`.
- Outcome: export progressed further but failed at vision tower.

### 2026-04-18 14:43 — `c8c30a1` — patch litert-torch with Gemma 3 vision
- Because `litert-torch/model_ext/gemma4/vision_exportable.py` was broken, wrote a custom `vision_exportable.py` subclassing Gemma 3n's path and registered it in `exportables.py` (still in cell 20 as PATCH 1).
- Outcome: vision export continued past previous failure.

### 2026-04-18 15:43–16:28 — `02a5a8e`, `0c735fc` — fix vision_tower attribute path and `pixel_position_ids`
- Adjusted patched `forward()` to match Gemma 4 VLM structure (`model.model.vision_tower(pixel_values, pixel_position_ids)`).
- Outcome: vision encoder traced cleanly.

### 2026-04-18 18:24–18:28 — `3707089`, `8ab6517` — vision sizing + dry-run validation
- Hardcoded 224×224 PIL image for tracing; added a pre-export validation cell.
- Outcome: traces pass validation.

### 2026-04-18 19:26–19:35 — `6ac870b`, `e8f53d3` — image processor patch + int4 quantization
- Fixed image processor call signature; committed int4 quantization as the default.
- Outcome: export runs end-to-end and produces .tflite files.

### 2026-04-18 21:40 — `6c048ec` — consolidated patches + pooler `[:256]` fix
- Pooler boolean indexing in transformers.models.gemma4 isn't JAX-traceable. Patched to static slice `[:256]` (still in cell 20 as PATCH 2).
- Outcome: traces pass cleanly with quantization enabled.

### 2026-04-18 23:18 — `c02dd0d` — custom bundle builder with sentinel stubs
- Wrote manual `LitertLmFileBuilder` path; tried adding `END_OF_VISION` + `END_OF_AUDIO` as empty-string `add_tflite_model` calls.
- Outcome: `END_OF_VISION` doesn't exist in the Python enum → fell through to `try/except` and got skipped. `END_OF_AUDIO` rejected empty-path arguments.
- Lesson: **the Python builder cannot emit sentinels**. Moved on without them.

### 2026-04-19 00:23 — `00d885f` — clean up + consolidate 5 Phase 2 cells
- Rewrote notebook into clean 5-cell Phase 2 pipeline.

### 2026-04-19 12:26 — `c707671` — add LLM metadata bundle cell
- Hand-rolled `llm_metadata_pb2.LlmMetadata()` with guessed values:
  `start_token.token_str = "<bos>"`, stop_tokens `[1, 107]`, `llm_model_type.gemma3.*` fields, `sampler_params` set, `max_num_tokens = 2048`.
- Bundle: 3.26 GB, includes prefill_decode, embedder, per_layer_embedder, vision_encoder. **No sentinels, no audio stack, no mtp_drafter, no vision_adapter (didn't export).**
- Outcome on device: **Data Abort Exception 0x24 → app crashed during load.** (observed 2026-04-19 in `adb logcat`)
- Lesson: either the metadata values are wrong, the missing sentinels are fatal, or the tflite weights themselves are corrupt.

### 2026-04-19 13:52 — master merged from feat branch
- Merged Flutter code (gemma_service with `fromFile(modelPath)`) to master.

### 2026-04-19 14:00 — **validation run with official base bundle**
- Bypassed our export entirely. Pushed official `gemma-4-E2B-it.litertlm` (2.58 GB) to the Pixel 9 Pro via `run-as`.
- Outcome: **loads and runs inference successfully.** `LiteRT-LM engine initialized successfully` / `GemmaService: Model loaded successfully`. Chat works (Gemma 4 thinking mode makes output verbose, but generation works).
- Warnings observed (non-fatal): `TF_LITE_PREFILL_DECODE not found for backend constraints. Skipping.`, `TF_LITE_VISION_ENCODER not found for backend constraints. Skipping.`, `OpenCL sampler not available, falling back to statically linked C API`.
- Lesson: device path is confirmed; the blocker is 100% in our fine-tune → merge → export → bundle chain.

### 2026-04-19 14:30 — wrote inspect_litertlm.py and extracted official metadata
- Parsed the official bundle. Corrected our metadata assumptions:
  - `start_token.token_ids.ids = [2]` (integer, not `token_str = "<bos>"`)
  - stop_tokens = `[1, 50, 106]` (not `[1, 107]`)
  - `llm_model_type { }` is **empty** (no `gemma3` or any architecture hint)
  - Contains a huge `jinja_prompt_template` we weren't emitting
  - `max_num_tokens` and `sampler_params` **not set** in official
- Saved 12 KB binary protobuf to `models/gemma4-e2b-base/llm_metadata.pb` for byte-for-byte reuse.
- Rewrote cell 22 to include this file directly instead of hand-constructing the proto.
- **Not yet tested on device.**

### 2026-04-21 — CPU backend loads spliced bundle end-to-end
- Flipped `preferredBackend` to `PreferredBackend.cpu` in [flutter/lib/services/gemma_service.dart](../flutter/lib/services/gemma_service.dart). Fine-tuned bundle initializes and generates tokens on the Pixel 9 Pro. The full structural fixes (official `llm_metadata.pb`, section splicing for audio/sentinels/mtp_drafter, correct section order, `data_writer` kwarg for `_SectionObject`) stand — they were necessary, just not sufficient for GPU.
- GPU still fails. Ran with verbose `LiteRtLmEngine`/`MlDrift`/`tflite` log tags (`adb shell setprop log.tag.tflite VERBOSE` etc.) and captured the precise failure:
  ```
  E tflite: Following operations are not supported by GPU delegate:
  E tflite: MUL: Expected 1 const input tensor(s), but node has 2 const input(s).
  E tflite: 785 operations will run on the GPU, and the remaining 81 operations will run on the CPU.
  I tflite: Replacing 785 out of 866 node(s) with delegate (LITERT_CL) node, yielding 2 partitions for subgraph 0.
  E tflite: Hint fully delegated to single delegate is set, but the graph is not fully delegated.
  E LiteRtLmEngine: INTERNAL: ERROR: [third_party/odml/litert_lm/runtime/executor/llm_litert_compiled_model_executor.cc:1955]
  ```
- Root cause: our exported `prefill_decode.tflite` contains 81 `MUL(const, const)` ops. The OpenCL delegate requires MUL to have exactly one constant input (weight × activation). `--experimental_lightweight_conversion` skips MLIR folding passes, so residual scale×weight multiplications from the LoRA-merged weights survive as unfolded MUL ops. LiteRT-LM asserts *fully* delegated — CPU partitions are not tolerated — so init fails.

---

## Next attempt (pre-register hypothesis here before running)

### Attempt N+2: post-export constant folding to unblock GPU delegation
- Hypothesis: folding all `MUL(const, const)` ops into a single pre-computed constant eliminates the 81 unsupported ops, restoring full GPU delegation and fixing the `llm_litert_compiled_model_executor.cc:1955` INTERNAL error.
- Change: new cell 25 in [notebooks/merge_lora.ipynb](../notebooks/merge_lora.ipynb) runs after the litert-torch export and before the bundle step. For every `.tflite` in `LITERT_OUTPUT_DIR`:
  1. Parse via `tflite.ModelT` (object API, mutable).
  2. For every `MUL` op whose both input tensors are non-empty constants and unquantized, compute `np.multiply`, write into the output tensor's buffer, set the output tensor's shape to the broadcasted result, remove the op.
  3. Re-serialize with flatbuffers.
- Success criterion: device logcat shows `Replacing 866 out of 866 node(s)` (or close), no `MUL: Expected 1 const input` line, engine init completes on GPU. If still partial, capture any new unsupported-op names — the same recipe extends to other foldable patterns.
- Risk: folding that breaks quantized tensors would corrupt weights. Pass explicitly skips tensors with any `scale`/`zero_point` in `quantization`.
- If fails: inspect the *new* unsupported ops in logcat; they'll hint at what other pass the lightweight conversion skipped.

### Attempt N+1 (deferred): diagnostic — does the merged model itself produce correct output?
- Goal: isolate whether the breakage is in fine-tuning/merge or in export.
- Change: in the notebook, after `save_pretrained_merged`, reload and run `model.generate()` on 5–10 face-pair val records (use the evaluation cell from the fine-tune notebook).
- Success criterion: ≥80% correct yes/no on easy pairs.
- If success → fine-tune is fine, continue to Attempt N+2 (export). If failure → Unsloth merge is corrupting weights; need to switch to standard PEFT or debug the merge.
