# Zekra — Flutter app

The shipping app. Everything runs on-device: Gemma 4 via `flutter_gemma`
(LiteRT-LM backend), ArcFace face embedding via `onnxruntime`, and ObjectBox
for the family graph + HNSW vector search.

See the top-level [README](../README.md) and
[`submission/writeup.md`](../submission/writeup.md) for the project overview.

## Quick start

```bash
flutter pub get
dart run build_runner build      # generate lib/objectbox.g.dart
flutter run -d <device>          # macOS or an attached Android
```

The Pixel target additionally needs a Gemma 4 `.litertlm` bundle pushed to
the app's documents folder — see [`../docs/fine-tuned-gemma4-on-device.md`](../docs/fine-tuned-gemma4-on-device.md).

## Build-time configuration

`dart_defines.env` (gitignored — fill in your own values):

```
MAPBOX_PUBLIC_TOKEN=pk.your_public_token_here
```

Then `flutter run --dart-define-from-file=dart_defines.env`.

## Layout

- [`lib/agent/`](lib/agent/) — on-device agent loop, tool dispatch, validation
- [`lib/data/`](lib/data/) — ObjectBox store + per-domain mixins
- [`lib/services/`](lib/services/) — Gemma, speech, TTS, geolocation, notifications
- [`lib/ui/`](lib/ui/) — patient shell, caregiver shell, onboarding
- [`lib/vision/`](lib/vision/) — ArcFace embedding, face detect, ingest pipeline
- [`assets/prompts/`](assets/prompts/) — system prompt + recovery nudges
- [`assets/tools/`](assets/tools/) — JSON tool schemas

## Tests

```bash
flutter test
```

Covers the agent (chat flow, validation, tool dispatch), the ObjectBox store
mixins, the vision pipeline math, and the memory/recall logic.
