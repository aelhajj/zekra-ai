"""Generate Zekra synthetic tool-calling training data.

Uses Gemma 4 31B (via HF Together provider) as the generator. The few-shot
seeds + GENERATION_BRIEF anchor the patterns; the generator multiplies them
across tools, scenarios, and patients.

Pipeline (this script handles the first half):
    1. pilot — generate 1 example per scenario (~35 total) for inspection
    2. full  — scale to ~500 across all 6 tools + plain-answer baselines
    3. judge — Gemini ensemble (separate script, added once pilot is good)

Usage:
    uv run python -m scripts.finetune.generate_tool_calling pilot
    uv run python -m scripts.finetune.generate_tool_calling pilot --n 3
    uv run python -m scripts.finetune.generate_tool_calling full
"""

import argparse
import json
import random
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv
from langchain_core.messages import HumanMessage

from backend.agent.tool_schemas import TOOLS
from backend.llm.factory import make_chat_model
from backend.llm.models import GEMMA4_31B, Backend
from backend.llm.retry import llm_retry
from data.finetune.synthetic.tool_calling_seeds import (
    GENERATION_BRIEF,
    PATIENT_POOL,
    SEEDS,
)

load_dotenv()

OUTPUT_DIR = Path("data/finetune/synthetic")
PILOT_PATH = OUTPUT_DIR / "tool_calling_pilot.jsonl"
GENERATED_PATH = OUTPUT_DIR / "tool_calling_generated.jsonl"

SEED = 42


@dataclass(slots=True, frozen=True)
class Scenario:
    """A scenario hint for synthetic generation.

    `tool` is the function the assistant should call ("answer" = no tool, plain reply).
    `hint` is a one-line description of the situation, fed to the generator.
    """

    tool: str
    hint: str


SCENARIOS: list[Scenario] = [
    # ----- make_note -----
    Scenario("make_note", "patient mentions where they just put a household object"),
    Scenario("make_note", "patient states a standing preference (food, drink, temperature)"),
    Scenario("make_note", "patient describes a daily routine or habit"),
    Scenario(
        "make_note",
        "patient mentions where they put a specific kind of object needing disambiguation (e.g. spare keys vs main keys, garage keys vs house keys)",
    ),
    Scenario(
        "make_note",
        "patient mentions a fact they want remembered (a phone number, an address, an appointment date)",
    ),
    # ----- lookup -----
    Scenario(
        "lookup",
        "patient asks where they put something — and there IS a recent note about that exact thing in state context",
    ),
    Scenario(
        "lookup",
        "patient asks where something is — nothing in state context for that exact thing but a RELATED item is noted (e.g. asks for phone, phone charger location is noted)",
    ),
    Scenario(
        "lookup",
        "patient asks where something is — state context has nothing related at all",
    ),
    Scenario(
        "lookup",
        "patient asks about a routine they previously stated — note is in state context",
    ),
    Scenario(
        "lookup",
        "patient asks about a standing preference (coffee, tea, food) — note is in state context",
    ),
    # ----- check_meds -----
    Scenario(
        "check_meds",
        "patient asks if they have taken their pills today — morning taken, evening pending",
    ),
    Scenario("check_meds", "patient asks about medication — all doses for today taken"),
    Scenario(
        "check_meds",
        "patient asks if it is time for medication — morning dose pending",
    ),
    Scenario("check_meds", "patient asks for evening dose details — evening pending"),
    Scenario(
        "check_meds",
        "patient asks an anxious question about whether they took their pill",
    ),
    # ----- today_summary -----
    Scenario(
        "today_summary",
        "patient asks what is happening today — busy day with reminders and meds",
    ),
    Scenario(
        "today_summary",
        "patient asks what is happening today — quiet day with nothing scheduled",
    ),
    Scenario(
        "today_summary",
        "patient asks what is happening today — only medication on the schedule",
    ),
    Scenario(
        "today_summary",
        "patient asks what is happening today — a single visitor coming (use a name from the patient bio)",
    ),
    Scenario(
        "today_summary",
        "patient says good morning and asks for the day's overview",
    ),
    # ----- get_memories -----
    Scenario(
        "get_memories",
        "patient asks about their spouse by name (name must come from bio)",
    ),
    Scenario(
        "get_memories",
        "patient asks about their child by name (name must come from bio)",
    ),
    Scenario(
        "get_memories",
        "patient asks about a sibling, niece, or nephew by name (name must come from bio)",
    ),
    Scenario(
        "get_memories",
        "patient asks 'who is X again' for a family member (name must come from bio)",
    ),
    Scenario(
        "get_memories",
        "patient says 'tell me about X' for a family member (name must come from bio)",
    ),
    # ----- create_reminder -----
    Scenario(
        "create_reminder",
        "patient asks for a reminder at a specific time today (e.g. '5pm', 'in two hours')",
    ),
    Scenario(
        "create_reminder",
        "patient asks for a reminder tomorrow morning (no specific time — assistant picks a reasonable default like 9am)",
    ),
    Scenario(
        "create_reminder",
        "patient asks for a reminder this evening (e.g. '7pm', 'tonight')",
    ),
    Scenario(
        "create_reminder",
        "patient asks for a reminder to call a family member at a specific time (name from bio)",
    ),
    Scenario(
        "create_reminder",
        "patient asks to be reminded of a daily task at a fixed time",
    ),
    # ----- answer (no tool, plain reply) -----
    # Important: avoid scenarios that imply external data we don't have
    # (current time, weather, news) — those would teach the model to
    # confabulate dynamic info. v2 can add a get_current_time tool if needed.
    Scenario("answer", "patient says good morning"),
    Scenario(
        "answer", "patient expresses sadness or worry — wants emotional support"
    ),
    Scenario("answer", "patient says thank you"),
    Scenario(
        "answer",
        "patient makes small talk or comments on their own mood (e.g. 'how are you?', 'I'm feeling okay today')",
    ),
    Scenario("answer", "patient expresses a fond memory or feeling of loneliness"),
]


