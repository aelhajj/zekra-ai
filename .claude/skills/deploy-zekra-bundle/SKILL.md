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
2. (If needed) build + install a debug APK from `flutter/`.
3. Push the bundle to `/data/local/tmp/model.litertlm` on device.
4. `run-as` copy into the app's private `app_flutter/` dir.
5. Set verbose log tags, force-stop the app, clear logcat, launch via `monkey`.
6. Dump and grep logcat for engine init, delegation count, and errors.
7. Report success (full GPU/CPU delegation) or the specific failure.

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
- If you see `package not debuggable` → install a debug APK:

```bash
cd flutter
flutter build apk --debug          # ~20s if cached, ~3-5 min cold
flutter install --debug            # uninstalls + reinstalls (WIPES app data)
```

**Important:** `flutter install --debug` wipes the app's private data, including any previously-pushed bundle in `app_flutter/`. You'll always need to re-push the bundle after a reinstall.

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
| `run-as: package not debuggable` | Release APK installed | `flutter build apk --debug && flutter install --debug` |
| Bundle missing after reinstall | `flutter install --debug` wipes app data | Re-push bundle from `/data/local/tmp/` (Step 3) |
| `Initializing LiteRT-LM engine with backend: CPU` when GPU expected | `gemma_service.dart` has `PreferredBackend.cpu` | Edit `flutter/lib/services/gemma_service.dart`, then rebuild + reinstall |
| Engine init "INTERNAL: ERROR" on GPU only | Bundle has unfolded `MUL(const, const)` ops | Re-export without `--experimental_lightweight_conversion` |
| Engine init Data Abort 0x24 | Wrong `llm_metadata.pb` (hand-rolled, not extracted) | Use `models/gemma4-e2b-base/llm_metadata.pb` byte-for-byte |
| `pixel-thermal`/`adParams` flooding logcat | Just OS noise | Add `grep -v` filters for those tags |
| Old benchmark binaries on `/data/local/tmp/` | From earlier debug attempts (~2 GB each) | `adb shell rm` them before pushing the new bundle |

## Reference: file paths

- **Local bundle**: `models/gemma4-e2b-faces/model.litertlm`
- **Local CPU-fallback bundle**: `models/gemma4-e2b-faces/model_works_cpu_only.litertlm`
- **Local official base bundle**: `models/gemma4-e2b-base/gemma-4-E2B-it.litertlm`
- **Device tmp**: `/data/local/tmp/model.litertlm`
- **App private**: `/data/user/0/com.zekra.zekra/app_flutter/model.litertlm`
- **Backend toggle**: `flutter/lib/services/gemma_service.dart` line ~45 (`PreferredBackend.gpu` / `.cpu`)
- **Bundle inspector (host)**: `python notebooks/inspect_litertlm.py <path>` — dumps section sizes; use to confirm a bundle is fine-tuned (sections 2/3/7/8/10 differ from base) vs base (matches official byte-for-byte)

## Reference: full recipe doc

For the export pipeline that produces the bundle and the MLIR-folding gotcha, see [`docs/fine-tuned-gemma4-on-device.md`](../../../docs/fine-tuned-gemma4-on-device.md).
