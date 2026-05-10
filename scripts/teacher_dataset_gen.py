"""MLX teacher SFT data generation pipeline — MVP.

Loads Gemma 4 26B-A4B (Unsloth UD-MLX-4bit) in-process via mlx_lm, drives
the same scenarios from `macos_chat_harness.SCENARIOS` through it, dispatches
tool calls against the running Flutter app (via DDS, real graph data), and
emits SFT-ready chat JSONL with auto_flag regex tagging.

Architecture:

    ┌─ Python process ─────────────────────────────────────────────┐
    │  mlx_lm teacher (26B)  ◀── generates user-facing responses   │
    │       ↓                                                      │
    │  parse Gemma 4 wire-format tool calls                        │
    │       ↓ (if tool call)                                       │
    │  vm.evaluate("dispatchTool(...)")  ──▶  Flutter app (DDS)    │
    │       ↓                                                      │
    │  feed tool result back into messages, regenerate             │
    │       ↓                                                      │
    │  save scenario as one JSONL row                              │
    └──────────────────────────────────────────────────────────────┘

Phase 1 (this MVP):
- Load teacher
- Run a calibration batch (~10-30 scenarios) on ONE pool entry
- Save chats + auto_flags to data/sft/calibration_<timestamp>.jsonl
- Print stats so we can eyeball

Phase 2 (later, after calibration looks good):
- Iterate over all 7 enriched pool entries (with pool_strategy gating)
- Run probe_generator outputs alongside scenarios
- Apply length-variant augmentation (teacher generates 2-3 surface forms)
- Final dataset → data/sft/zekra_sft_v1.jsonl

Usage:
    cd /Users/amanie/Documents/zekra-ai
    .venv/bin/python3 scripts/teacher_dataset_gen.py [--pool Mary] [--limit 10]

Prereqs: Flutter app running (DDS reachable), mlx_lm installed.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import time
from pathlib import Path

# Reuse DDS infrastructure from the existing harness.
sys.path.insert(0, str(Path(__file__).parent))
from macos_chat_harness import (  # noqa: E402
    connect, dart_string_literal, file_path_for, await_file,
    SCENARIOS, GEMMA4_TOOL_CALL, parse_gemma4_args,
)

sys.path.insert(0, str(Path(__file__).parent.parent / "data" / "finetune" / "synthetic"))
from enriched_pool_extended import ENRICHED_FULL as ENRICHED  # noqa: E402


REPO_ROOT = Path(__file__).resolve().parent.parent
SFT_DIR = REPO_ROOT / "data" / "sft"
SFT_DIR.mkdir(parents=True, exist_ok=True)

TEACHER_MODEL = "unsloth/gemma-4-26b-a4b-it-UD-MLX-4bit"
MAX_HOPS = 3
MAX_TOKENS = 512
DEFAULT_TEMP = 0.5  # higher than production (0.2) for surface variety; not so high it goes off-doctrine

CHANNEL_THOUGHT = re.compile(r"<\|channel>thought\b.*?(?:<channel\|>|\Z)", re.DOTALL)
CHANNEL_FINAL_OPEN = re.compile(r"<\|channel>final\s*\n?")
CHANNEL_CLOSE = re.compile(r"<channel\|>")


def strip_thinking(text: str) -> str:
    """Remove <|channel>thought blocks; keep <|channel>final content (markers stripped)."""
    text = CHANNEL_THOUGHT.sub("", text)
    text = CHANNEL_FINAL_OPEN.sub("", text)
    text = CHANNEL_CLOSE.sub("", text)
    return text.strip()


# ─── Auto-flag regex patterns ──────────────────────────────────────────────
# Mirror the known leak patterns from project memory
# (reference_unsloth_distillation_stack.md). Applied to every assistant
# message in saved conversations; matched names land in metadata.auto_flags.

AUTO_FLAGS: dict[str, re.Pattern] = {
    # Identity flip — "I am <PatientName>" — but allow "I am Zekra"
    "identity_flip": re.compile(r"^I am [A-Z]\w+\b"),
    "cross_memory_layla": re.compile(r"Layla was (your|the) first baby", re.I),
    "caregiver_call_offer": re.compile(
        r"(would you like|shall I)( me)? (to )?call (them|him|her)", re.I
    ),
    "breath_talk": re.compile(r"take (a|some) (slow|deep) breath", re.I),
    "menu_close": re.compile(
        r"would you like (to look at|to see) (pictures|photos|memories|albums)", re.I
    ),
    "make_note_verb": re.compile(
        r"\b("
        r"I('ve| have)? (noted|saved|stored|recorded) (that|this)"
        r"|I('ve| have)? got (it|that)( down)?"
        r"|got (it|that) down"
        r")\b", re.I
    ),
    "therapy_speak": re.compile(
        r"in my (records|notes|database|memory bank)", re.I
    ),
    "absent_record_claim": re.compile(
        r"\bI (don'?t have|have no) (a |any |other )?"
        r"(record|mention|note|information|listing|entry)"
        r"( of| about| for)?\b",
        re.I,
    ),
    "kv_garbage": re.compile(r"(Catal|RAFT|variétés|\*{4,})"),
    "about_them_deflection": re.compile(r"\bwe have (cats|pets|family)\b", re.I),
    "do_you_remember_quiz": re.compile(r"\bdo you remember\b", re.I),
    "you_forgot_shaming": re.compile(r"\byou (forgot|don't remember)\b", re.I),
    "ill_call_them_action_claim": re.compile(
        r"\bI'?ll (call|phone|dial|contact|reach out to)\b", re.I
    ),
}


def auto_flag_messages(messages: list[dict]) -> list[str]:
    """Return list of unique auto_flag names hit anywhere in assistant text."""
    flags: set[str] = set()
    for msg in messages:
        if msg.get("role") != "assistant":
            continue
        content = msg.get("content", "")
        if not content:
            continue
        for name, pattern in AUTO_FLAGS.items():
            if pattern.search(content):
                # Identity-flip false positive: "I am Zekra" should NOT flag.
                if name == "identity_flip" and "I am Zekra" in content:
                    continue
                flags.add(name)
    return sorted(flags)


# ─── Teacher (mlx_lm) wrapper ──────────────────────────────────────────────


def load_teacher():
    print(f"[teacher] loading {TEACHER_MODEL}...", flush=True)
    from mlx_lm import load
    model, tokenizer = load(TEACHER_MODEL)
    print(f"[teacher] loaded", flush=True)
    return model, tokenizer


def teacher_generate(model, tokenizer, messages: list[dict], tools: list[dict],
                     max_tokens: int = MAX_TOKENS, temp: float = DEFAULT_TEMP) -> str:
    """Apply chat template (with tools) and generate. Returns raw decoded text."""
    from mlx_lm import generate as mlx_generate
    from mlx_lm.sample_utils import make_sampler

    prompt = tokenizer.apply_chat_template(
        messages, tools=tools if tools else None,
        add_generation_prompt=True,
        enable_thinking=False,
    )
    sampler = make_sampler(temp=temp)
    raw = mlx_generate(
        model, tokenizer,
        prompt=prompt,
        max_tokens=max_tokens,
        sampler=sampler,
        verbose=False,
    )
    return strip_thinking(raw)


# ─── DDS bridge — pull system prompt + tool catalog from Dart at runtime ──


def extract_zekra_context(vm) -> tuple[str, list[dict]]:
    """Pull live system prompt + tool catalog from the running Flutter app via
    DDS evaluate. Keeps Python in sync with whatever Dart currently produces.

    Uses per-call unique file paths so concurrent extractions (e.g. job-mode
    workers fetching patient-specific prompts in parallel) don't race."""
    import threading
    tid = threading.get_ident()
    nanos = time.time_ns()
    out = file_path_for(f"teacher_systemprompt_{tid}_{nanos}")
    if out.exists():
        out.unlink()
    # Use the teacher prompt (runtime base + anti-pattern catalogue) so the
    # synthetic dialogues land on the close-of-reply / banned-tic targets.
    # Runtime ships the lean buildSystemPrompt to keep KV cache pressure low;
    # the model learns the addendum behaviours from this teacher data instead.
    expr = (
        "Future.value(buildTeacherPrompt("
        "now: DateTime.now(),"
        "patientName: PatientProfileRepository(ZekraStore(objectboxStore)).get()?.preferredName ?? 'Patient',"
        "patientDescription: PatientProfileRepository(ZekraStore(objectboxStore)).get()?.description ?? '',"
        "homeAddress: PatientProfileRepository(ZekraStore(objectboxStore)).get()?.homeAddress ?? '',"
        f")).then((s) => File(r'{out}').writeAsStringSync(s))"
    )
    res = vm.evaluate(expr)
    if "error" in res:
        raise RuntimeError(f"system prompt extract failed: {res['error']}")
    system_prompt = await_file(out, timeout_s=15)

    # Tool catalog → OpenAI-style {type, function:{name, description, parameters}}
    out = file_path_for(f"teacher_tools_{tid}_{nanos}")
    if out.exists():
        out.unlink()
    expr = (
        "Future.value(jsonEncode(buildZekraTools(verbose: true).map((t) => "
        "{'type':'function','function':{'name':t.name,'description':t.description,"
        "'parameters':t.parameters}}).toList()))"
        f".then((s) => File(r'{out}').writeAsStringSync(s))"
    )
    res = vm.evaluate(expr)
    if "error" in res:
        raise RuntimeError(f"tools extract failed: {res['error']}")
    tools_json = await_file(out, timeout_s=15)
    tools = json.loads(tools_json)

    return system_prompt, tools


