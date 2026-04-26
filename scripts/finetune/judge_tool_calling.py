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

from dotenv import load_dotenv
from langchain_core.messages import HumanMessage

from backend.llm.factory import make_chat_model
from backend.llm.models import GEMINI_FLASH, Backend
from backend.llm.retry import llm_retry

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


def run(source_path: Path) -> None:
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
        tool = ex["metadata"]["tool"]
        patient = ex["metadata"]["patient"]
        print(f"[{i:>3}/{len(examples)}] {tool:<16} {patient}")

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

    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    with JUDGED_PATH.open("w") as f:
        for ex in accepted:
            f.write(json.dumps(ex, ensure_ascii=False) + "\n")
    with FLAGGED_PATH.open("w") as f:
        for ex in flagged:
            f.write(json.dumps(ex, ensure_ascii=False) + "\n")

    print(f"\n{len(accepted)} accepted, {len(flagged)} flagged for review")
    print(f"  Accepted -> {JUDGED_PATH}")
    if flagged:
        print(f"  Flagged  -> {FLAGGED_PATH}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Triple Gemini judge for tool-calling synthetic data"
    )
    parser.add_argument(
        "step",
        choices=["pilot", "generated"],
        help="Which input file to judge",
    )
    args = parser.parse_args()
    run(PILOT_PATH if args.step == "pilot" else GENERATED_PATH)


if __name__ == "__main__":
    main()
