# TODO — Zekra

> **Owner:** amanie
> **Deadline:** May 18, 2026 (15 days remaining as of 2026-05-03)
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

## Stabilization fixes (blocking — app feels half-done)
> From a 2026-05-07 thorough Dart review across `flutter/lib/` plus 2026-05-08 live testing on Pixel. Concrete bugs and silent failures, not redesigns.

### Live testing — Wave A (state reactivity + duplicate-save loop) — done 2026-05-08
- [x] Reactive ObjectBox streams via Riverpod — new [flutter/lib/data/zekra_providers.dart](flutter/lib/data/zekra_providers.dart) with `allMedSchedulesProvider`, `activeMedSchedulesProvider`, `allRemindersProvider`, `pendingRemindersProvider`, `allMemoriesProvider`, `allEventsProvider`. Replaces the `setState({})`-after-pop pattern in meds / reminders / memories screens and the patient `today_tab` so writes propagate everywhere automatically
- [x] Loading state on save buttons in [meds_screen.dart](flutter/lib/ui/caregiver/meds_screen.dart), [reminders_screen.dart](flutter/lib/ui/caregiver/reminders_screen.dart), [memories_screen.dart](flutter/lib/ui/caregiver/memories_screen.dart) — `_isSaving` flag disables the button + shows a spinner during the async write/notification-schedule chain. Kills the double-tap → duplicate-rows loop
- [x] Save errors no longer silent — try/catch around the write chain surfaces a snackbar with the cause instead of swallowing
- [x] Med-category reminders no longer pollute the patient home Reminders list ([today_tab.dart](flutter/lib/ui/patient/today_tab.dart)) — they were duplicating the dedicated Medications section and reading as imperative ("take this now") even hours before the dose. Notifications still fire at the trigger time

