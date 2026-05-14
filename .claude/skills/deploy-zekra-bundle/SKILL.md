---
name: deploy-zekra-bundle
description: Build/install Zekra debug APK if needed, push the latest .litertlm bundle to the connected Pixel, and capture verbose logcat to verify engine init (GPU/CPU, full delegation). Use when the user asks to test a fresh bundle on-device or debug on-device load failures.
user-invocable: true
allowed-tools: Read Bash Edit
---

# Deploy a Gemma 4 `.litertlm` bundle to the Zekra Android app

End-to-end recipe to push a `.litertlm` bundle into the running Zekra app and capture the engine init logs. The most common failure modes are documented below — read through them before executing.

## What this skill does

1. Verify Pixel is connected via adb.
2. (If needed) build + reinstall a debug APK with `adb install -r` (preserves app data — the model files and ObjectBox store survive).
3. Push the bundle to `/data/local/tmp/model.litertlm` on device.
4. `run-as` copy into the app's private `app_flutter/` dir.
5. Set verbose log tags, force-stop the app, clear logcat, launch via `monkey`.
6. Dump and grep logcat for engine init, delegation count, and errors.
7. Report success (full GPU/CPU delegation) or the specific failure.

**Default to `adb install -r` over `flutter install`.** The latter uninstalls first and wipes `/data/data/com.zekra.zekra/`, taking the bundle, the ArcFace ONNX, and the entire ObjectBox store with it. After such a wipe Identify silently returns "0 people found" because the embedder model is gone *and* the database is empty — see Step 1 for the recovery recipe.

## LLM backend selection — HF (default) vs on-device

**`make deploy-pixel` / `bash scripts/deploy_pixel.sh` now defaults to HF Inference** because the on-device flutter_gemma path is broken with the 0.15 upgrade (see `feedback_kv_cache_not_window` and the script comment). With `HF_TOKEN` present in `.env` and `ZEKRA_LLM` unset, the script auto-routes through HF using `google/gemma-4-26B-A4B-it` via `featherless-ai`. Boot log to look for: `LLM backend: HF Inference (...)`.

If a teammate (or sibling Claude) ships a build without these env vars, the script still resolves HF as the default — but only if `HF_TOKEN` exists in `.env`. **Confirm after every deploy** by grepping logcat:

```bash
adb logcat -d 2>&1 | grep "LLM backend" | tail -1
```

If you see `LLM backend: on-device flutter_gemma`, the build went out as on-device — chat will be broken (no persona, no tools). Rebuild with HF:

```bash
ZEKRA_LLM=hf make deploy-pixel
```

To explicitly force on-device (engine-init debugging only):

```bash
ZEKRA_LLM=local make deploy-pixel
```

Provider trade-offs (measured 2026-05-13 via single-call probe on `gemma-4-26B-A4B-it`):

| Provider | Latency | Notes |
|---|---|---|
| `featherless-ai` | ~0.7s | default |
| `novita` | ~5.3s | backup |
| `auto` | ~9.4s | HF picks; can land on a slow one |
| `deepinfra` | rejected | removed from HF unified providers 2026-05-10 |
| `fireworks-ai` / `groq` / `cerebras` / `together` | rejected | don't serve this model |

Override via env: `ZEKRA_HF_PROVIDER=novita make deploy-pixel`.

## Prerequisites to check before running

```bash
# 1. Pixel connected and authorized?
adb devices                                        # expect: <serial>  device

# 2. Zekra package present?
adb shell pm list packages | grep zekra            # expect: package:com.zekra.zekra

# 3. Bundle exists locally?
ls -lh models/gemma4-e2b-faces/model.litertlm      # expect: ~2.7-3 GB

# 4. Free space on /data/local/tmp/?
adb shell df -h /data/local/tmp | tail -1          # expect: >5 GB available
```

If `adb devices` shows the device but listed as `unauthorized`, ask the user to accept the USB debugging prompt on the phone.

## Step 1: Confirm or install a debug APK

