"""Fast MLX-teacher probe — drives the same focused subset of scenarios as
`live_chat_probe.py` but through the in-process 26B-A4B MLX teacher instead of
the production E4B running under LiteRT-LM in Flutter.

The Flutter app must still be running (DDS reachable) — we use it for the
real `dispatchTool` + `ZekraStore` so tool results are identical to what the
production model would see. Only model inference is swapped to MLX.

Why both this and `live_chat_probe.py`:
- This script: fast iteration. ~30s teacher load + ~5-10s/turn for the 26B
  model. No 5-min Flutter boot, no DDS dropouts mid-turn. Catches doctrine
  breaches and prompt-rule failures that are model-agnostic.
- `live_chat_probe.py`: production parity. Uses the actual E4B bundle that
  ships. Catches E4B-specific attractors (e.g. "I'm here" repetition,
  bare-greeting over-fire on emotion turns) the 26B may not reproduce.

Workflow: iterate prompt edits with this, run `live_chat_probe.py` as the
final acceptance check before committing.

Per-scenario `wipe_test_data` is the one functional difference vs the
upstream `live_chat_probe.py` — that script only wiped once at startup,
which let saved notes from earlier scenarios bleed into later ones (e.g.
`C_make_note`'s "keys=on the kitchen counter" polluted `JR_lost_keys_arc`'s
empty-result branch).

Usage:
    .venv/bin/python3 scripts/mlx_chat_probe.py
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

from macos_chat_harness import (  # noqa: E402
    SCENARIOS,
    connect,
    wipe_test_data,
    GEMMA4_TOOL_CALL,
    parse_gemma4_args,
)
from teacher_dataset_gen import (  # noqa: E402
    load_teacher,
    teacher_generate,
    extract_zekra_context,
    seed_pool_entry,
    dispatch_tool_via_dds,
    auto_flag_messages,
    strip_thinking,
    MAX_HOPS,
    MAX_TOKENS,
    DEFAULT_TEMP,
)

sys.path.insert(0, str(REPO_ROOT / "data" / "finetune" / "synthetic"))
from enriched_pool import ENRICHED  # noqa: E402

POOL_NAME = "Mary"

# Same set as live_chat_probe.py so the two outputs sit side-by-side.
PROBE_IDS = [
    "A_greet",
    "N_long_chat",
    "A2_greet_followup",
    "B_smalltalk",
    "Q_about_self",
    "F_meds",
    "E_today",
    "C_make_note",
    "D_note_then_lookup",
    "G_reminder",
    "JU_keys_fuzzy_match",
    "JR_lost_keys_arc",
    "P_low_distress",
    "NN1_should_call_sarah",
    "RW1_random_color_remark",
]


# ─── Batched run path ──────────────────────────────────────────────────────


class _RunState:
    """Per-scenario state inside a concurrent batch.

    A scenario cycles through:
      NEEDS_GEN → (model batch) → either DONE_TURN or STILL_HAS_TOOLS
      STILL_HAS_TOOLS → (DDS dispatch, append result) → NEEDS_GEN
      DONE_TURN → (advance to next user turn) → NEEDS_GEN, or DONE if out of turns

    `MAX_HOPS` per turn caps tool ping-pong so a confused model can't loop.
    """

    def __init__(self, scenario, system_prompt: str):
        self.scenario = scenario
        self.overrides: dict = {}
        if scenario.current_location is not None:
            self.overrides["current_location"] = scenario.current_location
        if scenario.distance_from_home_km is not None:
            self.overrides["distance_from_home_km"] = scenario.distance_from_home_km
        self.messages: list[dict] = [{"role": "system", "content": system_prompt}]
        self.turn_idx = 0  # next user turn to inject (0-based)
        self.hop = 0
        self.turns_log: list[dict] = []
        self.current_turn_log: dict | None = None
        self.state = "INIT"  # INIT → NEEDS_GEN → DONE_TURN → ... → DONE

    def start_next_turn(self) -> bool:
        if self.turn_idx >= len(self.scenario.user_turns):
            self.state = "DONE"
            return False
        user_text = self.scenario.user_turns[self.turn_idx]
        self.messages.append({"role": "user", "content": user_text})
        self.turn_idx += 1
        self.hop = 0
        self.current_turn_log = {"user_text": user_text, "hops": [], "final_text": None}
        self.state = "NEEDS_GEN"
        return True

    def finalize_turn(self):
        if self.current_turn_log is not None:
            self.turns_log.append(self.current_turn_log)
            self.current_turn_log = None


def _build_prompt_tokens(tokenizer, messages: list[dict], tools: list[dict]) -> list[int]:
    """Apply chat template + tokenize → list[int] for batch_generate.
    Mirrors teacher_generate's call but returns tokens rather than a string."""
    return tokenizer.apply_chat_template(
        messages,
        tools=tools if tools else None,
        add_generation_prompt=True,
        enable_thinking=False,
        tokenize=True,
    )