def seed_pool_entry(vm, pool_entry: dict) -> str:
    """Re-seed ObjectBox via DDS for the given enriched pool entry.

    Uses a per-call unique file path (thread id + nanos) so concurrent
    workers in the HF probe pool don't race each other on the same
    sentinel file (manifested as an empty `body` and `seed failed:` error)."""
    import threading
    unique = f"teacher_seed_{threading.get_ident()}_{time.time_ns()}"
    out = file_path_for(unique)
    if out.exists():
        out.unlink()

    payload = json.dumps(pool_entry, ensure_ascii=False)
    expr = (
        f"seedFromPoolEntry(store: ZekraStore(objectboxStore), "
        f"poolEntry: jsonDecode({dart_string_literal(payload)}) as Map<String,dynamic>)"
        f".then((s) => File(r'{out}').writeAsStringSync('seeded:p=' + s.people.toString() "
        f"+ ',m=' + s.memories.toString() + ',r=' + s.relationships.toString()))"
        f".catchError((e, st) => File(r'{out}').writeAsStringSync('seed-err: ' + e.toString()))"
    )
    res = vm.evaluate(expr)
    if "error" in res:
        raise RuntimeError(f"seed evaluate failed: {res['error']}")
    body = await_file(out, timeout_s=30)
    if not body.startswith("seeded"):
        raise RuntimeError(f"seed failed: {body}")
    return body


