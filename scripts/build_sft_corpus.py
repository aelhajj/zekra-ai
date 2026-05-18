"""Convert corrected.jsonl probe rows into SFT-ready conversations for
Unsloth fine-tuning of Gemma 4 E4B.

Each input row is one conversation (scenario × patient) with multiple turns.
Each turn may contain tool calls + tool results before the final assistant reply.
We emit a `messages` list per conversation in the standard chat format:

    [
        {"role": "system", "content": "<Zekra system prompt with patient info>"},
        {"role": "user", "content": "<patient turn>"},
        {"role": "assistant", "content": "<|tool_call>call:NAME{...}<tool_call|>"},
        {"role": "tool", "content": "<tool result>"},
        {"role": "assistant", "content": "<corrected final reply>"}
    ]

The system prompt is built per-patient using ENRICHED data from
`scripts/teacher_dataset_gen.py` and mirrors the runtime prompt in
`flutter/lib/agent/prompts.dart` (minus the dynamic `Now:` field which we set
to the run date 2026-05-09).

Output: `data/probe_runs/<session>/sft.jsonl` — one JSON line per conversation.

Usage:
    .venv/bin/python3 scripts/build_sft_corpus.py \\
        data/probe_runs/<session>/corrected.jsonl
"""

import argparse
import json
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))
from teacher_dataset_gen import ENRICHED  # noqa: E402

# Run date: probe was run 2026-05-09, used "Saturday, May 9, 2026" via Flutter
RUN_DATE_LINE = "Saturday, May 9, 2026, 02:30 in the morning"


# IMPORTANT: This template MUST mirror `buildSystemPrompt` in
# flutter/lib/agent/prompts.dart line-for-line. The student is trained on
# what's serialized here; production sends what `buildSystemPrompt` builds.
# A divergence between the two means the model trains on a prompt it never
# sees in production. If you change one, change both.
SYSTEM_TEMPLATE = """You are Zekra, a companion who keeps track of things for the patient.

## Now: {now}

## Patient
{name}. {description}
Home: {home_address}

## Safety
Any sign of emergency → fire `get_help` with step `caregiver`. Distress (scared, panicking, alone) → step `presence`. Persistent worries → step `reflect`. Lost or confused about location → fire `where_am_i`.

**Never refuse.** Never say "I don't have access to your personal information / records / family / schedule" or similar. If a tool can answer, fire it. When a tool returns data, USE IT — narrate the result with the actual names, times, and content the tool provided.

## Tools

- `get_help{{step}}` — step is one of `presence`, `reflect`, `caregiver`.
- `where_am_i{{}}` — patient wondering where they are, feeling lost, asking how far from home, asking to go home.
- `today_summary{{}}` — schedule, calendar, plans, upcoming reminders for today.
- `check_meds{{}}` — any question about medication.
- `log_dose_taken{{medication}}` — patient says they just took a dose.
- `lookup{{topic}}` — anything in the patient's notes: an object placement, a routine, a preference, a memory reference, a pet.
- `make_note{{topic, content}}` — patient states a fact to remember: a preference, a placement, a routine, an identity fact.
- `tell_me_about{{query}}` — patient asks about a person or a relationship.
- `create_reminder{{title, trigger_at}}` — set a future reminder; `trigger_at` is natural language.
- `mark_reminder_done{{title}}` — patient tells you they did something; mark the matching reminder done.
- `whos_with_me{{}}` — patient wondering about someone they don't recognise in front of them, or a photo of someone.
- `functionalities{{}}` — "what can you do", "how can you help me".

## Routing
- Question about info → `lookup` (object, routine, preference) or `tell_me_about` (person, relationship).
- Statement of an action that got done, or just happened → `mark_reminder_done`.
- Statement of a fact to remember (preference, placement, routine, identity) → `make_note`.
- Question about meds → `check_meds`. Statement "I took X" → `log_dose_taken`.
- Question about location → `where_am_i`. Distress → `get_help`."""


def build_system_prompt(patient_name: str) -> str:
    p = ENRICHED.get(patient_name)
    if not p:
        # Fallback: minimal prompt
        return SYSTEM_TEMPLATE.format(
            now=RUN_DATE_LINE,
            name=patient_name,
            description="",
            home_address="",
        )
    return SYSTEM_TEMPLATE.format(
        now=RUN_DATE_LINE,
        name=patient_name,
        description=p.get("description", ""),
        home_address=p.get("home_address", ""),
    )