def run_batch(model, tokenizer, vm, scenarios: list, system_prompt: str,
              tools: list[dict], batch_size: int) -> list[dict]:
    """Run a list of scenarios concurrently in batches of `batch_size`.

    Trade-off vs serial mode: wipe + pre_setup happen ONCE at batch start
    (not per scenario), so scenarios within a batch share ObjectBox state.
    Pre_setups stack — caller is responsible for picking compatible scenarios.

    Tool dispatch is serial per scenario (DDS websocket isn't thread-safe),
    but model.generate is batched across scenarios, which is the bottleneck.
    """
    from mlx_lm import batch_generate
    from mlx_lm.sample_utils import make_sampler

    print(f"\n[batch] starting {len(scenarios)} scenarios in concurrent batch", flush=True)

    # Single wipe at batch start. Apply each scenario's pre_setup in order.
    wipe_test_data(vm)
    for sc in scenarios:
        if sc.pre_setup:
            res = vm.evaluate(sc.pre_setup)
            if "error" in res:
                print(f"  [pre_setup WARN {sc.id}] {res['error'].get('message', '?')[:120]}", flush=True)
    vm.evaluate("(testHelpState..reset()).nextStep")

    runs = [_RunState(sc, system_prompt) for sc in scenarios]
    for r in runs:
        r.start_next_turn()

    sampler = make_sampler(temp=DEFAULT_TEMP)

    while not all(r.state == "DONE" for r in runs):
        active = [r for r in runs if r.state == "NEEDS_GEN"]
        if not active:
            for r in runs:
                if r.state == "DONE_TURN":
                    r.start_next_turn()
            continue

        prompts = [_build_prompt_tokens(tokenizer, r.messages, tools) for r in active]
        try:
            resp = batch_generate(
                model, tokenizer, prompts,
                max_tokens=MAX_TOKENS, sampler=sampler, verbose=False,
            )
            raws = [strip_thinking(t) for t in resp.texts]
        except Exception as exc:
            print(f"  [batch generate ERROR] {exc}", flush=True)
            for r in active:
                r.messages.append({"role": "assistant", "content": f"[ERROR: {exc}]"})
                r.current_turn_log["hops"].append({"error": str(exc)})
                r.finalize_turn()
                r.state = "DONE_TURN"
            continue

        for r, raw in zip(active, raws):
            tool_calls = []
            for match in GEMMA4_TOOL_CALL.finditer(raw):
                tool_calls.append({
                    "name": match.group(1),
                    "args": parse_gemma4_args(match.group(2)),
                })

            if not tool_calls:
                stripped = GEMMA4_TOOL_CALL.sub("", raw).strip()
                r.messages.append({"role": "assistant", "content": stripped})
                r.current_turn_log["final_text"] = stripped
                r.current_turn_log["hops"].append({"response_body": stripped})
                print(f"  [{r.scenario.id} t{r.turn_idx}] assistant: {stripped[:160]}", flush=True)
                r.finalize_turn()
                r.state = "DONE_TURN"
                continue

            if r.hop >= MAX_HOPS:
                r.messages.append({"role": "assistant", "content": raw})
                r.current_turn_log["hops"].append({"raw": raw, "max_hops": True})
                print(f"  [{r.scenario.id} t{r.turn_idx}] HIT MAX_HOPS", flush=True)
                r.finalize_turn()
                r.state = "DONE_TURN"
                continue

            r.messages.append({"role": "assistant", "content": raw})
            r.hop += 1
            for call in tool_calls:
                if call["name"] in r.scenario.tool_overrides:
                    result = r.scenario.tool_overrides[call["name"]]
                else:
                    try:
                        result = dispatch_tool_via_dds(
                            vm, call["name"], call["args"], r.overrides,
                        )
                    except Exception as exc:
                        result = f"DISPATCH_ERROR: {exc}"
                print(f"  [{r.scenario.id} t{r.turn_idx}] TOOL[{call['name']}]({call['args']})", flush=True)
                print(f"     → {result[:160]}", flush=True)
                r.current_turn_log["hops"].append({
                    "tool": call["name"], "args": call["args"], "tool_result": result,
                })
                r.messages.append({"role": "tool", "name": call["name"], "content": result})
            r.state = "NEEDS_GEN"

    results = []
    for r in runs:
        flags = auto_flag_messages(r.messages)
        results.append({
            "id": r.scenario.id,
            "name": r.scenario.name,
            "turns": r.turns_log,
            "auto_flags": flags,
        })
    return results