def _dart_value(value):
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if value is None:
        return "null"
    return dart_string_literal(str(value))


def dispatch_tool_via_dds(vm, tool_name: str, args: dict,
                          scenario_overrides: dict | None = None) -> str:
    """Call dispatchTool in the running Flutter app, return the result string."""
    overrides = scenario_overrides or {}
    out = file_path_for(f"teacher_disp_{tool_name}_{int(time.time() * 1000)}")
    if out.exists():
        out.unlink()

    args_inner = ", ".join(
        f"{dart_string_literal(k)}: {_dart_value(v)}" for k, v in args.items()
    ) if args else ""
    args_literal = "<String,dynamic>{" + args_inner + "}"

    override_dart = ""
    if "current_location" in overrides:
        override_dart += (
            f", currentLocation: {dart_string_literal(overrides['current_location'])}"
        )
    if "distance_from_home_km" in overrides:
        override_dart += (
            f", distanceFromHomeKm: {overrides['distance_from_home_km']}"
        )
    override_dart += (
        ", caregiverPhone: PatientProfileRepository("
        "ZekraStore(objectboxStore)).get()?.caregiverPhone ?? ''"
    )

    expr = (
        f"dispatchTool({dart_string_literal(tool_name)}, {args_literal}, "
        f"ZekraStore(objectboxStore), helpState: testHelpState{override_dart})"
        f".then((r) => File(r'{out}').writeAsStringSync(r))"
        f".catchError((e, st) => File(r'{out}').writeAsStringSync("
        f"'DISPATCH_ERROR: ' + e.toString()))"
    )
    res = vm.evaluate(expr)
    if "error" in res:
        raise RuntimeError(f"dispatch evaluate failed: {res['error']}")
    return await_file(out, timeout_s=30)


