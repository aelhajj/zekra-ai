# Zekra (ذكرة) — Memory Care for Alzheimer's

> *A digital life-story book for Alzheimer's, running entirely on-device.*

Zekra helps people with Alzheimer's recognize the faces around them and recall the stories that go with those faces. A caregiver builds a small graph of the family — who everyone is, how they are related, the photos and memories that matter. Then the patient lifts the phone, points the camera at someone, and Zekra tells the story warmly:

> *"This is your grandson Ahmad. Last summer you took him to the park and he laughed at the ducks."*

No "do you remember." No quiz. Just sharing.

Submitted to the **Kaggle Gemma 4 Good Hackathon** — Impact Track (Health & Sciences), with eligibility for the LiteRT and Unsloth Special Technology Tracks. Deadline: 2026-05-18.

📄 **Full writeup:** [`submission/writeup.md`](submission/writeup.md)

---

## What ships

A **Flutter app** for Android and macOS. Everything lives on the phone — no backend, no cloud, no account, photos never leave the device.

| Layer | Technology |
|---|---|
| Language model | **Gemma 4 E2B / E4B** via `flutter_gemma`, served from a quantized **`.litertlm`** bundle on the device's GPU (LiteRT-LM) |
| Face detection | Google ML Kit on-device |
| Face embedding | **InsightFace ArcFace** (MobileFaceNet, 512-dim, ONNX) running through `onnxruntime` |
| Data layer | **ObjectBox** embedded DB with HNSW vector search for face-fingerprint lookup |
| State / UI | Flutter + Riverpod + flex_color_scheme |
| Speech | `speech_to_text` + `flutter_tts` for voice-first interaction |
| Fine-tuning | **Unsloth** LoRA on Kaggle T4 — care-dialogue SFT + cross-age face verification adapter |
| Export | Custom LiteRT-LM merge + tokenizer-splice pipeline (see `notebooks/`) |

The dialogue model is fine-tuned with the **"never quiz, just tell"** doctrine and a small toolbox the agent can call: `whos_with_me`, `where_am_i`, `tell_me_about`, `check_meds`, `log_dose_taken`, `create_reminder`, `make_note`, `get_help`. The agent loop, tool dispatch and clinical safety guard live in [`flutter/lib/agent/`](flutter/lib/agent/).

## Repository layout

```
flutter/                   # The shipping app. Android + macOS targets.
├── lib/
│   ├── agent/             # On-device LLM agent: tools, prompts, validation, chat loop
│   ├── auth/              # PIN gate + biometric + caregiver/patient mode router
│   ├── data/              # ObjectBox store + mixins per domain (people, meds, …)
│   ├── memory/            # Reminder lifecycle, recall, decay
│   ├── models/            # ObjectBox entities (Person, Photo, Memory, MedSchedule, …)
│   ├── services/          # Gemma, speech, TTS, geolocation, Mapbox, notifications
│   ├── ui/                # Patient shell + caregiver shell + onboarding
│   └── vision/            # ArcFace embed, face detect, clustering, photo ingest
├── assets/
│   ├── prompts/           # System prompt + recovery nudges
│   ├── tools/             # JSON tool schemas (mirror of agent/tools.dart)
│   └── seed_family/       # Demo family photo slots (you drop your own JPEGs)
└── test/                  # Dart tests for agent, store, vision

notebooks/                 # Training + export pipeline (Kaggle / Colab)
├── care_dialogue_finetune_v6_a32_bal.ipynb   # Care-dialogue LoRA, winning ablation
├── care_dialogue_sft_orpo_v7.ipynb           # SFT + ORPO two-phase training
├── merge_care_dialogue_lora_e2b.ipynb        # Producing the shipping .litertlm bundle
├── face_recognition_finetune.ipynb           # Cross-age ArcFace adapter
└── baseline_eval.ipynb, arcface_int8_eval.ipynb

docs/                      # Engineering decision log + research notes
├── decisions.md                              # ADR log — every architectural call + why
├── resources.md                              # Datasets, papers, libraries, citations
├── domain-model.md                           # Memory / Note / Reminder / Event / MedSchedule
├── research-literature-review.md             # Dementia design research
├── fine-tuned-gemma4-on-device.md            # LiteRT-LM export recipe
├── litertlm-text-finetune-recipe.md          # End-to-end SFT → bundle pipeline
└── face-embedder-finetune.md                 # Adapter 2 training notes

submission/writeup.md      # Kaggle submission writeup
TODO.md                    # Roadmap
```

