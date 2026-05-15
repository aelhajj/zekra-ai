# TODO — Zekra

> **Owner:** amanie
> **Deadline:** May 18, 2026 (7 days remaining as of 2026-05-11)
> **Stack:** Flutter / Dart, fully on-device — Genkit + ObjectBox + flutter_gemma. The Python `backend/` and React `frontend/` directories are historical reference, not on the demo path. See [decisions.md 2026-04-17](docs/decisions.md#2026-04-17-full-dart-migration--genkit--objectbox--flutter_gemma).

## Done
- ~~Phase 0: Research & Design~~
- ~~Phase 1: Core Infrastructure (Python prototype)~~
- ~~Phase 2: Face Matching Pipeline~~
- ~~Phase 2.5: Ingest Pipeline~~
- ~~Phase 3: Memory Layer & Reminders~~
- ~~Domain API in Python — Memory / Note / Reminder / Event / Relationships CRUD (superseded by `flutter/lib/data/zekra_store.dart` after the Dart migration; Python layer kept only as reference)~~
- ~~Dart core port — agent (`chat_flow`, `tools`, `validation`), data (ObjectBox `zekra_store`), memory (`decay`, `recall`), models (`entities`, `enums`), vision (face detector + embedder + clustering + search + `ingest_pipeline`), `gemma_service`~~
- ~~LiteRT export — Gemma 4 E2B + merged LoRA runs on Pixel 9 Pro GPU~~
- ~~LiteRT deploy — Gemma 4 E4B IT base bundle on Pixel; demo defaults to base, fine-tuned E2B deferred behind it~~
- ~~Gemma 4 native tool calling — intercept-and-parse `<|tool_call>...<tool_call|>` in `flutter/lib/agent/chat_flow.dart` (flutter_gemma 0.14.0 doesn't parse it). See [decisions.md 2026-04-29](docs/decisions.md#2026-04-29-gemma-4-it-tool-calling--parse-the-native-wire-format-ourselves)~~
- ~~KV cache stability — `maxTokens` pinned at 4096 (matches export's `cache_length`); flutter_gemma's auto-trim handles overflow. Replaces the abandoned manual-reset machinery from earlier iterations~~
- ~~Mapbox upgrade — switched from Geocoding v6 to Search Box API (`/suggest` → `/retrieve`) so POI / business / landmark queries resolve ("Centre Bell" works)~~
- ~~Embedding model upgrade — InsightFace `buffalo_sc` → `buffalo_l` (top-1 70% → 73%)~~
- ~~**Stabilization Wave A (2026-05-08)** — reactive ObjectBox streams via Riverpod, save-button loading state, surfaced save errors, med-category filtering on patient home~~
- ~~**Stabilization Wave B (2026-05-08)** — cluster review merge UX: inline validation, visual pre-merge, merged badge, unmerge, multi-select bulk merge, label carry-over, candidate aggregation, friendly hint copy, pending-people picker~~
- ~~**Stabilization Wave B relationships (2026-05-08)** — `RelationRole` on cluster-create, alias canonicalization, `NewPersonLabel` dedupe, primary-caregiver auto-link from profile, onboarding consolidation~~
- ~~**PR 1 Chat reliability (2026-05-08)** — empty-reply fallback, per-tool timeouts, TTS error surfacing, face-embed snackbar, friendly chat-error copy, adversarial parser tests, KV-cache compact harness via `chatAgent`~~
- ~~**Phase 5: Patient/Caregiver dual-mode shell** — AppMode provider, mode-aware router, both shells, hidden long-press entry, PIN + biometric gate, inactivity auto-lock, onboarding, profile editor, tests~~
- ~~**Phase 6: Patient UI** — orientation home, "Who's with me?" flow direct to identify tab, dementia-friendly design pass, demo family seed, Zekra purple brand + splash, event card detail dialog~~
- ~~**Phase 8: Reminders & notifications** — `flutter_local_notifications` + `timezone`, schedule helpers, `MedScheduleMaterializer`, app-open topup hook, dose-due screen, note decay prune, full test suite~~
- ~~**SFT pipeline reproducibility (2026-05-15)** — `scripts/build_all_sft.sh` rebuilds `colab-upload/sft.jsonl` deterministically: `extract_gap_fill_seed.py` snapshotted the 300 hand-authored gap-fill rows into `data/sft_v2/gap_fill_seed.jsonl`, `run_polish_pipeline.sh` now chains v9 → seed → v10 → 5 May-11 splice scripts → MS19 + religious-phrase, and `resync_sft_system_prompts.py` reads `flutter/assets/prompts/system.md` directly (was broken after commit `e757d62`) and injects the `Home:` line per [[project_home_address_required]]. See [decisions.md 2026-05-15](docs/decisions.md#2026-05-15-sft-pipeline-reproducibility-restored).~~

## Stabilization fixes (blocking — app feels half-done)
> From a 2026-05-07 thorough Dart review across `flutter/lib/` plus 2026-05-08 live testing on Pixel. Concrete bugs and silent failures, not redesigns.

### PR 1 — Chat reliability (remaining)
- [ ] Manual 30-turn chat on Pixel — confirm the agent path holds on Android (Metal vs OpenCL/Vulkan backend differences are the only remaining unknown). User-driven; not blocked by code

### PR 2 — Reminders + meds reliability
- ~~Typed `ReminderScheduleException` hierarchy in `scheduleReminder`; caregiver UI catches and SnackBars~~
- ~~`MedScheduleMaterializer` breaks on `ReminderOsScheduleFailed`, returns `MaterializeResult` with "Scheduled X of Y" summary~~
- ~~Ingest pipeline rollback — wrapper catch cascade-deletes `insertedPhotoUids` on throw; real error already shown via `_ErrorView.message`~~

### PR 3 — Lifecycle + races
- ~~Voice-input mounted-check race — `_TalkTile` callbacks all guard with `if (mounted)`, `dispose` cancels speech~~
- ~~`_picker` / `_speech` / `_tts` constructed in `initState` (late final), released in `dispose`~~
- ~~`_locationFuture` 60s TTL in `today_tab._refresh()`, distance refreshed alongside~~
- ~~Profile-name fallback is a readable two-line form in `main._warmUpGemma`, not a nested ternary~~

### Cleanup (after the three PRs land)
- [ ] Extract `_BuiltGraph` / `_Unit` / rendering pipeline out of `people_graph_screen.dart` (928 lines) into `flutter/lib/ui/caregiver/people_graph_layout.dart` so it's testable in isolation
- [ ] Extract `_ReviewState` / `_SubmitState` handlers from `manage_tab.dart` (1459 lines) — current monolithic `_ManageTabState` is where new bugs hide

## Phase 4: Fine-tuning Gemma 4
> Two LoRA adapters on Gemma 4 E2B via Unsloth (qualifies for Unsloth $10K track). Trains on Colab T4.

### Adapter 2: Cross-age face verification
- [ ] Download pose/occlusion datasets (CFP-FP, CPLFW, RMFRD, MLFW)
- [ ] Train face verification LoRA on Colab T4 (`unsloth/gemma-4-E2B-it`, r=32)

### ArcFace embedder fine-tune (fair-comparison + Flutter retrieval lift)
> Stock `buffalo_l/w600k_r50.onnx` skewed the Adapter 2 vs ArcFace baseline. Fine-tune on the same pair dataset for a fair three-way comparison and a domain-adapted embedder for Flutter vector search. Notebook scaffolding added in Sections 12–13 of [face_recognition_finetune.ipynb](notebooks/face_recognition_finetune.ipynb).
- [ ] Run Sections 12–13 on Colab T4; confirm fine-tune lift over stock and decide whether VLM stays as tiebreaker
- [ ] Download `arcface_zekra_r50.onnx`, push to device, update `arcfaceModelFilename` in [flutter/lib/main.dart](flutter/lib/main.dart#L27)

### Adapter 1: Tool calling + Care dialogue (single LoRA)
> English-only happy path. Generator: **`unsloth/gemma-4-26b-a4b-it-UD-MLX-4bit`** (local on M4 Air 32GB, MLX, ~20 tok/s) — same family as E4B = identical chat template + tool-call wire format = clean distillation. Replaces earlier Novita 31B plan. Judge step replaced with calibrate-then-scale: regex bans + small calibration batch + spot-check ([reference_unsloth_distillation_stack.md](/Users/amanie/.claude/projects/-Users-amanie-Documents-zekra-ai/memory/reference_unsloth_distillation_stack.md)).
> Source of truth: [data/finetune/synthetic/tool_calling_seeds.py](data/finetune/synthetic/tool_calling_seeds.py) (16 seeds, GENERATION_BRIEF, PATIENT_POOL).
- [ ] Pilot v3 — verify upgraded brief + 7 tools + Now/Location render correctly
- [ ] Strip "Alex" from mined.jsonl before using as anchor (Synthetic Therapy contamination)
- [ ] **Wire 26B-A4B teacher**: `mlx_lm.generate` against `unsloth/gemma-4-26b-a4b-it-UD-MLX-4bit`, same Zekra system prompt + tool catalog as production E4B. Produces chats jsonl in fine-tune-friendly shape ([macos_chat_harness.py:1749](scripts/macos_chat_harness.py#L1749)) augmented with `auto_flags` + `verdict` fields per scenario.
- [ ] **Calibration batch (~30-50 turns)**: rerun a representative slice (greeting, make_note, meds, identity, distress ramp, long-mixed) on the 26B teacher; eyeball outputs + run regex bans; tune teacher prompt if any new failure modes show up. Don't scale until calibration is clean.
- [ ] **Scale (full ~140 scenarios / ~425 turns)**: regex auto-flag pass only, no per-turn LLM judge. Output: `data/sft/zekra_sft_2026-05-XX.jsonl`. Older `chats_v4..v9.jsonl` get archived (pre-v3.5, contains the Layla cross-memory hallucination + identity-flip bugs).
- [ ] **Sample-judge QC (5-10% of scaled batch)**: random sample of unflagged turns through the structured 5-question rubric. Final QC before training; expand to full-batch judge if sample shows drift.
- [ ] Expand tool-calling scenarios from 5 to 10 per tool (target: ~1,000 examples) — drives the second teacher pass with synthetic variations
- [ ] Generate ~1,000 chat examples (greetings, identity, confusion, distress)
- [ ] Hand-inspect 10% of synthetic output before training
- [ ] Train single combined LoRA on ~2,000 Zekra-specific examples (Unsloth library, qualifies for Unsloth track)

### Agent updates for new tool surface
> Flutter Dart agent must match the 7-tool schema in `backend/agent/tool_schemas.py` (Python copy is source of truth for both backends).
- [ ] Update KG / ObjectBox: ensure caregiver designation is queryable (which family member is primary caregiver per patient) — folded into Phase 7 atomic-relationship work (`relationType = 'caregiver'`)

### Wrap-up
- [ ] Test the LoRA + agent updates end-to-end, document results and limitations
- [ ] Investigate why Gemma 4 E2B skips the `note` tool on declarative observations ("I put my keys on the counter") — diagnose via Genkit OpenTelemetry traces. Should be addressed by Adapter 1 fine-tune signal once trained
- [ ] **Conditional after SFT eval**: if fine-tuned model still hallucinates "I've made a note / set a reminder / logged the dose" without dispatching the matching `<|tool_call>` envelope, build a runtime claimed-action validator in `flutter/lib/agent/` that scans the assistant reply for action verbs and cross-checks against the tools dispatched in the same turn (mismatch → strip the false claim or re-prompt once with the failure surfaced). Designed but not built — fine-tune may make it unnecessary.

## Repo cleanup (not blocking, do before submission)
> Dead code from earlier architecture pivots. Removing makes the repo's story coherent for judges.
- [ ] Delete `runtime/` — abandoned TypeScript PWA with `@kuzu/kuzu-wasm` + MediaPipe; dead since 2026-04-06 Flutter pivot, definitively obsolete after 2026-04-17 full Dart migration
- [ ] Audit `backend/` — keep training data prep (`prepare_faces.py`), eval scripts, and Colab notebooks; delete FastAPI route handlers, Kuzu store, and anything the Flutter app duplicates against ObjectBox

## Phase 12: Submission (May 18, 2026)
- [ ] Record 3-min demo video — open with grandma dedication, "never quiz, just tell" principle, patient orientation home, caregiver-mode handoff (long-press → PIN → edit → hand back), on-device tech credibility (no cloud, photos never leave the phone), dedication card
- [ ] Kaggle writeup (max 1,500 words) — frame as evidence-backed digital life story book; cite Cochrane (Woods 2018), Kitwood, AbilityNet, DAWN Method
- [ ] Deploy demo APK (publicly accessible, sample family data preloaded)
- [ ] Media gallery + cover image
- [ ] Submit