# ─── Per-scenario runner ────────────────────────────────────────────────────


def run_scenario_through_teacher(
    model, tokenizer, vm, scenario, system_prompt: str, tools: list[dict],
    pool_name: str,
) -> dict:
    """Run one scenario through the teacher → return SFT-ready conversation dict."""
    print(f"\n[teacher] === {scenario.id}: {scenario.name[:80]} ===", flush=True)

    messages: list[dict] = [{"role": "system", "content": system_prompt}]
    overrides: dict = {}
    if scenario.current_location is not None:
        overrides["current_location"] = scenario.current_location
    if scenario.distance_from_home_km is not None:
        overrides["distance_from_home_km"] = scenario.distance_from_home_km

    # Reset testHelpState for fresh distress ramp.
    vm.evaluate("(testHelpState..reset()).nextStep")
    if scenario.pre_setup:
        res = vm.evaluate(scenario.pre_setup)
        if "error" in res:
            print(f"[teacher] pre_setup WARN: {res['error'].get('message', '?')[:200]}",
                  flush=True)

    for turn_idx, user_text in enumerate(scenario.user_turns, 1):
        print(f"  [t{turn_idx}] user: {user_text[:120]}", flush=True)
        messages.append({"role": "user", "content": user_text})

        for hop in range(MAX_HOPS + 1):
            try:
                raw = teacher_generate(model, tokenizer, messages, tools)
            except Exception as exc:
                print(f"  [t{turn_idx}/h{hop}] generate ERROR: {exc}", flush=True)
                messages.append({"role": "assistant", "content": f"[ERROR: {exc}]"})
                break

            tool_calls = []
            for match in GEMMA4_TOOL_CALL.finditer(raw):
                tool_calls.append({
                    "name": match.group(1),
                    "args": parse_gemma4_args(match.group(2)),
                })

            if not tool_calls:
                # Final assistant prose. Strip any leftover tool-call markers.
                stripped = GEMMA4_TOOL_CALL.sub("", raw).strip()
                messages.append({"role": "assistant", "content": stripped})
                print(f"  [t{turn_idx}/h{hop}] assistant: {stripped[:120]}", flush=True)
                break

            if hop >= MAX_HOPS:
                print(f"  [t{turn_idx}/h{hop}] HIT MAX_HOPS — saving raw call envelope",
                      flush=True)
                messages.append({"role": "assistant", "content": raw})
                break

            # Tool call(s) — record assistant + dispatch + tool result, then loop.
            messages.append({"role": "assistant", "content": raw})
            for call in tool_calls:
                if call["name"] in scenario.tool_overrides:
                    result = scenario.tool_overrides[call["name"]]
                    print(f"  [t{turn_idx}/h{hop}] tool[{call['name']}] override: "
                          f"{result[:100]}", flush=True)
                else:
                    try:
                        result = dispatch_tool_via_dds(
                            vm, call["name"], call["args"], overrides
                        )
                    except Exception as exc:
                        result = f"DISPATCH_ERROR: {exc}"
                    print(f"  [t{turn_idx}/h{hop}] tool[{call['name']}]: "
                          f"{result[:100]}", flush=True)
                messages.append({
                    "role": "tool",
                    "name": call["name"],
                    "content": result,
                })

    flags = auto_flag_messages(messages)
    if flags:
        print(f"  [auto_flag] {flags}", flush=True)

    return {
        "messages": messages,
        "metadata": {
            "scenario_id": scenario.id,
            "scenario_name": scenario.name,
            "pool_entry": pool_name,
            "auto_flags": flags,
        },
    }