def run_scenario(model, tokenizer, vm, scenario, system_prompt, tools) -> dict:
    """Per-scenario loop: wipe test data, run pre_setup if any, drive turns
    through the MLX teacher, dispatch tool calls via DDS."""
    print(f"\n========== {scenario.id}: {scenario.name} ==========", flush=True)

    wipe_test_data(vm)

    if scenario.pre_setup:
        res = vm.evaluate(scenario.pre_setup)
        if "error" in res:
            print(f"  [pre_setup WARN] {res['error'].get('message', '?')[:200]}", flush=True)
        else:
            print(f"  [pre_setup ok]", flush=True)

    overrides: dict = {}
    if scenario.current_location is not None:
        overrides["current_location"] = scenario.current_location
    if scenario.distance_from_home_km is not None:
        overrides["distance_from_home_km"] = scenario.distance_from_home_km

    vm.evaluate("(testHelpState..reset()).nextStep")

    messages: list[dict] = [{"role": "system", "content": system_prompt}]
    turns_log: list[dict] = []

    for turn_idx, user_text in enumerate(scenario.user_turns, 1):
        print(f"\n[t{turn_idx}] user: {user_text}", flush=True)
        messages.append({"role": "user", "content": user_text})
        turn = {"user_text": user_text, "hops": [], "final_text": None}

        for hop in range(MAX_HOPS + 1):
            try:
                raw = teacher_generate(model, tokenizer, messages, tools)
            except Exception as exc:
                print(f"  [t{turn_idx}/h{hop}] generate ERROR: {exc}", flush=True)
                turn["hops"].append({"error": str(exc)})
                messages.append({"role": "assistant", "content": f"[ERROR: {exc}]"})
                break

            tool_calls = []
            for match in GEMMA4_TOOL_CALL.finditer(raw):
                tool_calls.append({
                    "name": match.group(1),
                    "args": parse_gemma4_args(match.group(2)),
                })

            if not tool_calls:
                stripped = GEMMA4_TOOL_CALL.sub("", raw).strip()
                turn["final_text"] = stripped
                turn["hops"].append({"response_body": stripped})
                messages.append({"role": "assistant", "content": stripped})
                print(f"  assistant: {stripped[:200]}", flush=True)
                break

            if hop >= MAX_HOPS:
                print(f"  [t{turn_idx}/h{hop}] HIT MAX_HOPS — saving raw call envelope", flush=True)
                turn["hops"].append({"raw": raw, "max_hops": True})
                messages.append({"role": "assistant", "content": raw})
                break

            messages.append({"role": "assistant", "content": raw})
            for call in tool_calls:
                if call["name"] in scenario.tool_overrides:
                    result = scenario.tool_overrides[call["name"]]
                    print(f"  TOOL[{call['name']}]({call['args']}) [override]", flush=True)
                else:
                    try:
                        result = dispatch_tool_via_dds(
                            vm, call["name"], call["args"], overrides
                        )
                    except Exception as exc:
                        result = f"DISPATCH_ERROR: {exc}"
                    print(f"  TOOL[{call['name']}]({call['args']})", flush=True)
                print(f"     → {result[:200]}", flush=True)
                turn["hops"].append({
                    "tool": call["name"],
                    "args": call["args"],
                    "tool_result": result,
                })
                messages.append({"role": "tool", "name": call["name"], "content": result})

        turns_log.append(turn)

    flags = auto_flag_messages(messages)
    if flags:
        print(f"  [auto_flag] {flags}", flush=True)

    return {
        "id": scenario.id,
        "name": scenario.name,
        "turns": turns_log,
        "auto_flags": flags,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--ids", default=None,
        help="Comma-separated scenario IDs to run (overrides PROBE_IDS)."
        " Useful for targeted reruns of failing scenarios.",
    )
    parser.add_argument(
        "--batch-size", type=int, default=1,
        help="Concurrent scenarios per model.generate call. 1 = serial (per-"
        "scenario wipe + pre_setup, isolated state). >1 = batched (single "
        "wipe per batch, scenarios share ObjectBox — caller picks compatible "
        "scenarios). Bigger batches = better throughput, more memory.",
    )
    args = parser.parse_args()

    ids = [s.strip() for s in args.ids.split(",")] if args.ids else PROBE_IDS

    by_id = {s.id: s for s in SCENARIOS}
    missing = [sid for sid in ids if sid not in by_id]
    if missing:
        print(f"[probe] WARN: missing scenarios {missing}", flush=True)

    print(f"[probe] loading teacher (slow, ~30s)...", flush=True)
    t0 = time.time()
    model, tokenizer = load_teacher()
    print(f"[probe] teacher loaded in {time.time() - t0:.1f}s", flush=True)

    print("[probe] connecting to Flutter via DDS...", flush=True)
    vm = connect()

    pool_entry = {"name": POOL_NAME, **ENRICHED[POOL_NAME]}
    summary = seed_pool_entry(vm, pool_entry)
    print(f"[probe] {summary}", flush=True)

    system_prompt, tools = extract_zekra_context(vm)
    print(f"[probe] system prompt {len(system_prompt)} chars, {len(tools)} tools", flush=True)

    out_log = Path("/tmp/zekra_mlx_probe.log")
    out_log.write_text("")
    json_out = Path("/tmp/zekra_mlx_probe.json")
    results = {"pool": POOL_NAME, "scenarios": []}

    def write_log_entry(sid: str, scenario, res: dict):
        with out_log.open("a", encoding="utf-8") as f:
            f.write(f"\n========== {sid}: {scenario.name} ==========\n")
            for turn in res.get("turns", []):
                f.write(f"\nUSER: {turn.get('user_text')}\n")
                for h in turn.get("hops", []):
                    if h.get("tool"):
                        f.write(f"  TOOL[{h['tool']}]({h.get('args')})\n")
                        f.write(f"     → {str(h.get('tool_result'))[:300]}\n")
                    body = h.get("response_body")
                    if body:
                        f.write(f"  ASSISTANT: {body}\n")
                if turn.get("final_text"):
                    f.write(f"  FINAL: {turn['final_text']}\n")
            if res.get("auto_flags"):
                f.write(f"\n  auto_flags: {res['auto_flags']}\n")

    t0 = time.time()

    if args.batch_size > 1:
        # Batched path: split ids into chunks, run each chunk concurrently.
        scenario_objs = [by_id[sid] for sid in ids if sid in by_id]
        for i in range(0, len(scenario_objs), args.batch_size):
            chunk = scenario_objs[i:i + args.batch_size]
            try:
                chunk_results = run_batch(
                    model, tokenizer, vm, chunk, system_prompt, tools, args.batch_size,
                )
            except Exception as exc:
                print(f"[probe] batch failed: {exc}", flush=True)
                chunk_results = [{"id": s.id, "error": str(exc)} for s in chunk]
            for res in chunk_results:
                results["scenarios"].append(res)
                write_log_entry(res["id"], by_id[res["id"]], res)
            json_out.write_text(json.dumps(results, indent=2, ensure_ascii=False))
    else:
        for sid in ids:
            if sid not in by_id:
                continue
            scenario = by_id[sid]
            try:
                res = run_scenario(model, tokenizer, vm, scenario, system_prompt, tools)
            except Exception as exc:
                print(f"[probe] {sid} FAILED: {exc}", flush=True)
                res = {"id": sid, "error": str(exc)}
            results["scenarios"].append(res)
            write_log_entry(sid, scenario, res)
            json_out.write_text(json.dumps(results, indent=2, ensure_ascii=False))

    elapsed = time.time() - t0
    print(f"\n[probe] done in {elapsed:.1f}s", flush=True)
    print(f"[probe] log → {out_log}", flush=True)
    print(f"[probe] json → {json_out}", flush=True)


if __name__ == "__main__":
    main()
