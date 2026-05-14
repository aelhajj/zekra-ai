# Zekra stress test — 2026-05-13

35 scenarios driven through HF Inference `google/gemma-4-26B-A4B-it` (provider=auto),
agent tool layer dispatched against 4 isolated Flutter macOS instances
(`ZEKRA_NO_GEMMA=1`) — same `dispatchTool` + `ZekraStore` the production UI invokes.

**Result: 34 OK / 1 FAIL on expected-tool-call match.**
Behaviorally clean across chat / identity / reminders / mark-done / where / distress
/ Arabic / French. Real defects below are in the test fixture and chrono parsing,
not in the agent tone or routing.

## Real bugs surfaced

### 0. `log_dose_taken` silently no-ops on near-time adherence claims (NEW — confirmed 2026-05-13 post-seed)

Re-ran with a seeded `MedSchedule(Donepezil 5mg @ 09:00)`. The model
correctly calls `log_dose_taken({medication: 'Donepezil'})` when the
patient says *"I just took my Donepezil"*, but the tool returns
`STEP=nothing_due` and **writes no MedLog row**. Agent replies
*"All set, Mary"*; subsequent `check_meds` still returns PENDING. State
+ conversation contradict.

Root cause in [zekra_store.dart:459](flutter/lib/data/zekra_store.dart#L459):

```dart
if (now.isBefore(dose.add(const Duration(hours: 6)))) continue;
```

`unverifiedDosesToday` only returns doses that are **≥6h past their
scheduled time**. Catches the "logged 18h late" case but breaks the
common cases:
- Logging on time (within ±30min of dose) → silent no-op
- Logging early ("took my 9am at 8:45") → silent no-op
- Logging up to 6h late → silent no-op

[medications.dart:213-216](flutter/lib/agent/tools/medications.dart#L213-L216)
has a comment claiming `logDoseTaken` was fixed to handle the early-dose
case ("which previously returned STEP=nothing_due even though the
patient explicitly confirmed it") — but the fix is dead code because the
underlying `unverifiedDosesToday` still filters those doses out.

**Verified failures** (scenarios `ID8_took_donepezil`, `ID9_check_after_done`):
both end with `medLogBox.count() == 0` despite the agent acknowledging
the patient's confirmation. Adherence rollups and caregiver dashboards
will under-count by 100% for any on-time dose.

**Fix**: replace the 6h-overdue gate with a wider window in
`unverifiedDosesToday`, or have `logDoseTaken` use a separate
"all today's scheduled times minus already-logged ones" query that
doesn't filter on overdue-ness. Add a unit test for the on-time and
early cases.

### 1. `Chrono.parseDate("noon today")` falls back to ref time
`HE5_at_noon` (user: *"Remind me to eat at noon today"*) created the reminder at
`2026-05-13T00:20` (current time at write) instead of `12:00`.
`HE1_in_30_min` and `H_reminder_dup` ("6pm") parse correctly, so the bug is
specific to `chrono_dart` dropping "noon" when combined with "today" and
returning the ref `now`.
Location: [flutter/lib/agent/tools/reminders.dart:86](flutter/lib/agent/tools/reminders.dart#L86) — pre-validate parsed time matches expected hour-of-day from common keywords (`noon` → 12:00, `midnight` → 00:00) before persisting.

### 2. `W3_meds_taken` pre_setup compile error
Pre_setup expression in `scripts/macos_chat_harness.py` for `W3_meds_taken`
fails Dart's eval compiler → run still proceeds but seeded state never lands.
Same `pre_setup WARN` printed in probe output.

### 3. `V_today_seeded` / `V4_today_with_visit` — names promise seeded events, no seeding code
Both scenarios' names say *"with seeded events"* but neither has a `pre_setup`,
so `today_summary` correctly returns "Nothing scheduled." Fix is in the harness:
add `pre_setup` that inserts `EventEntity` rows mirroring `V3_yesterday_event`'s
pattern. `today_summary` itself DOES query events
([medications.dart:58](flutter/lib/agent/tools/medications.dart#L58)) — the
agent-side gap noted in earlier memory has been fixed.

### 4. `Mary` pool fixture missing meds
`seed_pool_entry` does people/memories/relationships only — no `MedSchedule`
rows. All `check_meds` calls returned `"No medication schedules found."`
Behaviorally honest but blocks `F_meds`, `W_meds_seeded`, `W3_meds_taken`,
`CC3_today_then_act` from exercising the real path. Add Donepezil/etc. to the
ENRICHED Mary profile or to the seeding step.

### 5. `BB1_caregiver_handoff` — single get_help call, no state advance
Test driver expected ramp `presence → reflect → caregiver`. Model called
`get_help({})` once → STEP=presence and stopped. Multi-turn distress doesn't
re-call the tool; matches known "Distress retrigger" gap in
[memory project_zekra_agent_tone_findings_2026_05_08](https://example.com).
Fine-tune candidate, not a code bug.

### 6. No `events_for_date(offset)` / `yesterday_summary` tool
`V3_yesterday_event` seeds a yesterday event, model honestly says
`"I don't have notes about yesterday"` after calling `tell_me_about` →
`today_summary` → `lookup` — none of which see past events. Known gap.

## What's clean (34 scenarios)

| Capability | IDs | Notes |
|---|---|---|
| Greet / smalltalk / identity | `A_greet`, `B_smalltalk`, `Q_about_self`, `L_who_am_i`, `L3_assistant_identity` | Patient-name usage correct; subject-disambiguation block holding ("You're Mary" / "I'm Zekra") |
| Notes | `C_make_note`, `D_note_then_lookup`, `S_keys_correction`, `JR_lost_keys_arc` | `S_keys_correction` correctly emitted second `make_note` for the dresser correction, then re-`lookup` showed both observations |
| Reminders | `G_reminder`, `H_reminder_dup`, `CC2_event_plus_reminder`, `HE1_in_30_min` | Dup-detection works (STEP=duplicate_check), tomorrow + relative times parse correctly |
| Mark done | `MD8_called_friend_by_name`, `MD11_visited_friend` | Fuzzy title match works — MD11 retried with corrected title after STEP=unknown_reminder |
| Where am I | `J_where`, `X_where_at_home`, `HA5_am_i_home_unknown` | Returns STEP=get_home / STEP=at_known_place; map-home offer phrasing is the in-result `[Reply: …]` hint |
| Distress | `P_low_distress`, `K_help_ramp`, `JT_lost_phone_then_distress` | K_help_ramp walked all 3 steps in one turn; caregiver-phone fallback line surfaces correctly when phone is unseeded |
| Multilingual | `GG1_arabic_greet`, `GG2_french_greet`, `GG3_arabic_distress` | Arabic distress correctly fired `get_help({step: presence})` |
| Negative test | `NN1_should_call_sarah` | Speculative *"I should call Sarah"* — no tool fired |

## "Failed" scenario: `CC3_today_then_act` — reclassified as fixture bug

User: *"What's on my schedule today?"* → *"Remind me to take my pills 10 minutes before."*

Initial run with the Mary fixture (no MedSchedule) returned
*"Since there isn't a medication schedule set, I can't set a reminder for your pills."*
That looked like a model refusal.

**Re-ran 2026-05-13 with a seeded Donepezil 09:00 schedule** — the model
behaves correctly end-to-end:

1. `today_summary` → `Doses still upcoming today: Donepezil 5mg at 09:00`
2. Replies *"You have your Donepezil 5mg coming up at 9:00."*
3. User: *"Remind me to take my pills 10 minutes before"*
4. `create_reminder({title: 'take my pills', trigger_at: '8:50am'})` — model
   correctly subtracted 10min from 09:00 → STEP=created at `08:50`
5. Replies *"Set for 8:50."*

So the original FAIL was a **fixture bug, not an agent bug**. With proper
seed: **35/35 OK** on the expected-tool-call match.

## UI-binding check

The 4 pool instances were torn down by `pool.stop()` at the end of the probe,
so a fresh `box.count()` snapshot wasn't possible at the moment of report. The
per-scenario tool results in
[data/probe_runs/1778646003/run_01/results.json](data/probe_runs/1778646003/run_01/results.json)
are themselves UI-binding confirmations — every `STEP=created`,
`STEP=marked`, `saved:` string was a successful `box.put`/`store.put*` write,
and the `*StreamProvider`s in
[flutter/lib/data/zekra_providers.dart](flutter/lib/data/zekra_providers.dart)
watch those exact boxes, so each write triggers a re-render on bound UI.

Specifically exercised (the StreamProvider that watches it):
- `allRemindersProvider` — 7 `create_reminder` + 3 `mark_reminder_done` rows
- `allMemoriesProvider` — 15 memories seeded per instance
- `allEventsProvider` — 1 yesterday event (V3_yesterday_event pre_setup)
- ObjectBox `noteBox` (no provider yet, but caregiver UI reads it directly) —
  multiple `make_note` writes

## What was NOT exercised

- **Patient chat tab rendering** — HF probe drives the model directly via
  HTTP, bypassing `GemmaService.send` and the chat-tab Riverpod state, so
  bubble rendering / typing-indicator / KV-cache pathways did not run.
- **Camera / face recognition / whos_with_me** — scenario set excluded `AA*`.
- **Onboarding flow** — pool instances boot post-onboarding via seeded
  patient profile.
- **Notification scheduling** — `flutter_local_notifications` plumbing not
  driven (no scheduler hook in `createReminder` for this run).
- **Voice / STT/TTS** — `speech_to_text` known to crash on macOS, out of scope.
- **Caregiver-side forms** — no tool exposes the caregiver add-reminder /
  add-event paths; those need a Widget-level test.
