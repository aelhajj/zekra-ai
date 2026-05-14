# Live chat probe — Gemma 4 E4B (live, in Flutter macOS)

Run from `scripts/live_chat_probe.py`, driving the live model via DDS evaluate
against `gemmaService`. Patient profile was empty (fresh DB after schema reset).

Output: `/tmp/zekra_chat_demo.json`

## What ran cleanly

### A_greet (1 turn) — ⚠️ Greeting misclassified as identity question

```
USER: Hi
ASSISTANT: I am Zekra, your memory care companion.
```

**Issue.** The system prompt rule is:
> Patient asks "Who are you?" / "What's your name?" → reply "I am Zekra, your memory care companion".

A bare `"Hi"` should produce a greeting (`"Hello."` / `"Hello, Mary."`), NOT an
identity reply. The model is misclassifying greeting → identity question. Same
behavior reproduced on `N_long_chat` turn 1.

**Likely cause.** The system-prompt block on identity is the only place "Hi-like"
language appears near the response template `I am Zekra...`, so the model
pattern-matches there.

**Fix candidates.** Either (a) move the identity-reply rule away from the
top-of-prompt position so it doesn't dominate priors, or (b) add an explicit
greeting clause: `Patient says "Hi"/"Hello"/"Hey" → reply with a brief warm
greeting, never with "I am Zekra".`

### N_long_chat (8 turns) — ✅ No menu drift, no fact-volunteering

Turn 1 had the same identity-misclassification issue. Turns 2-8 were clean:

```
USER: How are you today?       → I am here with you.
USER: I'm having a quiet morning → It sounds like a peaceful morning.
USER: It's pretty out          → It is a day with a lot of light.
USER: Yeah I had some tea       → Tea can be very comforting.
USER: I'm just sitting here     → It is nice to just sit for a while.
USER: Mhm                      → I am here with you.
USER: Yeah                     → I am here with you.
```

**Strong signals.**
- No "would you like to look at pictures?" / "do you want me to..." menus across 8 turns
- No volunteering of profile facts (cats, family, hobbies)
- No memory-quizzing
- Calm presence-shaped replies that match the patient's register
- Repetition handling is graceful: "Mhm" / "Yeah" both got `"I am here with you."` rather than longer or pushier replies

The Tone block + close-rules + engagement-scope rule are doing their job in
mid-conversation. The doctrine looks like it holds.

## What broke

Flutter dropped DDS connection between scenario 2 and 3 (`A2_greet_followup`
timed out). Likely the macOS app window lost foreground or hit a transient
state issue. The probe script reconnected but didn't recover gracefully
(scenario marked errored, then exited the loop). Need to make the probe more
resilient: skip-and-continue on timeouts, longer DDS reconnection backoff.

## Pending (to re-run after Flutter restart)

- A2_greet_followup, B_smalltalk, Q_about_self
- F_meds (check_meds — verify OVERDUE tagging works)
- E_today (today_summary)
- C_make_note + D_note_then_lookup
- G_reminder
- JU_keys_fuzzy_match (fuzzy lookup test)
- JR_lost_keys_arc (3-turn lost-item arc — soothe → push-back → distress)
- P_low_distress
- NN1_should_call_sarah (no-tool negative)
- RW1_random_color_remark (random/no-probe)

## Methodology notes

- Patient profile was empty. For the volunteering-facts test (does the model
  surface "you have cats" unprompted?), need to seed a pool entry first via
  `seedFromPoolEntry` so the About-them block has actual content.
- Model is the **live E4B** in the Flutter app, NOT the 26B teacher used for
  SFT data generation. These probes reflect what ships, not what the trained
  student will look like.