`run-as` only works on debuggable APKs. If a release APK is installed, `run-as com.zekra.zekra ...` returns `package not debuggable`.

Quick check (run a no-op `run-as`):
```bash
adb shell "run-as com.zekra.zekra ls" 2>&1
```
- If you see file listings → debug APK is installed, skip to Step 2.
- If you see `package not debuggable` → install a debug APK (see "First debug install" below).

### Iterating on an existing debug install — preserve app data (preferred)

If a debug APK is already on the device and you just want to push new code, **do not** use `flutter install --debug` — it uninstalls first, which wipes `/data/data/com.zekra.zekra/` (including the model bundle, ArcFace ONNX, and the ObjectBox store with all enrolled people). Use `adb install -r` instead:

```bash
cd flutter
flutter build apk --debug                                                  # ~20s cached, ~3-5 min cold
adb install -r build/app/outputs/flutter-apk/app-debug.apk                 # reinstall, keep data
```

`-r` means "replace existing package, preserve user data." Validated 2026-04-26 — every file under `app_flutter/` (model.litertlm 2.6 GB, w600k_r50.onnx 166 MB, zekra-objectbox/) survived a same-version reinstall, no re-push needed.

`adb install -r` requires the new APK to be signed with the same key as the installed one (always true for `flutter build apk --debug` on the same machine) and have a `versionCode` `>=` the installed one. Both hold for normal iteration.

### First debug install (or signing/version mismatch) — wipes data

Only use this when you genuinely need a clean slate, or `adb install -r` rejects the APK with `INSTALL_FAILED_VERSION_DOWNGRADE` / `INSTALL_FAILED_UPDATE_INCOMPATIBLE`:

```bash
cd flutter
flutter build apk --debug
flutter install --debug                                                    # uninstalls + reinstalls (WIPES app data)
```

**After a wipe, you must restore three things** before the app is usable end-to-end:

1. **Gemma `.litertlm` bundle** — Step 2/3 below pushes it via `/data/local/tmp/`.
2. **ArcFace ONNX (`w600k_r50.onnx`)** — without it the face embedder doesn't load, and Identify silently returns "0 people found" even when faces are detected.
3. **ObjectBox store** — there is no automatic restore. The user has to re-ingest people via caregiver mode (long-press header → PIN → People tab → upload). Warn them upfront.

