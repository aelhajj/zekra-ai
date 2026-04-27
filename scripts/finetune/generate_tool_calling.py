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
import threading
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv
from langchain_core.messages import HumanMessage

from backend.agent.tool_schemas import TOOLS
from backend.llm.factory import make_chat_model
from backend.llm.models import GEMMA4_31B, Backend
from backend.llm.retry import llm_retry
from data.finetune.synthetic.tool_calling_seeds import (
    ALL_SEEDS,
    GENERATION_BRIEF,
    PATIENT_POOL,
    format_location,
    system_prompt,
)

load_dotenv()

OUTPUT_DIR = Path("data/finetune/synthetic")
PILOT_PATH = OUTPUT_DIR / "tool_calling_pilot.jsonl"
GENERATED_PATH = OUTPUT_DIR / "tool_calling_generated.jsonl"
SEED_CANDIDATES_PATH = OUTPUT_DIR / "tool_calling_seed_candidates.jsonl"

SEED = 42
MAX_WORKERS = 20

# Rotation pools — keep dates inside one ~2-week window so the model isn't
# asked to extrapolate calendar context. Days/dates pre-paired so they're
# actually valid (no Tuesday-the-31st).
DATES: list[tuple[str, str]] = [
    ("Wednesday", "April 22 2026"),
    ("Friday", "April 24 2026"),
    ("Saturday", "April 25 2026"),
    ("Sunday", "April 26 2026"),
    ("Monday", "April 27 2026"),
    ("Tuesday", "April 28 2026"),
    ("Thursday", "April 30 2026"),
    ("Friday", "May 1 2026"),
]

TIME_BUCKETS: list[list[str]] = [
    ["7:15 am", "7:45 am", "8:05 am"],                     # early morning
    ["9:00 am", "9:30 am", "10:20 am", "11:00 am"],         # morning
    ["12:30 pm", "1:15 pm", "2:30 pm", "3:45 pm"],          # afternoon
    ["5:30 pm", "6:00 pm", "6:45 pm", "7:10 pm"],           # evening
    ["8:30 pm", "9:20 pm", "10:00 pm"],                     # night
]

# Weighted distribution for Location: rotation. Heavy on home (most app usage
# happens at home), with a long tail across named places + GPS-only positions
# so the model learns honest distance reporting and place-aware answers.
LOCATION_WEIGHTS: list[tuple[str, int]] = [
    ("home", 60),
    ("at_place", 15),
    ("near_unknown", 10),
    ("far_unknown", 10),
    ("no_location", 5),
]


def _pick_now(rng: random.Random) -> str:
    day, date = rng.choice(DATES)
    bucket = rng.choice(TIME_BUCKETS)
    return f"{day}, {date} at {rng.choice(bucket)}"


def _render_location(rng: random.Random, patient: dict, kind: str) -> str:
    if kind == "home":
        return format_location("home")
    if kind == "at_place":
        return format_location("at_place", place=rng.choice(patient["places"]))
    if kind == "near_unknown":
        return format_location("near_unknown", distance_mi=round(rng.uniform(0.2, 0.9), 1))
    if kind == "far_unknown":
        return format_location("far_unknown", distance_mi=rng.randint(15, 30))
    if kind == "no_location":
        return format_location("no_location")
    raise ValueError(f"unknown location kind: {kind}")


def _pick_location(rng: random.Random, patient: dict, force_kind: str | None = None) -> str:
    if force_kind is not None:
        return _render_location(rng, patient, force_kind)
    kinds = [k for k, _ in LOCATION_WEIGHTS]
    weights = [w for _, w in LOCATION_WEIGHTS]
    return _render_location(rng, patient, rng.choices(kinds, weights=weights, k=1)[0])


@dataclass(slots=True, frozen=True)
class Scenario:
    """A scenario hint for synthetic generation.

    `tool` is the function the assistant should call ("answer" = no tool, plain reply).
    `hint` is a one-line description of the situation, fed to the generator.
    `force_location_kind` (optional): pin the Location: block to a specific kind
    instead of letting the rotator pick — used for scenarios that only make
    sense at a particular location (e.g. "I want to go home" while at home,
    near-unknown map case, far-unknown wandering).
    """

    tool: str
    hint: str
    force_location_kind: str | None = None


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


