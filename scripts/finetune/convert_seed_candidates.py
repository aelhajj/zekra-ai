"""Convert existing seed candidates to match the runtime dispatcher format.

The earlier seed-generation pass invented tool-response strings that don't
match what `flutter/lib/agent/tools.dart` actually emits. Two tools are
affected:

- `get_help`  — should return `STEP=presence|reflect|caregiver|map_home`
                with a `Guidance:` line, plus `Caregiver phone: <num>` for
                step 3.
- `create_reminder` — should return `STEP=created\\nReminder set: <title>
                      at <ISO>\\nGuidance: ...`.

Everything else (lookup, get_memories, check_meds, today_summary, make_note)
is left for a separate pass since their dispatcher formats also need
rewriting but the changes are simpler and store-data-driven.

Strategy for get_help:
- Use *call position in the conversation* as the source of truth (1st call
  → presence, 2nd → reflect, 3rd+ → caregiver). The original tool-response
  text is ignored — it was Gemma-invented.
- First-call override: if "map" appears in the original tool response or
  the assistant reply, tag as map_home (the Gemma generator was clearly
  reasoning about the close-to-home GPS case).
- For STEP=caregiver, look up the patient's `caregiver_phone` from
  PATIENT_POOL via the system prompt.
- Drop the example if the assistant reply contradicts the new STEP — most
  notably STEP=caregiver replies that don't actually surface phone digits.

Strategy for create_reminder:
- Wrap the original tool response as STEP=created with an ISO timestamp
  derived from `trigger_at` via dateparser, falling back to a fixed sentinel
  if parsing fails.
- Existing seeds have no STEP=duplicate_check examples — those will be
  hand-crafted in a separate seed pass.

Output: writes to `tool_calling_seed_candidates_v2.jsonl`. The original
file is untouched for audit/diff.
"""

import json
import re
from pathlib import Path

import dateparser

from data.finetune.synthetic.tool_calling_seeds import (
    PATIENT_POOL,
    STEP_MAP_HOME,
    STEP_PRESENCE,
    STEP_REFLECT,
    step_caregiver,
    step_created,
)

CANDIDATES_PATH = Path("data/finetune/synthetic/tool_calling_seed_candidates.jsonl")
OUTPUT_PATH = Path("data/finetune/synthetic/tool_calling_seed_candidates_v2.jsonl")

PHONE_DIGITS_RE = re.compile(r"\d{3}-?\d{3,4}")
PATIENT_NAME_RE = re.compile(r"memory companion for (\w+)")


def _patient_lookup(system_prompt: str) -> dict | None:
    match = PATIENT_NAME_RE.search(system_prompt)
    if not match:
        return None
    name = match.group(1)
    for patient in PATIENT_POOL:
        if patient["name"] == name:
            return patient
    return None


def _format_step_response(
    step: str,
    *,
    caregiver_phone: str | None = None,
) -> str:
    match step:
        case "presence":
            return STEP_PRESENCE
        case "reflect":
            return STEP_REFLECT
        case "caregiver":
            return step_caregiver(caregiver_phone or "no caregiver phone saved yet")
        case "map_home":
            return STEP_MAP_HOME
    raise ValueError(f"unknown step: {step}")


def _classify_get_help_step(
    call_index: int,
    original_tool_response: str,
    assistant_reply: str,
) -> str:
    """Decide which dispatcher STEP this turn maps to."""
    # First call gets a map_home override when the original generator was
    # clearly reasoning about the close-to-home case.
    if call_index == 0:
        text = (original_tool_response + " " + assistant_reply).lower()
        if "map" in text or "screen" in text or "way home" in text:
            return "map_home"
        return "presence"
    if call_index == 1:
        return "reflect"
    return "caregiver"


