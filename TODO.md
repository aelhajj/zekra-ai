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

### Adapter 1: Care dialogue
- [ ] Synthetic multilingual Zekra data — 50 English seeds → ~150–200/lang × 10 languages via Gemini Flash → triple LLM-as-judge → ~1.5–2K judged examples (en, ar, es, fr, hi, zh, pt, ja, ko, tr — cultural adaptation, not translation)
- [ ] Combine ~5K filtered therapy + ~2K Zekra synthetic → train care dialogue LoRA

### Wrap-up
- [ ] Test both adapters end-to-end, document results and limitations
- [ ] Investigate why Gemma 4 E2B skips the `note` tool on declarative observations ("I put my keys on the counter") — diagnose via Genkit OpenTelemetry traces. Options: dedicated extraction node, stronger system-prompt examples, or Adapter 1 fine-tune signal

## Phase 5: Patient/Caregiver dual-mode shell
> Single Flutter app, two modes on one device. See [decisions.md 2026-04-26](docs/decisions.md#2026-04-26-patientcaregiver-dual-mode-in-a-single-flutter-app). All Phase 6 / 7 screens live inside this shell.
- [ ] `AppMode` Riverpod provider — `patient` (default) | `caregiver`, with `enterCaregiverMode(pin)` and `returnToPatientMode()`
- [ ] Replace `HomeScreen` tab bar in `flutter/lib/main.dart` with mode-aware router → `PatientShell` or `CaregiverShell`
- [ ] `PatientShell` — `PopScope` swallows back gestures, no settings/gear/menu icons, single-action layout, warm theme
- [ ] `CaregiverShell` — bottom-nav (People · Memories · Reminders · Meds · Activity), denser admin theme, top-right "Hand back to [patient name]"
- [ ] Hidden caregiver entry point — long-press patient-home date corner for 2s → PIN pad. No visible toggle in patient mode
- [ ] PIN gate — hashed PIN in ObjectBox (`Settings` entity), verify on entry, lockout after N wrong attempts
- [ ] Optional biometric shortcut — `local_auth`, falls back to PIN
- [ ] Inactivity auto-lock — 5-min timer in caregiver mode, resets on touch, fires `returnToPatientMode()` on expiry
- [ ] Mode-transition animation — visible handoff so the patient sees the phone become "their" home
- [ ] Tests — PIN verify success/fail, lockout, auto-lock fires, mode switch resets navigator, patient shell rejects back-navigation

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
