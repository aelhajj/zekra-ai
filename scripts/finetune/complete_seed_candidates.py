"""Complete truncated seed candidates.

Some seed candidates in tool_calling_seed_candidates.jsonl end after the
assistant's tool call — no tool response, no final reply. This script adds
a deterministic tool response for each tool type, then calls Gemma to write
the final assistant reply.

Usage:
    uv run python -m scripts.finetune.complete_seed_candidates
"""

import json
import re
import threading
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

from dotenv import load_dotenv
from langchain_core.messages import HumanMessage

from backend.agent.tool_schemas import TOOLS
from backend.llm.factory import make_chat_model
from backend.llm.models import GEMMA4_31B, Backend
from backend.llm.retry import llm_retry

load_dotenv()

CANDIDATES_PATH = Path("data/finetune/synthetic/tool_calling_seed_candidates.jsonl")
MAX_WORKERS = 10


def _tool_response(tool_name: str, args: dict, system: str) -> str:
    match tool_name:
        case "check_meds":
            return "Morning dose: not yet taken."
        case "today_summary":
            return "Today's schedule: no appointments. No overdue medications."
        case "lookup":
            topic = args.get("topic", "item")
            return f"No entry found for '{topic}'."
        case "create_reminder":
            title = args.get("title", "reminder")
            trigger = args.get("trigger_at", "later")
            return f"Reminder set: {title} at {trigger}."
        case "get_memories":
            return _memories_response(args.get("person_name", "them"), system)
        case "get_help":
            return "Step 1: Acknowledge presence. Don't probe. Invite at their pace."
        case _:
            return "Done."


_RELATION_WORDS = {
    "wife", "husband", "mother", "father", "mom", "dad",
    "son", "daughter", "child", "children",
    "sister", "brother", "sibling",
    "niece", "nephew", "aunt", "uncle", "cousin",
    "granddaughter", "grandson", "grandchild", "grandchildren",
    "friend", "neighbor", "partner",
}


def _memories_response(person_name: str, system: str) -> str:
    """Build a plausible get_memories tool response from the patient's bio.

    Looks up `person_name` in the system prompt's `Family: ...` line and
    extracts the relationship word that precedes the name. Handles compound
    entries like "children Sarah and David" by walking back through tokens.
    """
    name_lower = person_name.lower()
    patient_match = re.search(r"memory companion for (\w+)", system)
    patient_name = patient_match.group(1) if patient_match else "your loved one"
    family_match = re.search(r"Family:\s*([^\n\.]+)", system)
    family_str = family_match.group(1) if family_match else ""

    # Tokenise the entire family string and find the relation word nearest
    # before person_name. This handles "children Sarah and David" cleanly.
    tokens = re.findall(r"\w+", family_str)
    for i, tok in enumerate(tokens):
        if tok.lower() == name_lower:
            for j in range(i - 1, -1, -1):
                candidate = tokens[j].lower()
                if candidate in _RELATION_WORDS:
                    relation = "child" if candidate == "children" else candidate
                    return f"{person_name} is {patient_name}'s {relation}."
            break
    return f"No shared memories stored yet for {person_name}."


def _build_completion_prompt(messages: list[dict]) -> str:
    """Build a single-turn prompt asking Gemma to write the final assistant reply."""
    lines = ["Below is a patient-assistant conversation. Write ONLY the assistant's final reply."]
    lines.append("Be warm, brief (1 sentence), match the tone. Return JSON: {\"reply\": \"...\"}\n")
    for m in messages:
        role = m["role"]
        tc = m.get("tool_calls")
        content = m.get("content", "")
        if tc:
            name = tc[0]["function"]["name"]
            args_str = json.dumps(tc[0]["function"]["arguments"])
            lines.append(f"[{role}] calls {name}({args_str})")
        elif role == "tool":
            lines.append(f"[tool result] {content}")
        elif role == "system":
            lines.append(f"[system] {content[:200]}")
        else:
            lines.append(f"[{role}] {content}")
    return "\n".join(lines)


_FENCE_RE = re.compile(r"^\s*```(?:json)?\s*|\s*```\s*$", re.MULTILINE)
_JSON_OBJECT_RE = re.compile(r"\{.*\}", re.DOTALL)