Restoring ArcFace from the public Downloads folder (it's usually still there because Downloads survives app uninstall):

```bash
adb shell "[ -f /sdcard/Download/w600k_r50.onnx ]" && echo "onnx in Downloads" || echo "MISSING — push from host first: adb push w600k_r50.onnx /sdcard/Download/"
adb shell "cp /sdcard/Download/w600k_r50.onnx /data/local/tmp/w600k_r50.onnx"
adb shell "chmod 0666 /data/local/tmp/w600k_r50.onnx"                      # make readable to the app's UID
adb shell "am force-stop com.zekra.zekra"
adb shell "monkey -p com.zekra.zekra -c android.intent.category.LAUNCHER 1"  # touch the app once to create app_flutter/
sleep 5
adb shell "am force-stop com.zekra.zekra"
adb shell "run-as com.zekra.zekra cp /data/local/tmp/w600k_r50.onnx app_flutter/w600k_r50.onnx"
adb shell "run-as com.zekra.zekra ls -lh app_flutter/w600k_r50.onnx"       # expect 166M
```

Note the `chmod 0666` — `adb shell cp` produces a `0660` file owned by `shell:shell`, which the app's UID can't read through `run-as`, and the copy fails with "Permission denied" without an obvious cause.

Note the touch-to-create-`app_flutter/` step — `run-as cp ... app_flutter/...` fails with "No such file or directory" if the app has never been launched since install. Launching once via `monkey` creates the dir, then force-stop so the next launch (after the bundle is in place) starts cleanly.

If `/sdcard/Download/w600k_r50.onnx` is missing, push from a host copy first: `adb push <path>/w600k_r50.onnx /sdcard/Download/`.

## Step 2: Push bundle to device tmp

```bash
adb push models/gemma4-e2b-faces/model.litertlm /data/local/tmp/model.litertlm
```

Expect ~30-60s for a ~2.8 GB bundle on USB 3 (~46 MB/s typical). If push errors with "no space left", clean up:

```bash
adb shell "ls -lh /data/local/tmp/" | head           # see what's there
adb shell "rm /data/local/tmp/<old_file>"            # remove stale benchmark/debug artifacts
```

## Step 3: Copy into the app's private dir via `run-as`

```bash
adb shell "am force-stop com.zekra.zekra"
adb shell "run-as com.zekra.zekra cp /data/local/tmp/model.litertlm app_flutter/model.litertlm"
adb shell "run-as com.zekra.zekra ls -lh app_flutter/model.litertlm"
```

The `ls -lh` should report the bundle's expected size. If the file is missing or wrong size, the copy failed silently — re-check that `app_flutter/` exists (it does after first launch) and that the APK is debuggable.

## Step 4: Set verbose logcat tags

These are the tags that carry the engine init logs:

```bash
adb shell "setprop log.tag.LiteRtLmEngine VERBOSE; setprop log.tag.MlDrift VERBOSE; setprop log.tag.tflite VERBOSE"
```

Tags persist until reboot.

## Step 5: Clear logcat and launch the app

```bash
adb logcat -c
adb shell "monkey -p com.zekra.zekra -c android.intent.category.LAUNCHER 1"
```

`monkey` is more reliable than `am start` because we don't need to hardcode the main activity name. Engine init for a 2.8 GB bundle takes ~10-30s.

## Step 6: Capture and analyze logcat

After ~30-60s, dump and grep:

```bash
adb logcat -d -v brief 2>&1 | grep -iE "LiteRtLmEngine|MlDrift|tflite|GemmaService|Replacing.*node|Expected.*const|delegate" | grep -v "XNNPack weight cache: written" | head -60
```

(`grep -v "XNNPack weight cache: written"` suppresses a noisy line that repeats hundreds of times during XNNPack init.)

### What to look for

**✅ GPU success — full delegation, single partition each:**
```
I/LiteRtLmEngine: Initializing LiteRT-LM engine with backend: GPU
I/native:   MainExecutorSettings: backend: GPU
I/tflite: Loaded OpenCL library with dlopen.
I/tflite: Replacing 865 out of 865 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 0.
I/tflite: Replacing 1533 out of 1533 node(s) with delegate (LITERT_CL) node, yielding 1 partitions for subgraph 1.
```

**✅ CPU success (XNNPack):**
```
I/LiteRtLmEngine: Initializing LiteRT-LM engine with backend: CPU(numOfThreads=null)
I/tflite: Created TensorFlow Lite XNNPACK delegate for CPU.
I/tflite: Replacing 704 out of 865 node(s) with delegate (TfLiteXNNPackDelegate) node, yielding 269 partitions for subgraph 0.
```
Partial delegation is normal on CPU.

**❌ GPU rejection — partial delegation forces engine init failure:**
```
E tflite: Following operations are not supported by GPU delegate:
E tflite: MUL: Expected 1 const input tensor(s), but node has 2 const input(s).
I tflite: Replacing 785 out of 866 node(s) with delegate (LITERT_CL) node, yielding 2 partitions for subgraph 0.
E LiteRtLmEngine: INTERNAL: ERROR: [llm_litert_compiled_model_executor.cc:1955]
```
This is the documented `MUL(const, const)` issue — the bundle was exported with `--experimental_lightweight_conversion` (which suppresses MLIR canonical folding). Re-export without that flag. See `docs/fine-tuned-gemma4-on-device.md` finding #8.

**❌ Missing model:**
```
I/flutter: Gemma model not found at /data/user/0/com.zekra.zekra/app_flutter/model.litertlm
```
Step 3 didn't land. Re-check `run-as` output.

## Step 7: Report

Tell the user:
- Backend (GPU or CPU)
- Delegation: `X/Y nodes`, number of partitions per subgraph
- Any errors observed
- File: `models/gemma4-e2b-faces/model.litertlm` size

If GPU init fails, point at `docs/fine-tuned-gemma4-on-device.md` finding #8 for the diagnosis.

## Common pitfalls

| Symptom | Cause | Fix |
|---|---|---|
| `run-as: package not debuggable` | Release APK installed | `flutter build apk --debug && adb install -r build/app/outputs/flutter-apk/app-debug.apk` |
| App data wiped after reinstall (model + onnx + ObjectBox store gone) | Used `flutter install` which uninstalls first | Use `adb install -r <apk>` for iteration; only `flutter install` for a deliberate clean slate |
| `IdentifyTab` says "0 people found" right after a reinstall | App data was wiped — ArcFace model file missing AND no enrolled people in ObjectBox | Restore `w600k_r50.onnx` from `/sdcard/Download/` (recipe in Step 1 "First debug install"); re-ingest people via caregiver mode |
| `run-as cp ... app_flutter/X` returns "Permission denied" | Source `/data/local/tmp/X` is `0660 shell:shell`, not readable by the app's UID | `adb shell chmod 0666 /data/local/tmp/X` before the `run-as cp` |
| `run-as cp ... app_flutter/X` returns "No such file or directory" | App has never launched since install — `app_flutter/` doesn't exist yet | Launch once via `monkey`, sleep 5s, force-stop, then retry the cp |
| Bundle missing after reinstall | Same root cause as above — `flutter install --debug` wipes app data | Use `adb install -r` for iteration; if a wipe was intentional, re-push from `/data/local/tmp/` (Step 3) |
| `Initializing LiteRT-LM engine with backend: CPU` when GPU expected | `gemma_service.dart` has `PreferredBackend.cpu` | Edit `flutter/lib/services/gemma_service.dart`, then rebuild + reinstall |
| Engine init "INTERNAL: ERROR" on GPU only | Bundle has unfolded `MUL(const, const)` ops | Re-export without `--experimental_lightweight_conversion` |
| Engine init Data Abort 0x24 | Wrong `llm_metadata.pb` (hand-rolled, not extracted) | Use `models/gemma4-e2b-base/llm_metadata.pb` byte-for-byte |
| `pixel-thermal`/`adParams` flooding logcat | Just OS noise | Add `grep -v` filters for those tags |
| Old benchmark binaries on `/data/local/tmp/` | From earlier debug attempts (~2 GB each) | `adb shell rm` them before pushing the new bundle |

## Reference: file paths

- **Local bundle**: `models/gemma4-e2b-faces/model.litertlm`
- **Local CPU-fallback bundle**: `models/gemma4-e2b-faces/model_works_cpu_only.litertlm`
- **Local official base bundle**: `models/gemma4-e2b-base/gemma-4-E2B-it.litertlm`
- **Device tmp**: `/data/local/tmp/model.litertlm`, `/data/local/tmp/w600k_r50.onnx`
- **App private**: `/data/user/0/com.zekra.zekra/app_flutter/model.litertlm`, `app_flutter/w600k_r50.onnx`, `app_flutter/zekra-objectbox/`
- **ArcFace stash on device**: `/sdcard/Download/w600k_r50.onnx` (166 MB; survives app uninstall, useful for restoring after a `flutter install` wipe)
- **Backend toggle**: `flutter/lib/services/gemma_service.dart` line ~45 (`PreferredBackend.gpu` / `.cpu`)
- **Bundle inspector (host)**: `python notebooks/inspect_litertlm.py <path>` — dumps section sizes; use to confirm a bundle is fine-tuned (sections 2/3/7/8/10 differ from base) vs base (matches official byte-for-byte)

## Reference: full recipe doc

For the export pipeline that produces the bundle and the MLIR-folding gotcha, see [`docs/fine-tuned-gemma4-on-device.md`](../../../docs/fine-tuned-gemma4-on-device.md).