# Gap-focused scenarios for seed expansion. The hand-crafted SEEDS pool only
# covers make_note + chat + 2 get_help cases — these scenarios target the
# tools and situations under-represented there. Output is appended to
# `tool_calling_seed_candidates.jsonl` and auto-loaded as `SEEDS_GENERATED`,
# which `ALL_SEEDS` exposes alongside the hand-crafted set.
SEED_GAP_SCENARIOS: list[Scenario] = [
    # ----- lookup -----
    Scenario("lookup", "patient asks where they put X — note IS in state context for that exact thing"),
    Scenario("lookup", "patient asks where X is — nothing in state for X but a RELATED item is noted (e.g. asks for phone, phone charger location is noted; bridge gently)"),
    Scenario("lookup", "patient asks where X is — state has nothing related at all; reply gracefully and offer to remember once they find it"),
    # ----- check_meds -----
    Scenario("check_meds", "patient asks if they took their pills — morning taken, evening pending"),
    Scenario("check_meds", "patient asks about meds — all today's doses already taken"),
    Scenario("check_meds", "patient asks an anxious 'did I take it?' question"),
    # ----- today_summary -----
    Scenario("today_summary", "patient asks what's happening today — busy day with reminders + meds"),
    Scenario("today_summary", "patient asks what's happening today — quiet day, nothing scheduled"),
    Scenario("today_summary", "patient asks what's happening today — single visitor coming (use a name from the patient bio)"),
    # ----- get_memories -----
    Scenario("get_memories", "patient asks about their spouse by name (name MUST come from bio)"),
    Scenario("get_memories", "patient asks 'who is X again?' for a family member (name from bio)"),
    Scenario("get_memories", "patient says 'tell me about X' for a family member (name from bio)"),
    # ----- create_reminder (trigger_at must be patient's natural-language phrasing) -----
    Scenario("create_reminder", "patient asks for a reminder at a specific time today (e.g. '5pm', 'in two hours')"),
    Scenario("create_reminder", "patient asks for a reminder tomorrow morning (vague time — pass 'tomorrow morning' verbatim)"),
    Scenario("create_reminder", "patient asks for a reminder to call a family member at a specific time (name from bio)"),
    # ----- get_help variants (most need forced location) -----
    Scenario(
        "get_help",
        "patient is close to home but doesn't recognize surroundings — single get_help call returns 'Step 1: 0.X mi from home, show map-home button + reassure'; assistant produces warm reply that mentions the way home is shown",
        force_location_kind="near_unknown",
    ),
    Scenario(
        "get_help",
        "patient is far from home and distressed — full 3-step flow (presence → reflect → caregiver share with location); each get_help call returns step-specific guidance",
        force_location_kind="far_unknown",
    ),
    Scenario(
        "get_help",
        "therapeutic fibbing escalation — patient repeats a request for a deceased family member 2-3 times; assistant first redirects (no get_help), then on third escalation calls get_help step 1 to surface presence; do NOT correct reality",
        force_location_kind="home",
    ),
    Scenario(
        "get_help",
        "step 1 → step 2 mid-stop — patient signals distress, assistant calls get_help (step 1), patient still distressed, assistant calls again (step 2 reflective question), patient calms, assistant exits protocol with warm closing",
        force_location_kind="home",
    ),
    Scenario(
        "get_help",
        "false alarm — patient cries for help, assistant calls get_help (step 1 presence), patient says 'I'm okay, just had a bad dream', assistant warmly closes with no further get_help calls",
        force_location_kind="home",
    ),
    # ----- answer (location-aware non-escalation chats that LOOK like distress) -----
    Scenario(
        "answer",
        "patient says 'I want to go home' WHILE AT HOME — NOT distress, just confusion; reply with warm presence + factual reassurance ('you're already home'). Do NOT call get_help.",
        force_location_kind="home",
    ),
    Scenario(
        "answer",
        "patient says 'I want to go home' WHILE AT a family member's home (Location: at_place); reply factually that they're at <relation>'s and gently offer support. Do NOT call get_help.",
        force_location_kind="at_place",
    ),
    Scenario(
        "answer",
        "patient asks 'where am I?' WHILE AT a known place (Location: at_place); reply factually using the place name. Do NOT call get_help.",
        force_location_kind="at_place",
    ),
]


def _build_user_prompt(
    scenario: Scenario,
    patient: dict,
    seed_examples: list[dict],
    rendered_system_prompt: str,
) -> str:
    """Build the per-call user prompt: brief + few-shot + per-call instruction.

    `rendered_system_prompt` is the exact system message string the generated
    example must use — it pins Now/Location for this example. We post-process
    to enforce this verbatim, but also include it in the prompt so the
    generator's user/assistant turns reflect the time-of-day and location.
    """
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

# System prompt for this example (use VERBATIM as messages[0])
{rendered_system_prompt}

# Scenario for this example
- Tool to call: {tool_target}
- Hint: {scenario.hint}

