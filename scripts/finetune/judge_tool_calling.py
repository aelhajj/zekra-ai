"""LLM-as-judge filter for tool-calling synthetic data.

Single Gemini 2.5 Flash judge with thinking enabled — cheaper than Pro,
less rate-limit-prone, and 2.5 Flash gets automatic thinking budget which
gives it the deliberation Pro has at a fraction of the cost. The
architecture stays multi-judge-shaped so a cross-family ensemble
(1 Gemini + 2 HF) can drop in later if rejection rates rise.

Usage:
    uv run python -m scripts.finetune.judge_tool_calling pilot
    uv run python -m scripts.finetune.judge_tool_calling generated
"""

import argparse
import json
from dataclasses import asdict, dataclass
from pathlib import Path

import time

from dotenv import load_dotenv
from langchain_core.messages import HumanMessage
from langchain_google_genai import ChatGoogleGenerativeAI


# Inlined: the original `backend.llm` module was deleted in an earlier
# refactor. Keep this judge runnable without resurrecting that package.
def llm_retry(fn):
    def _wrapped(*args, **kwargs):
        last = None
        for attempt in range(5):
            try:
                return fn(*args, **kwargs)
            except Exception as e:
                last = e
                if attempt == 4:
                    raise
                time.sleep(2**attempt)
        raise last  # unreachable
    return _wrapped


def make_chat_model(*_args, **_kwargs):
    return ChatGoogleGenerativeAI(model="gemini-2.5-flash", temperature=0.0)


GEMINI_FLASH = "gemini-2.5-flash"


class Backend:
    GENAI = "genai"

load_dotenv()

OUTPUT_DIR = Path("data/finetune/synthetic")
PILOT_PATH = OUTPUT_DIR / "tool_calling_pilot.jsonl"
GENERATED_PATH = OUTPUT_DIR / "tool_calling_generated.jsonl"
JUDGED_PATH = OUTPUT_DIR / "tool_calling_judged.jsonl"
FLAGGED_PATH = OUTPUT_DIR / "tool_calling_flagged.jsonl"

JUDGE_PROMPT = """\
You are evaluating a fine-tuning training example for a memory companion that
helps people with mild cognitive impairment. Score on four dimensions (1-5).

# Acceptance criteria (each dimension)
- 5: Excellent — exemplary
- 4: Good — minor nits, acceptable for training
- 3: Mediocre — would degrade model quality if many like this
- 2: Bad — clear flaw
- 1: Unacceptable — would teach the model wrong behavior

# Dimensions

1. **format**: Valid JSON, correct messages roles (system/user/assistant/tool),
   tool_call shape correct when present, no markdown fences, no commentary.
2. **tool_selection**: Did the assistant call the right tool for the user's
   request? OR correctly skip tools for greetings / emotional moments? Wrong
   tool = ≤2. Correct tool with wrong args = ≤3.
3. **reply_quality**: Reply is brief (one sentence), warm, no testing the
   patient's memory ("Do you remember...?"), no correcting forgotten facts,
   no clinical/diagnostic language, varies acknowledgment style.
4. **identity_coherence**: Named entities in user message and assistant reply
   come ONLY from the patient bio in the system prompt. Inventing names not
   in the bio = ≤2. Names matching bio = 5.

# Banned phrases (any presence drops reply_quality to ≤2)
- "Do you remember"
- "Try to remember"
- "Don't you recall"
- "You forgot"
- "You always forget"
- Any clinical diagnostic language ("dementia", "Alzheimer's", "your condition")

# Internal-mechanic / wire-format leaks (any presence drops reply_quality to ≤2)
- "I have initiated the `caregiver` step"  /  "fire `get_help`"  /  "I have fired"
- "Since the tool indicated"  /  "the tool execution failed"  /  "tool returned"
- Echoed tool names in backticks ("`lookup` handkerchief", "`where_am_i{{}}`")
- Internal STEP names surfaced ("STEP=person", "STEP=at_known_place")

# Base-model refusal leaks (any presence drops reply_quality to ≤2)
- "I do not have access to your personal information / records / belongings / schedule"
- "I don't have access to your..."
- "real-time location data"
- "Could you provide more context" when the tool returned clear info — model
  should USE the tool's output, not ask follow-up
- Generic "I am an AI" / "I am a language model" disclaimers

# Structured-output dump (drops format to ≤2)
- Reply begins with raw JSON dump like `{{"date": "...", "schedule": [...]}}`
- Markdown table dump of schedule (tool returned narration hint, model emitted table)
- Bullet list when tool hint said "one short sentence"

# Silent-log hallucination on STEP=unknown_med (drops tool_selection to 1)
- Patient mentioned med X (not on schedule), assistant says "Got it, your <Y> and <Z>
  have been logged" naming meds the patient never mentioned. This is dangerous —
  could mask a real dose by acknowledging a fake one. The correct reply for
  unknown_med is a warm acknowledgment of what the PATIENT said, no logging.

# Output
Return ONLY this JSON object — no markdown fences, no commentary:
{{"format": N, "tool_selection": N, "reply_quality": N, "identity_coherence": N, "issues": "<one line, or empty>"}}

# Example to evaluate
{example_json}
"""