### Live testing — Wave B (cluster review screen merge UX) — done 2026-05-08
> Port of the React `frontend/src/components/ingest/ReviewPanel.tsx` patterns. Display clusters are derived from raw clusters + merges via `buildRedirectMap` + `resolveRoot` (extracted to [clustering.dart](flutter/lib/vision/clustering.dart) as pure helpers).
- [x] Validate merge at click time, not submit — `_validateMergeNow` checks photo overlap inline; on conflict the caregiver gets a snackbar explaining "these groups share a photo, label them separately" and the merge is refused. No more all-labels-lost-to-error-screen
- [x] Visual merge before submit — `_DisplayCluster` view collapses merged source clusters into one combined card with merged thumbnails, faceIds, and date range. Tap Merge → cards combine instantly
- [x] "Merged" badge on hint cards — once both clusters resolve to the same root, the hint card recolors and shows "Merged" instead of the Merge button (mirrors React's `MergeHint.tsx`)
- [x] Unmerge — combined cards expose a split icon in the header that strips merges pointing at that root, with transitive chain replay so the redirect map stays consistent
- [x] Multi-select + bulk merge — every cluster card has a checkbox; sticky `Material` toolbar appears at ≥2 selected with "Merge selected"; per-pair validation runs at the seam so a single bad pair doesn't kill the whole bulk action
- [x] Label carry-over — merging an unlabeled cluster A with labeled cluster B carries B's label to the surviving root (`_carryLabel`)
- [x] Candidate aggregation — merged clusters surface the union of face-search suggestions from each source cluster, ranked by best score per person
- [x] Friendly hint copy — merge hints render "**Sarah** and **Sarah** might be the same" using current labels, not raw `cluster_4f3a` ids
- [x] Pending people in cluster dropdown — `_pendingPeople` lists `NewPersonLabel` names tagged on other clusters this session, surfaced in the "Existing person" picker as "Sarah (just added)" so a second cluster can re-use the same in-flight name and fold into one Person at submit

### Live testing — Wave B remaining (relationships) — done 2026-05-08 except auto-link
- [x] Relationship picker on cluster-create — `NewPersonLabel` now carries an optional `relationRole`; cluster card "New" mode shows a `Wrap` of 8 `ChoiceChip`s (parent / child / spouse / sibling / doctor / friend / neighbor / caregiver). Tapping a selected chip clears it. `applyClusterLabels` writes the canonical edge from SELF in a transaction during the dedupe pass — so cluster A's role survives even when cluster B picks "Sarah (just added)" via the pending picker
- [x] Relationship-name aliases — [relation_types.dart](flutter/lib/models/relation_types.dart) now has `RelationRole` with `canonicalize()` (handles the `child` → reversed-`parent` sugar) and `fromAlias()` covering husband/wife/brother/sister/mom/dad/son/daughter and common variants. Ready for any free-text path that wants to normalise without piling on case statements
- [x] `NewPersonLabel` dedupe — `applyClusterLabels` now case-insensitively folds same-name labels into one Person row; first label carrying `relationRole` wins. Fixes the latent "two clusters tagged Sarah produce two Sarahs" bug surfaced by the pending-people picker
- [x] Auto-link the primary caregiver as a `caregiver` edge from SELF on profile save — added `caregiverName` to `PatientProfileEntity` (build_runner ran fine on Mac; the headerpad block only hits `flutter test`, not codegen). [PatientProfileRepository.save](flutter/lib/data/patient_profile_repository.dart) now upserts a caregiver Person + writes `caregiver(SELF, them)` in the same transaction as the SELF sync. Rename detected via the prior `caregiverName` so the row updates in place. Tests cover create / empty-skip / rename-in-place / idempotent re-save
- [x] Onboarding consolidation — caregiver fields lived on the patient-profile step alongside the patient's own fields, then a separate "Emergency contact" step asked for an apparently-different person, so caregiver info appeared twice. Renamed `EmergencyContactForm` → `CaregiverContactForm`, moved caregiver name + phone there, dropped the `emergencyContactName` / `emergencyContactPhone` fields from the form (they stay on the entity for backwards-compat). The rare case of a separate emergency contact gets handled later via the People graph

### PR 1 — Chat reliability — done 2026-05-08 except Pixel manual test
- [x] Empty-reply fallback in `ChatAgent.send` — when `_textOf` resolves to `''` (hop-cap exit, tool-call envelope only, model returned no prose), we return a gentle "Let me think on that one — could you say it again?" instead of an empty bubble ([flutter/lib/agent/chat_flow.dart](flutter/lib/agent/chat_flow.dart))
- [x] Per-tool timeout — `_resolveToolCalls` wraps `dispatchTool` in `.timeout(_timeoutFor(name))`. 5 s budget for pure-data tools, 90 s for `whos_with_me` (camera waits on the patient). On `TimeoutException` the agent feeds a "didn't finish in time" stub back to the model so it can reply gracefully instead of throwing ([flutter/lib/agent/chat_flow.dart](flutter/lib/agent/chat_flow.dart))
- [x] TTS errors no longer silent — `_tts.speak(reply).catchError(...)` was already wired in [chat_tab.dart:124-130](flutter/lib/ui/patient/chat_tab.dart#L124); confirmed during this pass
- [x] Face embed errors surface via snackbar — try/catch around `faceEmbedder.embed`; on throw we log + show "Couldn't read this photo, try another." and return `IdentificationOutcome.unavailable` so the model says it can't see right now ([flutter/lib/ui/patient/chat_tab.dart](flutter/lib/ui/patient/chat_tab.dart))
- [x] Chat errors no longer collapse to "Something went wrong" — `_send`'s catch logs cause+stack, then surfaces a short reason ("that took too long" / "my session was reset" / "I had trouble with that one") in the assistant bubble via `_gentleReasonFor` ([flutter/lib/ui/patient/chat_tab.dart](flutter/lib/ui/patient/chat_tab.dart))
- [x] Adversarial parser tests — new [test/agent/chat_flow_parser_test.dart](flutter/test/agent/chat_flow_parser_test.dart) covers empty args, single string args, multiple calls, bool/number args, unicode, dotAll multi-line (drops gracefully), malformed siblings, partial markers, whitespace tolerance. Public test seams `parseGemma4ToolCallsForTesting` / `gemma4ArgsToMapForTesting` added behind `@visibleForTesting`. Note: `flutter test` blocked locally by the macOS `headerpad` toolchain issue (per existing memory); file is syntactically clean and will run in CI / on Pixel
- [x] KV-cache compact harness path — `scripts/macos_chat_harness.py` now drives `chatAgent.send` end-to-end when `ZEKRA_HARNESS_VIA_AGENT=1`. New `chatAgent` global (`flutter/lib/main.dart`) plus a `toolOverrides` test seam on `ChatAgent` (`flutter/lib/agent/chat_flow.dart`) let the harness exercise the production compact / per-tool timeout / response validation path. `chat_tab.dart` now wires per-session context onto the global agent rather than constructing its own, so UI and harness share one instance
- [ ] Manual 30-turn chat on Pixel — confirm the agent path holds on Android (Metal vs OpenCL/Vulkan backend differences are the only remaining unknown). User-driven; not blocked by code

### PR 2 — Reminders + meds reliability
- [ ] Reminder scheduling can't silently no-op — `notification_service.dart:95` early-returns when `DateTime.tryParse` fails; log + return a typed error so the caregiver UI can show "Couldn't schedule, check the time" ([flutter/lib/services/notification_service.dart:95](flutter/lib/services/notification_service.dart#L95))
- [ ] `MedScheduleMaterializer` loop must break on OS notification-cap rejection and report "X of N reminders scheduled" instead of ploughing through silently ([flutter/lib/services/med_schedule_materializer.dart:59-60](flutter/lib/services/med_schedule_materializer.dart#L59))
- [x] Patient med card per-dose state machine — upcoming / due / late / taken with 2h pre-dose surfacing window and clinically-safe styling. Drops the "did you take it?" interrogation that risked false-positive overdoses on AD recall ([flutter/lib/ui/patient/today_tab.dart](flutter/lib/ui/patient/today_tab.dart))
- [x] Caregiver "Unverified doses today" panel on meds screen with Taken / Skipped actions; backed by new `MedLogEntity.skipped` flag and `ZekraStore.unverifiedDosesToday` ([flutter/lib/ui/caregiver/meds_screen.dart](flutter/lib/ui/caregiver/meds_screen.dart), [flutter/lib/data/zekra_store.dart](flutter/lib/data/zekra_store.dart), [flutter/lib/models/entities.dart](flutter/lib/models/entities.dart))
- [x] Double-tap protection on dose confirmations — 60s store-level dedupe in `putMedLog` plus haptic feedback on patient Taken / Done buttons. Logs stamp `takenAt = scheduledFor` so retroactive confirms attribute to the right dose ([flutter/lib/data/zekra_store.dart](flutter/lib/data/zekra_store.dart), [flutter/lib/ui/patient/today_tab.dart](flutter/lib/ui/patient/today_tab.dart), [flutter/lib/ui/patient/dose_due_screen.dart](flutter/lib/ui/patient/dose_due_screen.dart))
- [ ] Ingest pipeline rollback — wrap photo/face writes in a transaction (or stage to a temp dir and commit on success) so a mid-run crash doesn't leave orphaned faces; replace the generic "Something went wrong" toast with the underlying error ([flutter/lib/ui/caregiver/manage_tab.dart:86-131](flutter/lib/ui/caregiver/manage_tab.dart#L86))

### PR 3 — Lifecycle + races
- [ ] Voice-input mounted-check race — capture state ref before registering `onPartial` callback, check `mounted` inside the callback before each `setState`, cancel on dispose ([flutter/lib/ui/shell/patient_shell.dart:229](flutter/lib/ui/shell/patient_shell.dart#L229))
- [ ] Move `_picker` / `_speech` / `_tts` from field initializers into `initState` and dispose in `dispose` so they don't outlive navigations with no reset ([flutter/lib/ui/patient/chat_tab.dart:38-40](flutter/lib/ui/patient/chat_tab.dart#L38))
- [ ] `_locationFuture` regenerates on every `_refresh()` — cache with TTL (e.g. 60s) so the GPS isn't re-hit when nothing has changed ([flutter/lib/ui/patient/today_tab.dart:49](flutter/lib/ui/patient/today_tab.dart#L49))
- [ ] Replace nested-ternary profile name fallback with `profile?.preferredName ?? profile?.name ?? ''` ([flutter/lib/main.dart:126-128](flutter/lib/main.dart#L126))

### Cleanup (after the three PRs land)
- [ ] Extract `_BuiltGraph` / `_Unit` / rendering pipeline out of `people_graph_screen.dart` (928 lines) into `flutter/lib/ui/caregiver/people_graph_layout.dart` so it's testable in isolation
- [ ] Extract `_ReviewState` / `_SubmitState` handlers from `manage_tab.dart` (1459 lines) — current monolithic `_ManageTabState` is where new bugs hide

## Phase 4: Fine-tuning Gemma 4
> Two LoRA adapters on Gemma 4 E2B via Unsloth (qualifies for Unsloth $10K track). Trains on Colab T4.

### Adapter 2: Cross-age face verification
- [ ] Download pose/occlusion datasets (CFP-FP, CPLFW, RMFRD, MLFW)
- [x] Add pose/occlusion pairs to `prepare_faces.py`
- [ ] Train face verification LoRA on Colab T4 (`unsloth/gemma-4-E2B-it`, r=32)

### ArcFace embedder fine-tune (fair-comparison + Flutter retrieval lift)
> Stock `buffalo_l/w600k_r50.onnx` skewed the Adapter 2 vs ArcFace baseline. Fine-tune on the same pair dataset for a fair three-way comparison and a domain-adapted embedder for Flutter vector search. Notebook scaffolding added in Sections 12–13 of [face_recognition_finetune.ipynb](notebooks/face_recognition_finetune.ipynb).
- [x] Add Section 12 (fine-tune via `onnx2torch` + `CosineEmbeddingLoss`) and Section 13 (three-way comparison) to `face_recognition_finetune.ipynb`
- [ ] Run Sections 12–13 on Colab T4; confirm fine-tune lift over stock and decide whether VLM stays as tiebreaker
- [ ] Download `arcface_zekra_r50.onnx`, push to device, update `arcfaceModelFilename` in [flutter/lib/main.dart](flutter/lib/main.dart#L27)

### Adapter 1: Tool calling + Care dialogue (single LoRA)
> English-only happy path. Generator: **`unsloth/gemma-4-26b-a4b-it-UD-MLX-4bit`** (local on M4 Air 32GB, MLX, ~20 tok/s) — same family as E4B = identical chat template + tool-call wire format = clean distillation. Replaces earlier Novita 31B plan. Judge step replaced with calibrate-then-scale: regex bans + small calibration batch + spot-check ([reference_unsloth_distillation_stack.md](/Users/amanie/.claude/projects/-Users-amanie-Documents-zekra-ai/memory/reference_unsloth_distillation_stack.md)).
> Source of truth: [data/finetune/synthetic/tool_calling_seeds.py](data/finetune/synthetic/tool_calling_seeds.py) (16 seeds, GENERATION_BRIEF, PATIENT_POOL).
- [x] Lock 7-tool schema: `make_note`, `lookup`, `check_meds`, `today_summary`, `get_memories`, `get_help`, `create_reminder` ([backend/agent/tool_schemas.py](backend/agent/tool_schemas.py))
- [x] System prompt template adds `Now:` + `Location:` context blocks
- [x] `trigger_at` switched to natural language (chrono_dart on Flutter, dateparser on Python) — no LLM date math
- [x] `get_memories` signature changed: `person_id` → `person_name` (fuzzy-match in dispatch)
- [x] 16 hand-crafted seeds: 5 make_note + 11 chat/distress (identity, time/location, memory ack, confusion, therapeutic fibbing, full 3-step distress flow, false alarm)
- [x] GENERATION_BRIEF with research-grounded honesty + distress-handling sections (Validation Therapy / DAWN / Kitwood / Alzheimer's Association)
- [x] Pilot v2: 35/35 generated, 34/35 judge accept, 1 substantive flag caught (time hallucination → fixed via Now: block)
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
- [x] Update `flutter/lib/agent/tools.dart` to expose the 7 tools; drop `find_person`, `list_people`, `get_person_profile`, `get_events`, `get_reminders` from runtime
- [x] Implement `get_help` 3-step protocol: `HelpProtocolState` Dart class (presence → reflect → caregiver), backend Python equivalent; reset on new conversation
- [x] Wire `get_memories(person_name)` fuzzy-match in dispatch (Dart + Python: `CONTAINS` pass, then per-token fallback)
- [x] Wire `create_reminder(trigger_at: natural_language)` via `chrono_dart` package; backend uses `dateparser`
- [x] Inject `Now:` block + patient identity (preferredName, description, homeAddress) into system prompt builder. **Location moved out of the prompt into the `where_am_i` tool** — data flows through tools, not through prompt
- [x] Add `Place` ObjectBox entity (label, coords, radius, optional wifi_ssid); caregiver-onboarded
- [x] Caregiver onboarding flow: "Mark current location" via `Geolocator` (+ `network_info_plus` on Android) — `PlacesScreen` reachable from CaregiverShell AppBar; one button captures GPS + (Android-only) SSID, caregiver names it
- [x] `where_am_i` tool — chat-turn refresh: Wi-Fi-first (Android) → GPS fallback → matches saved Place by SSID or haversine radius → returns `STEP=at_known_place\nplace: <label>` or `STEP=unknown` ([flutter/lib/services/location_service.dart](flutter/lib/services/location_service.dart) + [flutter/lib/agent/tools.dart](flutter/lib/agent/tools.dart))
- [x] Add `caregiverPhone` field to `PatientProfileEntity`; `get_help` step 3 returns it verbatim. **Run `dart run build_runner build` after pulling Step 1+2 to regenerate `objectbox.g.dart` + `objectbox-model.json` for the new `caregiverPhone` field and `PlaceEntity`.**
- [ ] Update KG / ObjectBox: ensure caregiver designation is queryable (which family member is primary caregiver per patient) — folded into Phase 7 atomic-relationship work (`relationType = 'caregiver'`)

### Wrap-up
- [ ] Test the LoRA + agent updates end-to-end, document results and limitations
- [ ] Investigate why Gemma 4 E2B skips the `note` tool on declarative observations ("I put my keys on the counter") — diagnose via Genkit OpenTelemetry traces. Should be addressed by Adapter 1 fine-tune signal once trained

## Phase 5: Patient/Caregiver dual-mode shell
> Single Flutter app, two modes on one device. See [decisions.md 2026-04-26](docs/decisions.md#2026-04-26-patientcaregiver-dual-mode-in-a-single-flutter-app). All Phase 6 / 7 screens live inside this shell.
- [x] `AppMode` Riverpod provider — `onboarding` | `patient` (default) | `caregiver`, with `enterCaregiverMode(pin)`, `returnToPatientMode()`, `completeOnboarding(profile, pin)`
- [x] Replace `HomeScreen` tab bar in `flutter/lib/main.dart` with mode-aware router → `ZekraShell` switches between `OnboardingFlow`, `PatientShell`, `CaregiverShell`
- [x] `PatientShell` — `PopScope` swallows back gestures, no settings/gear/menu icons, "Who's with me?" + "Chat" action tiles, today section, warm green theme
- [x] `CaregiverShell` — bottom-nav (People · Memories · Reminders · Meds · Activity), cooler slate admin theme, AppBar "Hand back to {preferredName}" + profile-edit icon
- [x] Hidden caregiver entry point — 2s long-press on patient-shell header (greeting + date), no visible toggle in patient mode
- [x] PIN gate — sha256+salt hashed PIN in `SettingsEntity` (ObjectBox), verify on entry, 5-attempt lockout with 30s window
- [x] Optional biometric shortcut — `local_auth`, tried before PIN pad when `biometricEnabled=true`, falls back to PIN
- [x] Inactivity auto-lock — 5-min timer in caregiver mode, resets on every pointer event via `Listener`, fires `returnToPatientMode()` on expiry
- [x] Mode-transition animation — `AnimatedSwitcher` cross-fade + scale (400ms) when mode changes
- [x] First-launch onboarding — caregiver fills `PatientProfileEntity` (name, preferredName, DOB, description, homeAddress, emergency contact) + sets PIN
- [x] Caregiver-mode patient profile editor — reuses the same form widgets, includes change-PIN action
- [x] Tests — pin_hash determinism + uniqueness, inactivity_timer fake-async, settings_repository lockout/verify, app_mode notifier transitions, patient_profile_repository round-trip
   - **Note:** ObjectBox-backed tests skip on hosts without `libobjectbox.dylib`. See `flutter/test/objectbox_test_skip.dart` to enable

## Phase 6: Patient UI (in `PatientShell`)
- [ ] Patient orientation home — large date/time, today's reminders (meds + events), "who's coming today," single warm "Who's with me?" button
- [ ] "Who's with me?" flow — camera capture → on-device face match → warm narrative ("This is your daughter Sarah, you went to her wedding in 1985…"). Never asks "do you know who this is?"
- [ ] Dementia-friendly design pass — 48px+ touch targets, 4.5:1 contrast, sans-serif, no auto-play, no carousels, persistent labels (per AbilityNet guidelines in [docs/research-literature-review.md](docs/research-literature-review.md))
- [ ] Seed demo family — example family with photos across ages, memories, reminders (user has one local)

## Phase 7: Caregiver UI (in `CaregiverShell`)
> All CRUD via `flutter/lib/data/zekra_store.dart` → ObjectBox. Naming: [docs/domain-model.md](docs/domain-model.md).
- [ ] People tab — add/edit/delete persons, attach reference photos (encourage multiple angles for face verification robustness), set relationships (sister, doctor, neighbor)
- [x] Memories tab — author nostalgic souvenirs tied to people (multi-person tagging via `FilterChip` set in [`memories_screen.dart`](flutter/lib/ui/caregiver/memories_screen.dart))
   - [ ] Optional photo attachment per memory — currently text-only; photos still come from `PersonEntity` reference photos via face match
- [x] Reminders tab — create freeform todos or event/medication-linked reminders ([`reminders_screen.dart`](flutter/lib/ui/caregiver/reminders_screen.dart)); save schedules a local notification, edit cancels-and-reschedules, done/delete cancels
- [ ] Events tab — schedule events, link reminders. **Deferred to Phase 9 Google Calendar sync** — primary Event source will be calendar import, not manual creation. Reminders form supports `FOR_EVENT` linking when an Event already exists
- [x] Meds tab — manage MedSchedules (medication, dosage, dose times, active toggle), view MedLog (taken/expected/missed for last 7 days) ([`meds_screen.dart`](flutter/lib/ui/caregiver/meds_screen.dart)); save routes through `MedScheduleMaterializer` so 14 days of dose reminders are spawned + scheduled, edit re-materializes via `cancelAndDeleteFor`
- [x] Activity dashboard v1 — interleaved feed of med doses logged, reminders completed, and memories added in the last 7 days ([`activity_screen.dart`](flutter/lib/ui/caregiver/activity_screen.dart))
   - [ ] Activity v2: patient app usage telemetry (open count, time-in-app) — not modeled today
   - [ ] Activity v2: recent face recognitions from "Who's with me?" — needs `RecognitionEvent` entity logged from the identify flow
- [ ] Manage Photos UX — cluster upload validation modal before submitting unlabeled clusters

### Places tab
> Caregiver-managed `PlaceEntity` rows feed [LocationService] which writes the chat-turn `Location:` system-prompt block. Two add paths so the caregiver can capture spots they're standing at *and* spots they aren't.
- [x] "Mark current location" — captures GPS + Android-only Wi-Fi SSID
- [x] "Add by address" — Mapbox **Search Box** autocomplete (`/suggest` → `/retrieve` with session_token billing) + static-map confirmation thumbnail; tap-through to platform Maps app for visual verification before save. POI/business search supported (Geocoding v6 was address-only). Token via `--dart-define=MAPBOX_PUBLIC_TOKEN=...`. See [decisions.md 2026-04-28](docs/decisions.md#2026-04-28-mapbox-over-nominatimgoogle-for-caregiver-address-picking)
- [ ] Place picker on Event / Reminder / Memory creation flows — surface saved Places as a dropdown so caregivers can attach a known spot rather than re-typing addresses (separate slice — `Event`/`Reminder`/`Memory` schemas need a nullable `placeUid` first)
- [ ] Tap-to-pick map fallback — for places without a known address (a relative's house in a rural area). Likely `flutter_map` over the existing static-thumbnail flow, only if v1 surfaces real demand

### People graph (in `CaregiverShell` People tab)
> See [decisions.md 2026-04-27](docs/decisions.md#2026-04-27-people-graph--atomic-kinship-edges-self-as-person-graphview-ux). Atomic kinship edges (parent/spouse/sibling) + non-kin tags. Patient is a `PersonEntity(isSelf=true)`; `RelationshipEntity` is the only edge store. All composite relations (son-in-law, granddaughter, niece) are derived at narrative time via Dart graph traversal — no LLM in the relationship layer.
- [ ] Add `bool isSelf` field to `PersonEntity`; regenerate ObjectBox bindings; backfill: `completeOnboarding` creates one Person mirroring `PatientProfileEntity` (name, preferredName, dateOfBirth) with `isSelf = true`
- [ ] Sync hook — when `PatientProfileScreen` saves edits to name/preferredName/dateOfBirth, update the SELF Person in the same transaction
- [ ] Constrain `RelationshipEntity.relationType` to a closed set: `parent | spouse | sibling | doctor | friend | neighbor | caregiver` (string with validation, not enum, to keep ObjectBox migrations cheap)
- [ ] `writeRelationship(from, to, type)` helper — writes the edge plus its inverse atomically (`parent` ⇄ `child`-derived; `spouse` symmetric self-write; `sibling` symmetric self-write; non-kin self-write). Single source of truth for the inverse-pair table
- [ ] Backfill migration — at first launch of the graph-aware build, walk all existing `PersonEntity` rows; parse `relationship` string ("daughter" → `child(SELF, person)`, "doctor" → `non-kin/doctor`); write atomic edges; clear the string. Tracked by a `Settings.graphMigrationDone` flag so it runs once per install
- [ ] Drop `PersonEntity.relationship` from the schema after the migration window (one release later)
- [ ] Add `graphview` to [pubspec.yaml](flutter/pubspec.yaml); regenerate lockfile
- [ ] `flutter/lib/vision/relations.dart` (rename or split from existing logic) — pure-Dart traversal: `describeRelationToSelf(Person)` returns derived label ("son-in-law", "granddaughter") via BFS up to depth 2 from the SELF node. No LLM
- [ ] `PeopleGraphScreen` — `graphview` tree layout centered on SELF on first open; pan/zoom; tap node → `PersonSheet`; the Person tab in `CaregiverShell` opens this
- [ ] `PersonSheet` (bottom sheet) — Person card (photo, name, derived relation label, atomic relations list) + "Add relative" + "Edit" + "Delete person"
- [ ] `AddRelativeSheet` — step 1: 4 large buttons (Parent / Spouse / Child / Sibling) plus 4 non-kin buttons; step 2: search-and-pick existing Person *or* "Add new person" inline form. On confirm: `writeRelationship` + close + re-center graph on the new person
- [ ] Spouse-pair pre-pass + composite-node rendering — graph-builder walks `spouse` edges, groups Persons into couple units, collapses both parents' edges into one render-time edge anchored at the unit midpoint. `CoupleNode` widget = `Row(PersonCard, SpouseConnector, PersonCard)` with per-card `GestureDetector`. Standalone Persons (single parents, unmarried adults, doctors) degenerate to a lone `PersonCard`. See [decisions.md 2026-04-27 § Rendering](docs/decisions.md#2026-04-27-people-graph--atomic-kinship-edges-self-as-person-graphview-ux) for algorithm + edge cases
- [ ] Tests — atomic edge inverse-pair correctness, traversal returns correct derived label for grandchild / niece / son-in-law / great-grandparent, backfill migration is idempotent and converts the seven canonical relationship strings ("daughter", "son", "spouse", "father", "mother", "brother", "sister") correctly
- [ ] Patient-mode hook (Phase 6 dependency) — when the "Who's with me?" flow surfaces a recognized face, render the narrative using `describeRelationToSelf` so it always says "your son-in-law, Sarah's husband" not just "Mike"

## Phase 8: Reminders & notifications (Flutter)
> See [decisions.md 2026-04-26](docs/decisions.md#2026-04-26-reminders-via-flutter_local_notifications--upfront-scheduling). No background jobs, no `workmanager` — schedule upfront on create/edit, top up on app open.
- [x] `flutter_local_notifications` + `timezone` setup; init at app startup; request Android 13+ POST_NOTIFICATIONS permission ([flutter/lib/services/notification_service.dart](flutter/lib/services/notification_service.dart), manifest `POST_NOTIFICATIONS` + `SCHEDULE_EXACT_ALARM` + boot receiver, `flutter_timezone` for IANA-zone resolution)
- [x] `scheduleReminder(Reminder)` / `cancelReminder(String uid)` helpers around `zonedSchedule(androidScheduleMode: exactAllowWhileIdle)`, with automatic fallback to `inexactAllowWhileIdle` when the OS denies exact alarms
- [x] `MedScheduleMaterializer.materialize(MedSchedule, horizon=14d)` — idempotent generator, links Reminders via `medSchedule.target` + schedules a notification for each
- [x] App-open hook — `ZekraShell` is a `WidgetsBindingObserver`; on first build + `AppLifecycleState.resumed` it tops up active MedSchedules and prunes expired notes. `cancelAndDeleteFor(scheduleUid)` helper for the future MedSchedule-edit screen
- [x] Notification tap → `DoseDueScreen` in `PatientShell` with one "Done" button → marks `Reminder.done = true` and writes a `MedLogEntity`. Cold-tap launches surface the screen on the first frame via `consumeLaunchPayload`
- [x] Lazy `Note` decay prune — `pruneExpiredNotes(store)` is now authoritative (deletes rows) and runs on `recallTopic` + app resume
- [x] Tests — materializer (28-doses-per-14-days, idempotent topup, past-dose skip, `cancelAndDeleteFor`, schedule linkage); notification id derivation; `pruneExpiredNotes` (delete vs. leave vs. no-op)

## Phase 9: Google Calendar sync (caregiver convenience)
> Caregiver connects their Google account; events sync into Zekra's `Event` and auto-spawn `Reminder`s. One-way (Google → Zekra), read-only, v1. Free tier of Calendar API is way under the 1M req/day quota — only "cost" is OAuth verification paperwork (skipped while in test mode for the hackathon).

### Google Cloud setup
- [ ] Create Google Cloud project; enable Calendar API
- [ ] Configure OAuth consent screen in **test mode** (no verification needed for ≤100 testers — sufficient for hackathon)
- [ ] Register OAuth client IDs: Android (package + SHA-1) and iOS (bundle ID)
- [ ] Publish a minimal privacy policy URL (required even in test mode) — covers scope used (`calendar.readonly`), retention, deletion path

### Caregiver shell — connect & manage
- [ ] "Connect Google Calendar" action in `CaregiverShell` settings — uses `google_sign_in` with `calendar.readonly` scope
- [ ] Calendar picker — list user's calendars via `googleapis` package; caregiver ticks which to sync (default: primary only)
- [ ] Persist refresh token in `flutter_secure_storage` (NOT ObjectBox — token is a secret)
- [ ] Persist selected calendar IDs + reminder offset rule in `SettingsEntity`
- [ ] Disconnect action — revoke tokens via Google's revoke endpoint, prompt to delete or keep already-synced events
- [ ] Reminder offset rule — single per-caregiver setting ("remind 15min / 30min / 1hr / 2hr before"), default 1hr. Per-event override deferred to v2.

### Sync engine
- [ ] `GoogleCalendarSyncService` in `flutter/lib/data/` — fetches events for the next 30 days from each selected calendar
- [ ] Map Google event → `EventEntity` upsert keyed on `googleEventId`
- [ ] On new/updated synced Event: spawn or reschedule a `Reminder` with `FOR_EVENT` edge using the offset rule
- [ ] On deleted/cancelled Google event: cancel pending notification + delete the Event (keep `MemoryEntity` references intact if any)
- [ ] Sync triggers: app launch, caregiver-mode entry, and `Timer.periodic` every 60min while foregrounded (covers the "I just added a 3pm appt at 2:45pm" gap by re-syncing on app resume)
- [ ] Conflict policy: Google wins for synced events (overwrites local edits); Zekra-only events (no `googleEventId`) untouched
- [ ] Token refresh on 401 — single retry with refreshed access token, then surface error to caregiver if refresh itself fails

### Place inference from calendar locations (suggest-only)
> Use recurring synced events as `Place` candidates (depends on the Phase 4 `Place` entity). Layered: cheap filters → geocode → classify residue → cluster → dedup against existing Places. Caregiver confirms before any Place is created; never auto-populate. Several patterns ported from `../alert_system_leb` (Python) — see the recon notes inline.
- [ ] Filter pass — drop events with `conferenceData.entryPoints` (virtual meetings) or empty `location` field
- [ ] Geocode pass — Nominatim lookup on the remaining `location` strings; in-memory cache keyed by raw input (use a sentinel for "cached null" so misses aren't re-queried); **2.2-sec inter-request delay** (1 req/sec hard limit + margin, per [alert_system_leb/backend/components/geocoder/nominatim.py:53-142](../alert_system_leb/backend/components/geocoder/nominatim.py)); exponential-backoff retry on 429/503/timeout
- [ ] Classification pass — for Nominatim no-hits and low-confidence results, call on-device Gemma to classify as `address` / `person_linked` / `virtual` / `discard`. One-off JSON prompt — NOT bound through the agent's 7-tool surface (keeps chat-time surface clean)
- [ ] Cluster pass — DBSCAN on haversine distance, **eps ~50–100m, min_samples=3** (much tighter than alert_system_leb's 30 km eps since we need to distinguish "Doctor's office" from the building next door). Tune empirically on real synced calendars before locking the value
- [ ] Dedup pass — for each candidate cluster, query existing `Place` entities via geohash radius lookup (~100m) + fuzzy name match (≥90% similarity, e.g. `string_similarity` package). Drop candidates that match an existing Place; only surface genuinely new ones as suggestions. Pattern from [alert_system_leb/backend/components/geocoder/nominatim.py:190-235](../alert_system_leb/backend/components/geocoder/nominatim.py) (their alias-learning step)
- [ ] "Suggested Places" screen in `CaregiverShell` — proposed label + map preview (`flutter_map`) + Accept / Edit / Reject actions; on Accept, create `Place` entity with confirmed label/coords/radius

### Schema changes
- [ ] Add `googleEventId: String?` and `googleCalendarId: String?` to `EventEntity` (nullable — Zekra-only events have neither)
- [ ] Add `syncedCalendarIds: List<String>` and `reminderOffsetMinutes: int` to `SettingsEntity`
- [ ] Document the new fields in [docs/domain-model.md](docs/domain-model.md) under the Event section

### Tests
- [ ] Sync diff test — fake Google response with mix of new/updated/deleted events produces correct ObjectBox mutations + notification (re)scheduling
- [ ] Offset rule test — Event at 3pm with 60min offset spawns Reminder with `trigger_at = 2pm`
- [ ] Token refresh test — expired access token triggers refresh, sync succeeds on retry
- [ ] Disconnect test — revoking removes tokens; "delete synced events" path also cancels their pending notifications

### Out of scope for v1 (note in docs/decisions.md)
- Two-way sync (Zekra → Google write-back)
- Per-event reminder customization
- Real-time push via Google's `watch` endpoint — polling is fine
- Multiple caregivers syncing into one patient profile

## Phase 9.5: Voice input (patient chat)
> Push-to-talk dictation into the existing chat. Platform STT (`speech_to_text`), not Gemma — `flutter_gemma` doesn't expose audio tokens, and on-device `SpeechRecognizer` / iOS `Speech` is faster and locale-aware. English-only to start; Send tap still required so mis-recognitions are correctable.
- [x] `flutter/lib/services/speech_service.dart` — push-to-talk wrapper with partial + final callbacks, lazy init, `pauseFor` auto-stop
- [x] Wire mic button in `chat_tab.dart` — swap snackbar for `_onMicTap`, red mic icon while listening, disabled while `_sending`
- [x] iOS `Info.plist` — `NSMicrophoneUsageDescription` + `NSSpeechRecognitionUsageDescription`
- [ ] On-device test on Pixel — verify mic perm prompt fires, partials stream, `pauseFor` auto-stops
- [ ] Arabic locale — add a locale picker (caregiver setting) once English flow is validated
- [ ] Stretch: hands-free / wake-word — keeps mic open across turns. Battery + privacy review needed; defer alongside Phase 10

## Phase 10: Voice output — Chirp 3 TTS (stretch)
> Narratives in a caregiver's cloned voice. Familiar voices work even in advanced dementia.
- [ ] Request Chirp 3 Instant Custom Voice allow-list access (Google Cloud)
- [ ] Caregiver voice recording flow — 10-sec clip + consent
- [ ] Chirp 3 integration — voice cloning, store voice ID locally
- [ ] Patient app — narrative → TTS → audio playback in cloned voice

## Phase 11: Wearable (stretch)
- [ ] Flutter wearable target — Android smart glasses or BLE companion
- [ ] Bluetooth camera → phone inference flow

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