Python in this repo (`pyproject.toml` + `notebooks/`) is used only for the
training and bundle-export pipeline. The shipping app is fully Flutter and
on-device — no server, no API.

## Running the app

### Android (Pixel 9 / 9 Pro recommended)

```bash
cd flutter
flutter pub get
dart run build_runner build               # generate ObjectBox bindings
flutter run -d <device_id>
```

A first launch on a fresh device needs the LiteRT-LM bundle (`model.litertlm`) pushed to the app's documents folder. The full recipe — picking a bundle, side-loading via `adb push`, verifying engine init in `logcat` — is in [`docs/fine-tuned-gemma4-on-device.md`](docs/fine-tuned-gemma4-on-device.md).

### macOS (development / probing)

```bash
cd flutter
flutter pub get
flutter run -d macos
```

The macOS target boots with the same Flutter codebase and is what we use to probe agent behavior end-to-end without flashing the Pixel.

### Build-time secrets

`flutter/dart_defines.env` (not tracked) carries the Mapbox public token used by the caregiver "Add place by address" flow. A template:

```
MAPBOX_PUBLIC_TOKEN=pk.your_public_token_here
```

Pass it on launch with `--dart-define-from-file=dart_defines.env`.

## Reproducing the model

The shipping `.litertlm` bundle is built from a Gemma 4 base, a care-dialogue LoRA (SFT + ORPO), and a tokenizer-splice step that preserves the base's `SP_Tokenizer` so prefill / decode stay aligned with the LiteRT-LM runtime.

1. **Train the care-dialogue LoRA** — `notebooks/care_dialogue_sft_orpo_v7.ipynb` on Kaggle T4 / Colab A100. Inputs in `data/sft_v2/`, hyperparameters in the notebook header.
2. **Merge + export** — `notebooks/merge_care_dialogue_lora_e2b.ipynb` produces the LiteRT-LM bundle. Recipe explained line-by-line in [`docs/litertlm-text-finetune-recipe.md`](docs/litertlm-text-finetune-recipe.md).
3. **Side-load + verify** — `adb push model.litertlm` to the device, then watch `logcat | grep "LLM backend\|engine"` to confirm GPU full-delegation.

The face-verification adapter is trained separately in `notebooks/face_recognition_finetune.ipynb` (FG-NET + AgeDB cross-age pairs) and ships as a 42 MB int8 / 83 MB fp16 ONNX file at `flutter/assets/models/w600k_r50.onnx` (populated locally — too large for git).

## Documentation

- [`submission/writeup.md`](submission/writeup.md) — Kaggle submission, the story behind the app
- [`docs/decisions.md`](docs/decisions.md) — Architecture decision log with reasoning
- [`docs/resources.md`](docs/resources.md) — All datasets, papers, tools, and citations
- [`docs/research-literature-review.md`](docs/research-literature-review.md) — Dementia-care design research
- [`docs/fine-tuned-gemma4-on-device.md`](docs/fine-tuned-gemma4-on-device.md) — On-device LiteRT-LM export
- [`docs/domain-model.md`](docs/domain-model.md) — Data model: Memory vs Note vs Reminder vs Event
- [`CLAUDE.md`](CLAUDE.md) — Coding conventions and project rules

## License

CC-BY 4.0 — see [`LICENSE`](LICENSE).

Built with care for our grandmother, and for everyone who carries that quiet worry.