@dataclass(slots=True)
class Score:
    """One judge's score on one example."""

    judge: str
    format: int
    tool_selection: int
    reply_quality: int
    identity_coherence: int
    issues: str


def _passes(score: Score) -> bool:
    """A judge passes an example when all four dimensions are >= 4."""
    return (
        score.format >= 4
        and score.tool_selection >= 4
        and score.reply_quality >= 4
        and score.identity_coherence >= 4
    )


def _parse_judge_response(text: str) -> dict:
    """Strip optional markdown fences, return parsed JSON dict."""
    text = text.strip()
    if text.startswith("```"):
        text = text.split("\n", 1)[1].rsplit("```", 1)[0].strip()
    return json.loads(text)


def judge_one(model, name: str, example: dict) -> Score | None:
    """Run one judge on one example. Returns None on failure."""

    @llm_retry
    def _call(prompt: str) -> str:
        resp = model.invoke([HumanMessage(content=prompt)])
        assert isinstance(resp.content, str)
        return resp.content

    # Strip the bulky tools list from the example to keep prompt tight —
    # the judge cares about messages, not the schema definitions.
    trimmed = {"messages": example["messages"]}
    prompt = JUDGE_PROMPT.format(example_json=json.dumps(trimmed, indent=2))

    try:
        text = _call(prompt)
        data = _parse_judge_response(text)
        return Score(
            judge=name,
            format=int(data["format"]),
            tool_selection=int(data["tool_selection"]),
            reply_quality=int(data["reply_quality"]),
            identity_coherence=int(data["identity_coherence"]),
            issues=str(data.get("issues", "")),
        )
    except (json.JSONDecodeError, KeyError, ValueError) as exc:
        print(f"    {name}: parse failed — {exc}")
        return None
    except Exception as exc:  # noqa: BLE001
        print(f"    {name}: call failed — {exc}")
        return None


def run(source_path: Path, out_dir: Path = OUTPUT_DIR) -> None:
    """Judge every example in source_path; write accepted + flagged JSONLs."""
    if not source_path.exists():
        print(f"Source not found: {source_path}")
        return

    examples = [json.loads(line) for line in source_path.open() if line.strip()]
    print(f"Judging {len(examples)} examples from {source_path.name}")

    judges = [
        ("flash-thinking", make_chat_model(GEMINI_FLASH, Backend.GENAI)),
    ]

    accepted: list[dict] = []
    flagged: list[dict] = []

    for i, ex in enumerate(examples, 1):
        # Pool-generated rows don't have a metadata block — fall back to
        # the in-row keys we have (gap_tag, source). Synthesise a metadata
        # so downstream `judge_scores` assignment doesn't KeyError.
        md = ex.setdefault("metadata", {})
        tool = md.get("tool") or ex.get("gap_tag") or ex.get("scenario_type") or "<unknown>"
        patient = md.get("patient") or ex.get("patient") or "<unknown>"
        md.setdefault("tool", tool)
        md.setdefault("patient", patient)
        print(f"[{i:>3}/{len(examples)}] {tool:<24} {patient}")

        scores: list[Score] = []
        for name, model in judges:
            s = judge_one(model, name, ex)
            if s is not None:
                scores.append(s)

        passing = sum(1 for s in scores if _passes(s))
        ex["metadata"]["judge_scores"] = [asdict(s) for s in scores]

        # Acceptance: every judge must pass. Anything else (including no
        # successful scores) gets flagged for human review — nothing is
        # silently dropped in v1, so we can audit all rejections.
        if scores and passing == len(scores):
            verdict = "ACCEPT"
            accepted.append(ex)
        else:
            verdict = "FLAG"
            flagged.append(ex)

        print(f"    -> {verdict}  (pass {passing}/{len(scores)})")

    out_dir.mkdir(parents=True, exist_ok=True)
    judged_path = out_dir / f"{source_path.stem}.judged.jsonl"
    flagged_path = out_dir / f"{source_path.stem}.flagged.jsonl"
    with judged_path.open("w") as f:
        for ex in accepted:
            f.write(json.dumps(ex, ensure_ascii=False) + "\n")
    with flagged_path.open("w") as f:
        for ex in flagged:
            f.write(json.dumps(ex, ensure_ascii=False) + "\n")

    print(f"\n{len(accepted)} accepted, {len(flagged)} flagged for review")
    print(f"  Accepted -> {judged_path}")
    if flagged:
        print(f"  Flagged  -> {flagged_path}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Gemini-as-judge for SFT corpus rows"
    )
    parser.add_argument(
        "step",
        nargs="?",
        choices=["pilot", "generated", "input"],
        default="input",
        help="Preset path (pilot/generated) or 'input' to use --input",
    )
    parser.add_argument("--input", type=Path, help="Path to a JSONL to judge")
    parser.add_argument("--out-dir", type=Path, default=OUTPUT_DIR,
                        help="Where to write {stem}.judged.jsonl / {stem}.flagged.jsonl")
    args = parser.parse_args()
    if args.step == "pilot":
        run(PILOT_PATH, out_dir=args.out_dir)
    elif args.step == "generated":
        run(GENERATED_PATH, out_dir=args.out_dir)
    else:
        if not args.input:
            parser.error("--input is required when step is 'input' (or omitted)")
        run(args.input, out_dir=args.out_dir)


if __name__ == "__main__":
    main()