def _parse_reply(raw: str) -> str | None:
    """Extract the assistant reply from Gemma's JSON response."""
    text = _FENCE_RE.sub("", raw).strip()
    match = _JSON_OBJECT_RE.search(text)
    if not match:
        return None
    try:
        obj = json.loads(match.group(0))
    except json.JSONDecodeError:
        return None
    reply = obj.get("reply")
    if isinstance(reply, str) and reply.strip():
        return reply.strip()
    return None


def complete_one(model, row: dict) -> dict | None:
    msgs = row["messages"]
    tool_name = None
    args: dict = {}
    for m in msgs:
        tc = m.get("tool_calls")
        if tc:
            tool_name = tc[0]["function"]["name"]
            raw_args = tc[0]["function"]["arguments"]
            # Some Gemma outputs encode arguments as a JSON string instead of an object
            if isinstance(raw_args, str):
                try:
                    args = json.loads(raw_args) if raw_args else {}
                except json.JSONDecodeError:
                    args = {}
            else:
                args = raw_args or {}
            break
    if not tool_name:
        return None

    system_content = next((m["content"] for m in msgs if m["role"] == "system"), "")
    tool_resp = _tool_response(tool_name, args, system_content)

    completed_msgs = msgs + [
        {"role": "tool", "name": tool_name, "content": tool_resp},
    ]

    prompt = _build_completion_prompt(completed_msgs)

    @llm_retry
    def _call() -> str:
        resp = model.invoke([HumanMessage(content=prompt)])
        assert isinstance(resp.content, str)
        return resp.content

    try:
        raw = _call()
    except Exception as exc:  # noqa: BLE001
        print(f"  generation failed: {exc}")
        return None

    reply = _parse_reply(raw)
    if reply is None:
        print(f"  parse failed for {tool_name}: {raw[:120]}")
        return None

    completed_msgs.append({"role": "assistant", "content": reply})
    return {"messages": completed_msgs, "tools": TOOLS, "metadata": row.get("metadata", {})}


def _row_signature(row: dict) -> tuple[str, str]:
    """Identify a row by its (system_prompt, first_user_message) pair."""
    msgs = row["messages"]
    sys_content = next((m["content"] for m in msgs if m["role"] == "system"), "")
    user_content = next((m["content"] for m in msgs if m["role"] == "user"), "")
    return (sys_content, user_content)


def main() -> None:
    rows = [json.loads(l) for l in CANDIDATES_PATH.read_text().splitlines() if l.strip()]

    incomplete = []
    completed_signatures: set[tuple[str, str]] = set()
    for row in rows:
        msgs = row["messages"]
        has_tool_call = any(m.get("tool_calls") for m in msgs)
        has_tool_response = any(m.get("role") == "tool" for m in msgs)
        has_final_reply = any(
            m.get("role") == "assistant" and m.get("content") and not m.get("tool_calls")
            for m in msgs
        )
        is_complete = has_final_reply and (has_tool_response or not has_tool_call)
        if is_complete:
            completed_signatures.add(_row_signature(row))
        elif has_tool_call:
            incomplete.append(row)

    # Skip rows whose (system, user) pair already has a completed twin
    incomplete = [r for r in incomplete if _row_signature(r) not in completed_signatures]

    print(f"Found {len(incomplete)} incomplete candidates to complete.")
    if not incomplete:
        print("Nothing to do.")
        return

    model = make_chat_model(GEMMA4_31B, Backend.HF)
    lock = threading.Lock()
    completed_count = 0

    def _task(row: dict) -> None:
        nonlocal completed_count
        result = complete_one(model, row)
        if result:
            line = json.dumps(result, ensure_ascii=False)
            with lock:
                with CANDIDATES_PATH.open("a", encoding="utf-8") as f:
                    f.write(line + "\n")
                completed_count += 1
                tool = next(
                    (tc[0]["function"]["name"] for m in row["messages"] if (tc := m.get("tool_calls"))),
                    "?",
                )
                print(f"  [{completed_count}/{len(incomplete)}] completed {tool}")

    with ThreadPoolExecutor(max_workers=MAX_WORKERS) as pool:
        futures = [pool.submit(_task, row) for row in incomplete]
        for f in as_completed(futures):
            exc = f.exception()
            if exc:
                print(f"  task error: {exc}")

    print(f"\nDone. {completed_count}/{len(incomplete)} completed and appended.")


if __name__ == "__main__":
    main()