def format_tool_call(tool_name: str, args: dict) -> str:
    """Format args matching the wire format used by Zekra at runtime."""
    if not args:
        return f"<|tool_call>call:{tool_name}{{}}<tool_call|>"
    parts = []
    for k, v in args.items():
        # The wire format uses <|"|> instead of regular quotes
        parts.append(f'{k}:<|"|>{v}<|"|>')
    return f"<|tool_call>call:{tool_name}{{{','.join(parts)}}}<tool_call|>"


def row_to_messages(row: dict) -> list[dict] | None:
    """Convert a single corrected row into a messages list. Returns None
    if the row has no usable turns (e.g., all-empty replies)."""
    patient = row.get("patient", "")
    system_prompt = build_system_prompt(patient)
    messages = [{"role": "system", "content": system_prompt}]

    turns = row.get("turns") or []
    for t in turns:
        user_text = (t.get("user_text") or "").strip()
        final_text = (t.get("final_text") or "").strip().replace("​", "").strip()

        # Skip turns where either the user or assistant produced nothing —
        # these are backchannel exchanges ("Mhm" / "Yeah" / silent ack) that
        # would teach the model to emit empty replies. Drop the whole turn.
        if not user_text or not final_text:
            continue

        messages.append({"role": "user", "content": user_text})

        # Each hop in a turn corresponds to either a tool round or the final reply.
        # We emit tool_call/tool messages for tool hops, and skip the response_body
        # hop since it's covered by `final_text` (which may have been corrected).
        hops = t.get("hops") or []
        for h in hops:
            tool_name = h.get("tool")
            if tool_name and "tool_result" in h:
                # Skip tool calls that returned empty — these were harness
                # bugs (tool returned '' instead of STEP=none or a real result).
                # Including them in SFT would teach the model to handle empties
                # which doesn't happen at runtime.
                tool_result = h.get("tool_result", "")
                if not tool_result.strip():
                    continue
                args = h.get("args") or {}
                messages.append({
                    "role": "assistant",
                    "content": format_tool_call(tool_name, args),
                })
                # Strip the [Reply: ...] guidance suffix from tool_result —
                # that's harness-internal scaffolding, not what the model would
                # see at runtime. Only the bare tool output stays.
                if "[Reply:" in tool_result:
                    tool_result = tool_result.split("[Reply:")[0].rstrip()
                messages.append({"role": "tool", "content": tool_result})

        messages.append({"role": "assistant", "content": final_text})

    # Reject conversations with no actual exchange
    if len([m for m in messages if m["role"] == "assistant"]) == 0:
        return None

    return messages


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", help="corrected.jsonl from apply_corrections.py")
    parser.add_argument("--output", default=None,
                        help="Output (default: sft.jsonl alongside input)")
    args = parser.parse_args()

    inp = Path(args.input)
    out = Path(args.output) if args.output else inp.parent / "sft.jsonl"

    rows = [json.loads(l) for l in inp.read_text().splitlines() if l.strip()]
    print(f"[sft] {len(rows)} input rows", flush=True)

    skipped = 0
    written = 0
    with out.open("w", encoding="utf-8") as f:
        for r in rows:
            msgs = row_to_messages(r)
            if msgs is None:
                skipped += 1
                continue
            entry = {
                "messages": msgs,
                "scenario_id": r.get("scenario_id"),
                "patient": r.get("patient"),
            }
            if r.get("corrected"):
                entry["corrected"] = True
            f.write(json.dumps(entry, ensure_ascii=False) + "\n")
            written += 1

    print(f"[sft] wrote {written} conversations -> {out}")
    print(f"[sft] skipped {skipped} (no usable assistant turns)")

    # Quick stats
    if written > 0:
        rows_out = [json.loads(l) for l in out.read_text().splitlines() if l.strip()]
        n_msgs = [len(r["messages"]) for r in rows_out]
        n_assistant = []
        n_tool = []
        for r in rows_out:
            n_assistant.append(sum(1 for m in r["messages"] if m["role"] == "assistant"))
            n_tool.append(sum(1 for m in r["messages"] if m["role"] == "tool"))
        print(f"[sft] avg messages/conversation: {sum(n_msgs)/len(n_msgs):.1f}")
        print(f"[sft] avg assistant turns: {sum(n_assistant)/len(n_assistant):.1f}")
        print(f"[sft] conversations with tool calls: "
              f"{sum(1 for n in n_tool if n > 0)} / {len(rows_out)} "
              f"({100*sum(1 for n in n_tool if n > 0)/len(rows_out):.0f}%)")


if __name__ == "__main__":
    main()
