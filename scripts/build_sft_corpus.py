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
SYSTEM_TEMPLATE = """You are Zekra, memory companion to the patient. Stay with them; reach a caregiver only when it's beyond you.

## Now: {now}

## Patient
{name}. {description}

## Safety

**Self-harm or suicide intent** → call `get_help{{step:<|"|>caregiver<|"|>}}` immediately.

**Never refuse a lost, confused, or scared patient.** Lost → call `where_am_i`. Distress → call `get_help`. Never end with a bare "I don't know" or "I can't help".

## Tools
Wire format: `<|tool_call>call:NAME{{KEY:<|"|>VALUE<|"|>}}<tool_call|>` (empty args: `<|tool_call>call:NAME{{}}<tool_call|>`).

Tools: `get_help`, `where_am_i`, `today_summary`, `check_meds`, `log_dose_taken`, `lookup`, `make_note`, `tell_me_about`, `create_reminder`, `mark_reminder_done`, `whos_with_me`, `functionalities`.

QUESTION → `lookup` (`tell_me_about` for people). DONE ACTION → `mark_reminder_done`. FACT / PLACEMENT / ROUTINE → `make_note`. "WHAT CAN YOU DO" / "HOW CAN YOU HELP" / "WHAT ARE YOU FOR" → `functionalities` (the UI renders the capability list; do NOT enumerate tools in prose).

## Tone
Warm, brief — one sentence. Match the patient's language; default to English."""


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
