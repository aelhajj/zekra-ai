# TODO — Zekra

> **Owner:** amanie
> **Deadline:** May 18, 2026 (22 days remaining as of 2026-04-26)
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
- ~~Embedding model upgrade — InsightFace `buffalo_sc` → `buffalo_l` (top-1 70% → 73%)~~

## Phase 4: Fine-tuning Gemma 4
> Two LoRA adapters on Gemma 4 E2B via Unsloth (qualifies for Unsloth $10K track). Trains on Colab T4.

### Adapter 2: Cross-age face verification
- [ ] Download pose/occlusion datasets (CFP-FP, CPLFW, RMFRD, MLFW)
- [x] Add pose/occlusion pairs to `prepare_faces.py`
- [ ] Train face verification LoRA on Colab T4 (`unsloth/gemma-4-E2B-it`, r=32)

### Adapter 1: Tool calling + Care dialogue (single LoRA)
> English-only happy path. Generator: Gemma 4 31B (Novita). Judge: single Gemini 2.5 Flash with thinking. All-Zekra synthetic — care_dialogue at scale dropped (Synthetic Therapy "Alex" pollution at 36% + dementia-care patterns differ from generic counseling).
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
- [ ] Expand tool-calling scenarios from 5 to 10 per tool (target: ~1,000 examples)
- [ ] Generate ~1,000 chat examples (greetings, identity, confusion, distress)
- [ ] Hand-inspect 10% of synthetic output before training
- [ ] Train single combined LoRA on ~2,000 Zekra-specific examples

### Agent updates for new tool surface
> Flutter Dart agent must match the 7-tool schema in `backend/agent/tool_schemas.py` (Python copy is source of truth for both backends).
- [ ] Update `flutter/lib/agent/tools.dart` to expose the 7 tools; drop `find_person`, `list_people`, `get_person_profile`, `get_events`, `get_reminders` from runtime
- [ ] Implement `get_help` 3-step protocol: `HelpProtocolState` Dart class (presence → reflect → caregiver), backend Python equivalent; reset on new conversation
- [ ] Wire `get_memories(person_name)` fuzzy-match in dispatch
- [ ] Wire `create_reminder(trigger_at: natural_language)` via `chrono_dart` package; backend uses `dateparser`
- [ ] Inject `Now:` + `Location:` blocks into system prompt builder; runtime fills from clock + place inference
- [ ] Add `Place` ObjectBox entity (label, coords, radius, optional wifi_ssid); caregiver-onboarded
- [ ] Caregiver onboarding flow: "Mark current location as Home" / "Add caregiver office" using `Geolocator` (+ `network_info_plus` on Android)
- [ ] Location inference at chat-turn start: Wi-Fi-first (Android) → GPS fallback → fills `Location:` line, defaults to `unknown`
- [ ] Add `caregiverPhone` field to `PatientProfileEntity`; `get_help` step 3 returns it verbatim
- [ ] Update KG / ObjectBox: ensure caregiver designation is queryable (which family member is primary caregiver per patient)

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
- [ ] Memories tab — author nostalgic souvenirs tied to people, optional photos
- [ ] Reminders tab — create freeform todos or event/medication-linked reminders
- [ ] Events tab — schedule events, link reminders
- [ ] Meds tab — manage MedSchedules (dose times, dates), view MedLog (taken/pending/missed)
- [ ] Activity dashboard — patient app usage, recent recognitions, adherence summary
- [ ] Manage Photos UX — cluster upload validation modal before submitting unlabeled clusters

## Phase 8: Reminders & notifications (Flutter)
> See [decisions.md 2026-04-26](docs/decisions.md#2026-04-26-reminders-via-flutter_local_notifications--upfront-scheduling). No background jobs, no `workmanager` — schedule upfront on create/edit, top up on app open.
- [ ] `flutter_local_notifications` + `timezone` setup; init at app startup; request Android 13+ POST_NOTIFICATIONS permission
- [ ] `scheduleReminder(Reminder)` / `cancelReminder(int id)` helpers around `zonedSchedule(androidScheduleMode: exactAllowWhileIdle)`
- [ ] `materializeMedSchedule(MedSchedule, days=14)` — generates `FOR_MEDICATION`-linked Reminders + schedules a notification for each
- [ ] App-open hook — top up the rolling 14-day window for active `MedSchedule`s; cancel + reschedule on edit
- [ ] Notification tap → deep-link to a calm "Time to take your blue pill" screen in `PatientShell` with one "Done" button → marks `Reminder.done = true`
- [ ] Lazy `Note` decay prune in `flutter/lib/memory/recall.dart` on query + app open (no scheduler)
- [ ] Tests — `materializeMedSchedule` with fake clock produces expected dose times, cancel-on-edit removes pending notifications, lazy decay deletes expired notes

## Phase 9: Voice output — Chirp 3 TTS (stretch)
> Narratives in a caregiver's cloned voice. Familiar voices work even in advanced dementia.
- [ ] Request Chirp 3 Instant Custom Voice allow-list access (Google Cloud)
- [ ] Caregiver voice recording flow — 10-sec clip + consent
- [ ] Chirp 3 integration — voice cloning, store voice ID locally
- [ ] Patient app — narrative → TTS → audio playback in cloned voice

## Phase 10: Wearable (stretch)
- [ ] Flutter wearable target — Android smart glasses or BLE companion
- [ ] Bluetooth camera → phone inference flow

## Repo cleanup (not blocking, do before submission)
> Dead code from earlier architecture pivots. Removing makes the repo's story coherent for judges.
- [ ] Delete `runtime/` — abandoned TypeScript PWA with `@kuzu/kuzu-wasm` + MediaPipe; dead since 2026-04-06 Flutter pivot, definitively obsolete after 2026-04-17 full Dart migration
- [ ] Audit `backend/` — keep training data prep (`prepare_faces.py`), eval scripts, and Colab notebooks; delete FastAPI route handlers, Kuzu store, and anything the Flutter app duplicates against ObjectBox

## Phase 11: Submission (May 18, 2026)
- [ ] Record 3-min demo video — open with grandma dedication, "never quiz, just tell" principle, patient orientation home, caregiver-mode handoff (long-press → PIN → edit → hand back), on-device tech credibility (no cloud, photos never leave the phone), dedication card
- [ ] Kaggle writeup (max 1,500 words) — frame as evidence-backed digital life story book; cite Cochrane (Woods 2018), Kitwood, AbilityNet, DAWN Method
- [ ] Deploy demo APK (publicly accessible, sample family data preloaded)
- [ ] Media gallery + cover image
- [ ] Submit