def _build_user_prompt(
    scenario: Scenario,
    patient: dict,
    seed_examples: list[dict],
) -> str:
    """Build the per-call user prompt: brief + few-shot + per-call instruction."""
    seed_block = json.dumps(seed_examples, ensure_ascii=False, indent=2)
    tool_target = (
        scenario.tool
        if scenario.tool != "answer"
        else "NO TOOL — plain text assistant reply only"
    )
    return f"""\
{GENERATION_BRIEF}

# Few-shot examples of correctly formatted training data
{seed_block}

# Patient for this example
- Name: {patient["name"]}
- Bio: {patient["bio"]}

# Scenario for this example
- Tool to call: {tool_target}
- Hint: {scenario.hint}

Now generate ONE new training example following the brief and matching the
format of the examples above. Use the patient identity given.

Output only the JSON object — no markdown fences, no commentary.
"""


def _parse_response(text: str) -> dict:
    """Strip optional markdown fences and parse JSON from the generator's response."""
    text = text.strip()
    if text.startswith("```"):
        text = text.split("\n", 1)[1].rsplit("```", 1)[0].strip()
    return json.loads(text)


def _validate(example: dict) -> bool:
    """Sanity-check the generated example shape before writing."""
    if not isinstance(example, dict):
        return False
    messages = example.get("messages")
    tools = example.get("tools")
    if not isinstance(messages, list) or not isinstance(tools, list):
        return False
    if len(messages) < 2:
        return False
    roles = {m.get("role") for m in messages if isinstance(m, dict)}
    return "user" in roles and "assistant" in roles


def generate_one(
    model,
    scenario: Scenario,
    patient: dict,
    seeds: list[dict],
    rng: random.Random,
) -> dict | None:
    """Generate one example. Returns parsed dict on success, None on failure."""

    @llm_retry
    def _call(prompt: str) -> str:
        resp = model.invoke([HumanMessage(content=prompt)])
        assert isinstance(resp.content, str)
        return resp.content

    fewshot = rng.sample(seeds, min(3, len(seeds)))
    prompt = _build_user_prompt(scenario, patient, fewshot)

    try:
        text = _call(prompt)
        example = _parse_response(text)
    except (json.JSONDecodeError, AssertionError) as exc:
        print(f"    parse failed: {exc}")
        return None
    except Exception as exc:  # noqa: BLE001 — generator may raise anything
        print(f"    generation failed: {exc}")
        return None

    if not _validate(example):
        print("    validation failed: bad shape")
        return None

    # Force tools to canonical TOOLS list — the generator's echo can drift
    example["tools"] = TOOLS
    return example


def run(n_per_scenario: int, output_path: Path, limit: int | None = None) -> None:
    """Generate `n_per_scenario` examples for each scenario, append to JSONL.

    If `limit` is set, stop after `limit` successful writes — useful for tiny
    smoke-test runs across a sample of scenarios without committing to the
    full pilot.
    """
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    model = make_chat_model(GEMMA4_31B, Backend.HF)
    rng = random.Random(SEED)

    total = limit if limit else len(SCENARIOS) * n_per_scenario
    written = 0

    with output_path.open("w") as f:
        for i, scenario in enumerate(SCENARIOS):
            for v in range(n_per_scenario):
                if limit and written >= limit:
                    break
                patient = rng.choice(PATIENT_POOL)
                idx = written + 1
                print(
                    f"[{idx:>3}/{total}] {scenario.tool:<16} {patient['name']:<10} "
                    f"{scenario.hint[:60]}"
                )

                example = generate_one(
                    model, scenario, patient, SEEDS, rng
                )
                if example is None:
                    continue

                example["metadata"] = {
                    "tool": scenario.tool,
                    "patient": patient["name"],
                    "hint": scenario.hint,
                    "source": "synthetic",
                }
                f.write(json.dumps(example, ensure_ascii=False) + "\n")
                f.flush()
                written += 1
            if limit and written >= limit:
                break

    print(f"\nWrote {written}/{total} examples → {output_path}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Generate Zekra synthetic tool-calling training data"
    )
    parser.add_argument(
        "step",
        choices=["pilot", "full"],
        help="pilot = 1 example per scenario; full = ~500 examples",
    )
    parser.add_argument(
        "--n",
        type=int,
        default=None,
        help="Examples per scenario (default: 1 for pilot, 14 for full)",
    )
    parser.add_argument(
        "--limit",
        type=int,
        default=None,
        help="Stop after N successful writes — for smoke tests across a few scenarios",
    )
    args = parser.parse_args()

    if args.step == "pilot":
        n = args.n if args.n is not None else 1
        run(n, PILOT_PATH, limit=args.limit)
    else:
        n = args.n if args.n is not None else 14  # ~500 = 35 scenarios × 14
        run(n, GENERATED_PATH, limit=args.limit)


if __name__ == "__main__":
    main()
