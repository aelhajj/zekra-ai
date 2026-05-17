# How I Got a Fine-Tuned Gemma 4 Working on Android

*Reverse-engineering the LiteRT export pipeline, one failure at a time.*

---

Local LLMs are having a moment. Quantized models running on laptops and phones, tutorials and demos every week, people boasting about the privacy story and the zero-API costs. The Kaggle Gemma 4 Good Hackathon is built around exactly this momentum: get Gemma 4 into developers' hands, deploy it locally, build things that don't depend on a cloud API. Gemma 4 itself sits right in the middle of the push: multimodal, edge-sized (E2B and E4B), shipping with an official quantized bundle that loads on Android out of the box.

With such small models, and Google advising fine-tuning for tool usage, it seemed the next logical step was to do just that. And that's where the gap is: right now, for Gemma 4, producing a `.litertlm` bundle that actually loads on the device isn't a documented workflow yet.

I ran into that gap building [Zekra](https://github.com/aelhajj/zekra-ai), an Alzheimer's memory-care app for the hackathon. Everything has to run on the phone - no cloud, no API, no patient data leaving the device. When I hit the wall, I honestly didn't understand: given how loudly the ecosystem is celebrating local Gemma 4, I'd assumed someone would have already worked this out. They hadn't. The open issues on `litert-torch` and `litert-community`, including Hugging Face threads, show that everyone is stuck at the same point. With the model being so recent, it makes sense that the runtime documentation isn't there yet.

What follows is the six failures I ran into, what each cost to fix, and the bits I had to reverse-engineer from the open-source runtime to get there.

---

## The starting assumption

For previous Gemma models, the fine-tune-to-device pipeline was documented and reasonably well-trodden:

1. Fine-tune with LoRA (low-rank adapter weights trained on top of a frozen base - Unsloth, PEFT, your choice).
2. Merge the LoRA adapter into the base weights.
3. Run through `litert-torch` to produce a `.litertlm` bundle.
4. Load the bundle with `flutter_gemma`, or LiteRT-LM directly.

Gemma 4 doesn't have an equivalent yet. The runtime, the export tooling, and the docs are all still catching up to the model. I started by following the previous model's recipe, assuming it would transfer. It mostly didn't. Here are the six places it broke, in order.

---

## Failure 1: QLoRA writes packed weights silently

My first export came out a quarter of the expected size and produced noise at inference time.

I started by following the documentation for the previous Gemma 3n. The documented merge step was `merge_and_unload()` then `save_pretrained()`. Output looked normal: shapes, file sizes, the converter accepted it without complaint. But the weights were still in their packed 4-bit form. Unsloth had merged the LoRA mathematically; `save_pretrained` never expanded them back to fp16. The converter read those compact bytes as if they were full fp16 weights, which is how I ended up with a technically valid, semantically nonsense bundle.

One method call fixes it:

```python
model.save_pretrained_merged(output_dir, tokenizer)
```

`save_pretrained_merged` dequantizes back to fp16 before writing. `save_pretrained` doesn't, and there's no warning - the old recipe runs cleanly on Gemma 4, it just produces a broken artifact. That was the first indication that the previous model's docs weren't going to be a reliable baseline.

---

## Failure 2 - `litert-torch`'s Gemma 4 vision exportable is a stub

Zekra's first fine-tune was a vision+text model - take a photo of someone, get back who they are and the family memories logged about them. The multimodal pipeline mattered.

Conversion failed before it even started, with an `ImportError` deep in `litert-torch` internals. When the exporter sees a Gemma 4 checkpoint, it tries to trace both the language tower and the vision tower (a SigLIP encoder bolted on the front). The file responsible for the vision side, `litert_torch/model_ext/gemma4/vision_exportable.py`, is a stub - it raises `NotImplementedError` at import time, not when called.

I wrote the missing exportable myself, borrowing from the working Gemma 3n path. A second patch is also needed: the Gemma 4 pooler in `transformers` does something the export tracer can't follow, so I replaced it with a simpler version. With both in place, the vision+text bundle exported cleanly and ran on the device.

Later I redesigned the photo flow - ArcFace embeddings handle who's-in-the-photo, the LoRA only does dialogue. The model became text-only, so on re-export the obvious move was to switch to `--task text_generation` and drop both patches. Export ran clean. Bundle segfaulted on the device, deep inside `embedding_lookup::EvalHybrid`. Turns out `vision_exportable.py` imports at module-load time regardless of `--task`, so the broken stub still gets evaluated even when vision is never traced. Both patches stay, even for text-only exports.

---

## Failure 3 - sections you have to splice from base

Once the patches were in place, bundles reached the device - then crashed on load with a `Data Abort` exception about 200 ms in. Two distinct problems, same shape: parts of a `.litertlm` can't be correctly produced by the public export tooling, and the runtime fails opaquely when they're wrong.

**Missing section types.** A `.litertlm` has a fixed twelve-section layout. Three sections - the two sentinels (`end_of_audio`, `end_of_vision`) and the speculative drafter (`mtp_drafter`) - can't be written through the public API. The builder's allowed-types list doesn't include them. Workaround: bypass the enum and append raw `_SectionObject` entries directly:

```python
builder._sections.append(_SectionObject(
    model_type="tf_lite_end_of_vision",
    data_type=schema.AnySectionDataType.TfLiteModel,
    ...
))
```

The runtime parses the model-type string at load time. The enum only constrains the writer.

**Bad auto-generated metadata.** Every bundle carries an `LlmMetadata` proto in section [0] - special tokens, stop tokens, model type, the Jinja chat template. `litert-torch` writes one automatically, and for Gemma 4 the values it picks don't match what the on-device runtime expects:

```
auto-generated:                       official base:
start_token.token_str = "<bos>"       start_token.token_ids.ids = [2]
stop_tokens = [1, 107]                stop_tokens = [1, 50, 106]
llm_model_type: gemma3.*              llm_model_type { }   # empty
```

Plus a 12 KB Jinja chat template that the auto-generated version doesn't carry at all.

For both problems, the fix is to splice the relevant sections byte-for-byte from Google's base bundle - the LoRA never touches them anyway. The latest `litert-torch` exposes `--litert_lm_llm_metadata_override` to handle the metadata splice at export time, which saves a post-processing step.

The general rule is: don't trust the exporter for anything outside the LoRA-trained sections. Take base's bytes.

---

## Failure 4 - chasing the wrong theory broke GPU acceleration

With the metadata and section issues fixed, bundles loaded and ran on CPU - around 14 s TTFT through XNNPACK. The GPU delegate refused to initialize.

Verbose `adb logcat`:

```
E tflite: MUL: Expected 1 const input tensor(s), but node has 2 const input(s).
I tflite: Replacing 785/866 nodes (LITERT_CL); 2 partitions for subgraph 0.
E LiteRtLmEngine: INTERNAL: ERROR [llm_litert_compiled_model_executor.cc:1955]
```

81 multiplications where both inputs were constants. The GPU delegate only accepts one constant per multiply. LiteRT-LM refuses to initialize if any partition falls back to CPU - delegation is all or nothing.

Those unfolded multiplies came from LoRA-merge math (`scale × weight` everywhere in the graph). Normally the export compiler folds them. Mine wasn't, and the reason was a flag I'd added on a theory that turned out to be wrong.

My exports were coming out noticeably larger than Google's base bundle. Same architecture, similar quantization. I hypothesized that `--experimental_lightweight_conversion` might be what made Google's smaller - the name fit, and after I added it my bundles did shrink. What that flag actually skips is MLIR canonical folding, which is exactly the pass that would have collapsed those residual `scale × weight` constants. My bundles came out smaller because the constants stayed unfolded, not because the export was doing anything smarter.

I burned a day trying to fold the MULs post-export. The TensorFlow schema package I had to work with was older than the one Gemma 4's bundles use, so on every round-trip 97% of the tensor data got silently dropped.

The real fix took thirty seconds: remove the flag.

```bash
litert-torch export_hf <merged> <out> \
  --externalize_embedder \
  --quantization_recipe dynamic_wi8_afp32 \
  --vision_encoder_quantization_recipe "" \
  --task image_text_to_text
# NO --experimental_lightweight_conversion
```

MLIR ran its full passes, the MULs collapsed, every node delegated. I had read the flag documentation before using it - the problem was that I'd reasoned from the output (smaller bundle) without checking whether the mechanism was actually what I thought it was.

---

## Failure 5 - the tokenizer that loved picnic baskets 🧺

With GPU acceleration restored, the next bundle loaded and started generating something coherent-looking. Then 🧺. Then another 🧺. Pretty soon it was just a stream of `🧺 🧺 🧺 🧺`. The model had latched onto picnic baskets and nothing else.

The merge step writes a HuggingFace `tokenizer.json`, so I'd dropped that into the bundle. But Google's base bundle uses SentencePiece, stored in an `SP_Tokenizer` section. The two tokenizers produce different token IDs for the same string - they handle whitespace, normalizers, and merge rules differently - and the model was trained against the SentencePiece IDs. Feed it HuggingFace IDs and the logits come out as nonsense.

Splice `SP_Tokenizer` verbatim from base. This bug is upstream of quantization, so it looks identical across every recipe. If your bundle outputs garbage, check section [1] first - it should read `SP_Tokenizer`, not `HF_Tokenizer_Zlib`.

---

## Failure 6 - matching Google's quantization recipe

Tokenizer fixed, the bundles ran on the device. Then I had to pick a quantization recipe.

I tried several. Most produced bundles that either failed to load reliably or didn't preserve the LoRA's persona - the model would identify itself as "Gemma4" when asked. Rather than burn another week sweeping recipes, I did the simpler thing: inspected Google's published base bundle, read off the exact quantization recipe it was built with, and matched it. `dynamic_wi8_afp32` worked.

The cost is bundle size: the wi8 `prefill_decode` is larger than the int4 variants, so the total bundle lands around 3-4 GB on E2B. Comfortable on a Pixel 9 Pro, tight on a 6 GB device. When the runtime's expectations are unclear and the base bundle is open, just read what's in it.

---

## What ships

After the six failures, the working combination fits in five lines:

- **Base:** Gemma 4 E2B, verified on a Pixel 9 Pro (16 GB RAM). E4B exports cleanly on A100 High-RAM (vs A100 standard for E2B); I haven't re-tested it on-device since the `SP_Tokenizer` and `image_text_to_text` fixes landed.
- **Recipe:** `dynamic_wi8_afp32`.
- **Task:** `--task image_text_to_text`, even for a text-only LoRA.
- **Bundle:** the quantized `prefill_decode` plus everything else (tokenizer, embedders, vision, audio, sentinels, drafter) spliced byte-for-byte from Google's base `.litertlm`.
- **Result:** ~3-4 GB. GPU full delegation. Persona intact.

---

## Runtime LoRA: the initial plan

My first plan was runtime LoRA - ship the base bundle once and hot-swap adapters at load time, around 30 MB per persona instead of 3 GB per merged bundle. This works on Gemma 2 today, so I asked Claude Opus to check whether the Gemma 4 equivalent was viable. Within ten minutes the answer was clear: the LiteRT-LM C++ runtime has full LoRA support (`lora.cc`, `lora_manager.cc`, the whole machinery) and the Python exporter generates the right tensor names - but Google's published `gemma-4-E4B-it.litertlm` was exported without LoRA placeholder inputs. All four `prefill_decode` signatures take exactly 53 inputs, and none of them are `lora_atten_*`. The runtime can hot-swap, but the published base graph has nowhere to attach. Unblocking that is a multi-day project: patch the exporter to emit LoRA placeholders, re-export Google's base, then plumb a `loraPath` through `flutter_gemma`. Given the deadline and that the merged bundle worked, merging was the right call.

---

## A side note: it also runs on Mac

The same `.litertlm` bundle that loads on a Pixel also loads on macOS through the latest `flutter_gemma` release, which turned out to be unexpectedly useful for *building* the fine-tune.

It's not the most ergonomic way to run a local model - Ollama is faster to set up and more efficient at inference than spinning up a full Flutter app. We tried running the model through HuggingFace Transformers first, but it generates tool calls in OpenAI format, which is different from the native Gemma 4 wire format (`<|tool_call>...<tool_call|>`) that LiteRT produces. SFT data collected against the wrong format would be teaching the model to fix problems it doesn't actually have. Running the exact same bundle through the exact same runtime was the only way to make sure the failure modes we captured were real.

---

## Closing thoughts

Honestly, this part of the project was the make-or-break for Zekra. Without a working fine-tune-to-on-device path, the whole premise of a private, local memory companion falls apart. There were a lot of nights on this, and Claude kept raising the same question at each new failure: given the deadline, is it worth continuing down this path? Every time, the answer was yes - because shipping a cloud-backed app would have meant abandoning the one thing that made Zekra worth building.

The Pixel runs a Gemma 4 model that sounds like Zekra, and no patient data ever leaves the device. Every failure above has a documented fix now, and most are one line.

A note of thanks to the Google AI Edge team for keeping the runtime, the exporter, and the bundle format open source. None of this was possible without being able to read the source - the open issues threads are full of people stuck at the same points I was, and the code was the only thing that gave straight answers.

---

## The notebook

The full pipeline is published as a Kaggle notebook: **[TODO: Kaggle notebook URL]**. Two phases (merge then export), the `dynamic_wi8_afp32` recipe, and every section splice from this post.

---

*Zekra - Alzheimer's memory-care app, Kaggle Gemma 4 Good Hackathon. The on-device part is the whole point - patient data never leaves the phone. [GitHub](https://github.com/aelhajj/zekra-ai).*