def _convert_get_help(row: dict) -> dict | None:
    """Rewrite a get_help example to dispatcher STEP= format.

    Returns None if the example can't be rescued (e.g. caregiver step but the
    assistant reply has no phone digits).
    """
    messages = row["messages"]
    system_prompt = next((m["content"] for m in messages if m["role"] == "system"), "")
    patient = _patient_lookup(system_prompt)

    # Walk through messages, rewriting each tool response in order.
    new_messages: list[dict] = []
    call_index = 0
    pending_assistant_reply: str | None = None

    # First pass: collect all (tool_response_idx, assistant_reply) pairs so we
    # can verify the reply against the new STEP before emitting.
    pairs: list[tuple[int, str]] = []
    for i, m in enumerate(messages):
        if m["role"] == "tool":
            # Find the next assistant content message after this tool result
            for j in range(i + 1, len(messages)):
                follow = messages[j]
                if follow["role"] == "assistant" and follow.get("content"):
                    pairs.append((i, follow["content"]))
                    break
            else:
                pairs.append((i, ""))

    pair_index = 0
    for i, m in enumerate(messages):
        if m["role"] != "tool":
            new_messages.append(m)
            continue

        # This is a tool response — rewrite it.
        original = m.get("content", "")
        _, reply = pairs[pair_index] if pair_index < len(pairs) else (i, "")
        pair_index += 1

        step = _classify_get_help_step(call_index, original, reply)
        call_index += 1

        # Sanity check: STEP=caregiver replies must surface phone digits.
        # If they don't, we either re-tag down or drop the example.
        if step == "caregiver" and not PHONE_DIGITS_RE.search(reply):
            return None  # drop

        caregiver_phone = patient["caregiver_phone"] if patient else None
        new_tool_content = _format_step_response(step, caregiver_phone=caregiver_phone)

        new_messages.append({**m, "content": new_tool_content})

    return {**row, "messages": new_messages}


def _parse_trigger_to_iso(trigger_at: str, ref_iso: str = "2026-04-27T12:00") -> str:
    """Best-effort parse of natural-language trigger to ISO timestamp.

    Falls back to a fixed sentinel if parsing fails. The exact value doesn't
    matter for training — only the *format* the model needs to render from.
    """
    if not trigger_at:
        return f"{ref_iso}"
    settings = {
        "RELATIVE_BASE": dateparser.parse(ref_iso),
        "PREFER_DATES_FROM": "future",
    }
    parsed = dateparser.parse(trigger_at, settings=settings)
    if parsed is None:
        return ref_iso
    return parsed.strftime("%Y-%m-%dT%H:%M")


def _convert_create_reminder(row: dict) -> dict | None:
    messages = row["messages"]
    new_messages: list[dict] = []

    # Find the create_reminder tool call to extract title + trigger_at
    title = ""
    trigger_at = ""
    for m in messages:
        if not m.get("tool_calls"):
            continue
        call = m["tool_calls"][0]
        if call["function"]["name"] != "create_reminder":
            continue
        args = call["function"]["arguments"]
        if isinstance(args, str):
            try:
                args = json.loads(args)
            except json.JSONDecodeError:
                args = {}
        title = args.get("title", "")
        trigger_at = args.get("trigger_at", "")
        break

    iso = _parse_trigger_to_iso(trigger_at)
    new_tool_content = step_created(title, iso)

    for m in messages:
        if m["role"] == "tool" and m.get("name") == "create_reminder":
            new_messages.append({**m, "content": new_tool_content})
        else:
            new_messages.append(m)

    return {**row, "messages": new_messages}


def _row_tool_name(row: dict) -> str | None:
    for m in row["messages"]:
        tc = m.get("tool_calls")
        if tc:
            return tc[0]["function"]["name"]
    return None


def main() -> None:
    rows = [json.loads(line) for line in CANDIDATES_PATH.read_text().splitlines() if line.strip()]
    converted: list[dict] = []
    stats = {"get_help_kept": 0, "get_help_dropped": 0, "create_reminder": 0, "passthrough": 0}

    for row in rows:
        tool = _row_tool_name(row)
        match tool:
            case "get_help":
                result = _convert_get_help(row)
                if result is None:
                    stats["get_help_dropped"] += 1
                else:
                    converted.append(result)
                    stats["get_help_kept"] += 1
            case "create_reminder":
                result = _convert_create_reminder(row)
                if result is not None:
                    converted.append(result)
                    stats["create_reminder"] += 1
            case _:
                converted.append(row)
                stats["passthrough"] += 1

    OUTPUT_PATH.write_text(
        "\n".join(json.dumps(r, ensure_ascii=False) for r in converted) + "\n",
        encoding="utf-8",
    )

    print(f"Converted candidates → {OUTPUT_PATH}")
    print(f"  get_help kept:        {stats['get_help_kept']}")
    print(f"  get_help dropped:     {stats['get_help_dropped']}")
    print(f"  create_reminder:      {stats['create_reminder']}")
    print(f"  passthrough (other):  {stats['passthrough']}")
    print(f"  total written:        {len(converted)}")


if __name__ == "__main__":
    main()