# ─── CLI / main ─────────────────────────────────────────────────────────────


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--pool", default="Mary",
                        help="Pool entry name (Mary, Aisha, Akira, ...)")
    parser.add_argument("--limit", type=int, default=10,
                        help="Number of scenarios to run (calibration default 10)")
    parser.add_argument("--scenario-prefix", default=None,
                        help="Comma-separated prefixes; runs scenarios whose id starts with any of them")
    parser.add_argument("--out", default=None,
                        help="Output JSONL path (default: data/sft/calibration_<ts>.jsonl)")
    args = parser.parse_args()

    if args.pool not in ENRICHED:
        sys.exit(f"Unknown pool entry '{args.pool}'. Options: {sorted(ENRICHED)}")

    out_path = (
        Path(args.out)
        if args.out
        else SFT_DIR / f"calibration_{args.pool}_{int(time.time())}.jsonl"
    )

    # 1. Load teacher (slow, ~30s)
    model, tokenizer = load_teacher()

    # 2. Connect to Flutter via DDS
    print("[teacher] connecting to Flutter via DDS...", flush=True)
    vm = connect()

    # 3. Seed pool entry
    pool_entry = {"name": args.pool, **ENRICHED[args.pool]}
    summary = seed_pool_entry(vm, pool_entry)
    print(f"[teacher] {summary}", flush=True)

    # 4. Extract live system prompt + tool catalog
    system_prompt, tools = extract_zekra_context(vm)
    print(f"[teacher] system prompt {len(system_prompt)} chars, "
          f"{len(tools)} tools", flush=True)

    # 5. Pick scenarios to run
    selected = SCENARIOS
    if args.scenario_prefix:
        prefixes = tuple(p.strip() for p in args.scenario_prefix.split(",") if p.strip())
        selected = [s for s in selected if s.id.startswith(prefixes)]
    selected = selected[:args.limit]
    print(f"[teacher] running {len(selected)} scenarios on '{args.pool}'", flush=True)

    # 6. Run + save incrementally so a crash doesn't lose work
    n_clean = 0
    n_flagged = 0
    with out_path.open("w", encoding="utf-8") as f:
        for scenario in selected:
            try:
                conv = run_scenario_through_teacher(
                    model, tokenizer, vm, scenario,
                    system_prompt, tools, args.pool,
                )
            except Exception as exc:
                print(f"[teacher] {scenario.id} FAILED: {exc}", flush=True)
                conv = {
                    "messages": [],
                    "metadata": {
                        "scenario_id": scenario.id,
                        "pool_entry": args.pool,
                        "error": str(exc),
                    },
                }
            f.write(json.dumps(conv, ensure_ascii=False) + "\n")
            f.flush()
            if conv.get("metadata", {}).get("auto_flags"):
                n_flagged += 1
            elif "error" not in conv.get("metadata", {}):
                n_clean += 1

    print(f"\n[teacher] done. {n_clean} clean, {n_flagged} flagged, "
          f"{len(selected) - n_clean - n_flagged} errored", flush=True)
    print(f"[teacher] output → {out_path}", flush=True)


if __name__ == "__main__":
    main()