Now generate ONE new training example following the brief and matching the
format of the examples above. Use the patient identity given. The Now/Location
in the system prompt must be reflected in any time- or place-aware reply
(e.g. don't say "good morning" at night, don't claim "you're at home" when
Location is unknown).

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
    now: str,
    location: str,
) -> dict | None:
    """Generate one example. Returns parsed dict on success, None on failure."""

    @llm_retry
    def _call(prompt: str) -> str:
        resp = model.invoke([HumanMessage(content=prompt)])
        assert isinstance(resp.content, str)
        return resp.content

    rendered_system = system_prompt(patient, now=now, location=location)
    fewshot = rng.sample(seeds, min(3, len(seeds)))
    prompt = _build_user_prompt(scenario, patient, fewshot, rendered_system)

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
    # Force system prompt — guarantees Now/Location match what we picked,
    # even if the generator paraphrased
    example["messages"][0] = {"role": "system", "content": rendered_system}
    return example


def run(
    scenarios: list[Scenario],
    n_per_scenario: int,
    output_path: Path,
    limit: int | None = None,
    source_tag: str = "synthetic",
) -> None:
    """Generate `n_per_scenario` examples for each scenario, append to JSONL.

    Calls run in a ThreadPoolExecutor (`MAX_WORKERS` concurrent) — Novita's
    inference endpoint is the bottleneck, so threads are fine despite the GIL.
    Each task gets its own seeded RNG so few-shot sampling stays reproducible
    even though completion order is non-deterministic.

    If `limit` is set, stop after queuing `limit` tasks — useful for tiny
    smoke-test runs across a sample of scenarios without committing to the
    full pilot.
    """
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    model = make_chat_model(GEMMA4_31B, Backend.HF)
    patient_rng = random.Random(SEED)

    tasks: list[tuple[int, Scenario, dict, random.Random]] = []
    for scenario in scenarios:
        for _ in range(n_per_scenario):
            if limit and len(tasks) >= limit:
                break
            idx = len(tasks) + 1
            patient = patient_rng.choice(PATIENT_POOL)
            task_rng = random.Random(SEED + idx)
            tasks.append((idx, scenario, patient, task_rng))
        if limit and len(tasks) >= limit:
            break

    total = len(tasks)
    write_lock = threading.Lock()
    written = 0

    def _work(task: tuple[int, Scenario, dict, random.Random]) -> dict | None:
        idx, scenario, patient, task_rng = task
        now = _pick_now(task_rng)
        location = _pick_location(task_rng, patient, scenario.force_location_kind)
        print(
            f"[{idx:>3}/{total}] {scenario.tool:<16} {patient['name']:<10} "
            f"loc={location[:30]:<32} {scenario.hint[:50]}"
        )
        example = generate_one(model, scenario, patient, ALL_SEEDS, task_rng, now, location)
        if example is None:
            return None
        example["metadata"] = {
            "tool": scenario.tool,
            "patient": patient["name"],
            "hint": scenario.hint,
            "now": now,
            "location": location,
            "source": source_tag,
        }
        return example

    with output_path.open("w") as f, ThreadPoolExecutor(max_workers=MAX_WORKERS) as pool:
        futures = [pool.submit(_work, task) for task in tasks]
        for future in as_completed(futures):
            example = future.result()
            if example is None:
                continue
            with write_lock:
                f.write(json.dumps(example, ensure_ascii=False) + "\n")
                f.flush()
                written += 1

    print(f"\nWrote {written}/{total} examples → {output_path}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Generate Zekra synthetic tool-calling training data"
    )
    parser.add_argument(
        "step",
        choices=["pilot", "seeds", "full"],
        help=(
            "pilot = 1 example per scenario across all SCENARIOS (rendering check); "
            "seeds = 3 candidates per gap-focused scenario for SEEDS curation; "
            "full = ~500 examples for training"
        ),
    )
    parser.add_argument(
        "--n",
        type=int,
        default=None,
        help="Examples per scenario (default: 1 pilot / 3 seeds / 14 full)",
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
        run(SCENARIOS, n, PILOT_PATH, limit=args.limit)
    elif args.step == "seeds":
        n = args.n if args.n is not None else 3
        run(
            SEED_GAP_SCENARIOS,
            n,
            SEED_CANDIDATES_PATH,
            limit=args.limit,
            source_tag="seed_candidate",
        )
    else:
        n = args.n if args.n is not None else 14  # ~500 = 35 scenarios × 14
        run(SCENARIOS, n, GENERATED_PATH, limit=args.limit)


if __name__ == "__main__":
    main()
