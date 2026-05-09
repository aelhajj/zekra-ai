"""HF-Inference-backed teacher probe — runs scenarios concurrently against
`google/gemma-4-26B-A4B-it` via HF Inference Providers (novita, deepinfra,
featherless-ai). Same teacher model as `mlx_chat_probe.py` but real
parallelism instead of single-process batched generate.

Why this exists:
  Local MLX `batch_generate` on M4 32GB barely sped up (~4%) because the 26B
  is memory-bound. HF Inference is HTTP, so N concurrent requests = N×
  parallelism with no shared-cache contention. ~5 min full sweep → ~30s.

The Flutter app must still be running (DDS reachable). Tool dispatch goes
through DDS to the live `dispatchTool` + `ZekraStore`, gated by a lock since
the DDS websocket isn't thread-safe.

Caveats vs serial mlx_chat_probe:
  - Pre_setups stack at batch start (single shared store).
  - Concurrent writes (make_note, create_reminder) interleave; expect
    interference between scenarios that touch the same topic. JR_lost_keys +
    C_make_note ("keys" topic) WILL conflict if run together.
  - Use `--ids` to run compatible subsets if state isolation matters.

Usage:
    .venv/bin/python3 scripts/hf_chat_probe.py
    .venv/bin/python3 scripts/hf_chat_probe.py --parallel 8 --ids F_meds,G_reminder
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import threading
import time
import traceback
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from dotenv import load_dotenv
from huggingface_hub import InferenceClient

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

from macos_chat_harness import (  # noqa: E402
    SCENARIOS,
    connect,
    wipe_test_data,
    wipe_full,
)
from flutter_pool import FlutterPool  # noqa: E402
from teacher_dataset_gen import (  # noqa: E402
    extract_zekra_context,
    seed_pool_entry,
    dispatch_tool_via_dds,
    auto_flag_messages,
    MAX_HOPS,
    MAX_TOKENS,
    DEFAULT_TEMP,
)

sys.path.insert(0, str(REPO_ROOT / "data" / "finetune" / "synthetic"))
from enriched_pool import ENRICHED  # noqa: E402

POOL_NAME = "Mary"
TEACHER_MODEL = "google/gemma-4-26B-A4B-it"

# Mirrors mlx_chat_probe.PROBE_IDS so outputs sit side-by-side.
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


# DDS websocket isn't thread-safe — gate all tool dispatch through this lock.
DDS_LOCK = threading.Lock()


def run_scenario(client, vm, scenario, system_prompt, tools,
                 isolated: bool = False, vm_lock=None) -> dict:
    """Multi-turn loop for one scenario. Called from a worker thread.

    `vm_lock`: pass `DDS_LOCK` (the global) when multiple workers share one
    Flutter instance. Pass `None` when each worker holds an exclusive
    instance (pool mode) — no contention, no lock needed.

    `isolated=True` wipes test data + applies this scenario's pre_setup
    before the run. Safe with shared `vm` only if a `vm_lock` is provided
    and other workers respect it — or if the worker holds an exclusive vm.
    """
    import contextlib
    lock_cm = vm_lock if vm_lock is not None else contextlib.nullcontext()

    overrides: dict = {}
    if scenario.current_location is not None:
        overrides["current_location"] = scenario.current_location
    if scenario.distance_from_home_km is not None:
        overrides["distance_from_home_km"] = scenario.distance_from_home_km

    if isolated:
        with lock_cm:
            wipe_test_data(vm)
            if scenario.pre_setup:
                res = vm.evaluate(scenario.pre_setup)
                if "error" in res:
                    print(f"  [pre_setup WARN {scenario.id}] {res['error'].get('message', '?')[:120]}", flush=True)
            vm.evaluate("(testHelpState..reset()).nextStep")

    messages: list[dict] = [{"role": "system", "content": system_prompt}]
    turns_log: list[dict] = []

    for turn_idx, user_text in enumerate(scenario.user_turns, 1):
        messages.append({"role": "user", "content": user_text})
        turn = {"user_text": user_text, "hops": [], "final_text": None}

        for hop in range(MAX_HOPS + 1):
            try:
                resp = client.chat.completions.create(
                    messages=messages,
                    tools=tools if tools else None,
                    max_tokens=MAX_TOKENS,
                    temperature=DEFAULT_TEMP,
                )
            except Exception as exc:
                turn["hops"].append({"error": str(exc)})
                messages.append({"role": "assistant", "content": f"[ERROR: {exc}]"})
                break

            choice = resp.choices[0]
            msg = choice.message
            tool_calls = getattr(msg, "tool_calls", None) or []

            if not tool_calls:
                content = (msg.content or "").strip()
                turn["final_text"] = content
                turn["hops"].append({"response_body": content})
                messages.append({"role": "assistant", "content": content})
                break

            if hop >= MAX_HOPS:
                # Save raw envelope and abort this turn.
                raw = msg.content or "[tool_calls without resolution]"
                turn["hops"].append({"raw": raw, "max_hops": True})
                messages.append({"role": "assistant", "content": raw})
                break

            messages.append({
                "role": "assistant",
                "content": msg.content or "",
                "tool_calls": [
                    {
                        "id": tc.id,
                        "type": "function",
                        "function": {
                            "name": tc.function.name,
                            "arguments": tc.function.arguments,
                        },
                    } for tc in tool_calls
                ],
            })

            for tc in tool_calls:
                name = tc.function.name
                try:
                    args = json.loads(tc.function.arguments) if tc.function.arguments else {}
                except json.JSONDecodeError:
                    args = {}

                if name in scenario.tool_overrides:
                    result = scenario.tool_overrides[name]
                else:
                    with lock_cm:
                        try:
                            result = dispatch_tool_via_dds(vm, name, args, overrides)
                        except Exception as exc:
                            result = f"DISPATCH_ERROR: {exc}"
                turn["hops"].append({
                    "tool": name, "args": args, "tool_result": result,
                })
                messages.append({
                    "role": "tool", "tool_call_id": tc.id, "name": name, "content": result,
                })

        turns_log.append(turn)

    flags = auto_flag_messages(messages)
    return {
        "id": scenario.id,
        "name": scenario.name,
        "turns": turns_log,
        "auto_flags": flags,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ids", default=None,
                        help="Comma-separated scenario IDs (default: PROBE_IDS).")
    parser.add_argument("--parallel", type=int, default=8,
                        help="Concurrent scenarios. Each gets its own HTTP "
                        "client. Tool dispatch serialized through DDS lock.")
    parser.add_argument("--provider", default="auto",
                        help="HF Inference provider (auto / novita / deepinfra / "
                        "featherless-ai / together).")
    parser.add_argument("--model", default=TEACHER_MODEL,
                        help=f"HF model id (default: {TEACHER_MODEL}). Other "
                        "Gemma 4 options: google/gemma-4-31B-it (dense, "
                        "providers: together / featherless-ai / deepinfra), "
                        "google/gemma-4-E4B-it.")
    parser.add_argument("--runs", type=int, default=1,
                        help="Run the full scenario set N times (sequential). "
                        "Per-run transcripts saved under /tmp/zekra_hf_probe/"
                        "<timestamp>/run_<N>/. Aggregate summary written "
                        "incrementally after each run.")
    parser.add_argument("--pool", type=int, default=0,
                        help="Spawn N isolated Flutter instances (each with "
                        "its own ObjectBox dir, no Gemma loaded). Workers "
                        "round-robin through the pool, every scenario gets "
                        "an exclusive instance — no shared-store interference. "
                        "Default 0 = use the existing single Flutter instance.")
    parser.add_argument("--all-scenarios", action="store_true",
                        help="Run every scenario in macos_chat_harness.SCENARIOS "
                        "(currently 882) instead of the 15 PROBE_IDS. Use for "
                        "full SFT corpus generation, not iterative probing.")
    parser.add_argument("--patients-per-scenario", type=int, default=1,
                        help="When >1, rotate through ENRICHED patient profiles "
                        "so each scenario runs N times with N different patients. "
                        "Each (scenario, patient) pair is a unique conversation. "
                        "Default 1 = uses POOL_NAME (Mary) for everything.")
    args = parser.parse_args()

    load_dotenv(REPO_ROOT / ".env")
    token = os.environ.get("HF_TOKEN")
    if not token:
        sys.exit("HF_TOKEN not in .env or environment")

    if args.all_scenarios:
        ids = [s.id for s in SCENARIOS]
    else:
        ids = [s.strip() for s in args.ids.split(",")] if args.ids else PROBE_IDS
    by_id = {s.id: s for s in SCENARIOS}
    selected = [by_id[sid] for sid in ids if sid in by_id]
    missing = [sid for sid in ids if sid not in by_id]
    if missing:
        print(f"[probe] WARN: missing scenarios {missing}", flush=True)

    pool: FlutterPool | None = None
    if args.pool > 0:
        print(f"[probe] starting Flutter pool with {args.pool} instances "
              f"(boot ~30-90s for first, then parallel for rest)...", flush=True)
        pool = FlutterPool(n=args.pool)
        pool.start()
        # Seed Mary into every pool instance so each has the patient context.
        pool_entry = {"name": POOL_NAME, **ENRICHED[POOL_NAME]}
        for inst in pool.instances:
            summary = seed_pool_entry(inst.vm, pool_entry)
            print(f"[probe] instance {inst.idx} seeded: {summary}", flush=True)
        # System prompt + tools are identical across instances (same code).
        system_prompt, tools = extract_zekra_context(pool.instances[0].vm)
        vm = None  # not used in pool mode
    else:
        print(f"[probe] connecting to Flutter via DDS...", flush=True)
        vm = connect()
        pool_entry = {"name": POOL_NAME, **ENRICHED[POOL_NAME]}
        summary = seed_pool_entry(vm, pool_entry)
        print(f"[probe] {summary}", flush=True)
        system_prompt, tools = extract_zekra_context(vm)

    print(f"[probe] system prompt {len(system_prompt)} chars, {len(tools)} tools", flush=True)

    # ─── Job-based mode: each (scenario, patient) pair = one conversation ───
    # Used for SFT corpus generation. Worker re-seeds patient per task so
    # every conversation has a unique patient context. Skips the --runs
    # repetition loop below.
    if args.patients_per_scenario > 1:
        if pool is None:
            sys.exit("--patients-per-scenario > 1 requires --pool > 0 for isolation")
        patient_names = list(ENRICHED.keys())
        if args.patients_per_scenario > len(patient_names):
            sys.exit(f"--patients-per-scenario ({args.patients_per_scenario}) > "
                     f"available ENRICHED patients ({len(patient_names)})")

        # Job list: each scenario × N patients (rotating start so coverage is even).
        jobs: list[tuple] = []
        for sc_idx, sc in enumerate(selected):
            start = sc_idx % len(patient_names)
            for k in range(args.patients_per_scenario):
                patient = patient_names[(start + k) % len(patient_names)]
                jobs.append((sc, patient))
        print(f"[probe] job mode: {len(selected)} scenarios × "
              f"{args.patients_per_scenario} patients = {len(jobs)} conversations",
              flush=True)

        # Per-patient system_prompt cache so we don't re-extract for repeats.
        patient_prompts: dict[str, str] = {}
        cache_lock = threading.Lock()

        def get_prompt_for(patient_name: str, inst_vm) -> str:
            with cache_lock:
                cached = patient_prompts.get(patient_name)
            if cached is not None:
                return cached
            sp, _ = extract_zekra_context(inst_vm)
            with cache_lock:
                patient_prompts[patient_name] = sp
            return sp

        def job_worker(job):
            sc, patient = job
            client = InferenceClient(model=args.model, provider=args.provider,
                                     token=token)
            inst = pool.acquire()
            try:
                wipe_full(inst.vm)
                seed_pool_entry(inst.vm, {"name": patient, **ENRICHED[patient]})
                sp = get_prompt_for(patient, inst.vm)
                res = run_scenario(client, inst.vm, sc, sp, tools,
                                   isolated=True, vm_lock=None)
                res["patient"] = patient
            except Exception as exc:
                traceback.print_exc()
                res = {"id": sc.id, "patient": patient, "error": str(exc)}
            finally:
                pool.release(inst)
            flags_part = f" [{','.join(res.get('auto_flags', []))}]" if res.get("auto_flags") else ""
            last_text = ""
            if res.get("turns"):
                last_text = res["turns"][-1].get("final_text") or "(tool-only turn)"
            print(f"  [{sc.id}/{patient}]{flags_part} {last_text[:100]}", flush=True)
            return job, res

        session_dir = REPO_ROOT / "data" / "probe_runs" / f"{int(time.time())}_jobmode"
        session_dir.mkdir(parents=True, exist_ok=True)
        out_log = session_dir / "log"
        out_log.write_text("")
        json_out = session_dir / "results.jsonl"
        summary_path = session_dir / "summary.json"
        print(f"[probe] session dir: {session_dir}", flush=True)

        aggregate = {sc.id: {"name": sc.name, "runs": []} for sc in selected}
        completed = 0
        n_errors = 0
        n_flagged = 0
        overall_t0 = time.time()

        with ThreadPoolExecutor(max_workers=args.parallel) as ex, \
             json_out.open("w", encoding="utf-8") as fjsonl:
            for job, res in ex.map(job_worker, jobs):
                sc, patient = job
                completed += 1
                if "error" in res:
                    n_errors += 1
                if res.get("auto_flags"):
                    n_flagged += 1

                row = {
                    "scenario_id": sc.id, "scenario_name": sc.name,
                    "patient": patient,
                    "turns": res.get("turns", []),
                    "auto_flags": res.get("auto_flags", []),
                    "error": res.get("error"),
                }
                fjsonl.write(json.dumps(row, ensure_ascii=False) + "\n")
                fjsonl.flush()

                turn_finals = [t.get("final_text") for t in res.get("turns", [])]
                aggregate[sc.id]["runs"].append({
                    "patient": patient,
                    "auto_flags": res.get("auto_flags", []),
                    "turn_finals": turn_finals,
                    "error": res.get("error"),
                })
                summary_path.write_text(json.dumps(aggregate, indent=2, ensure_ascii=False))

                if completed % 50 == 0:
                    elapsed = time.time() - overall_t0
                    rate = completed / elapsed if elapsed > 0 else 0
                    eta = (len(jobs) - completed) / rate if rate > 0 else 0
                    err_rate = n_errors / completed * 100
                    flag_rate = n_flagged / completed * 100
                    print(f"\n=== Checkpoint {completed}/{len(jobs)} "
                          f"({elapsed/60:.1f}min, {rate:.2f}/s, ETA {eta/60:.1f}min) "
                          f"errors={n_errors} ({err_rate:.1f}%) "
                          f"flagged={n_flagged} ({flag_rate:.1f}%) ===", flush=True)
                    flag_breakdown: dict = {}
                    for sid, agg in aggregate.items():
                        for r in agg["runs"]:
                            for f in r["auto_flags"]:
                                flag_breakdown[f] = flag_breakdown.get(f, 0) + 1
                    if flag_breakdown:
                        top = sorted(flag_breakdown.items(), key=lambda x: -x[1])[:5]
                        print(f"    Top flag patterns: {top}", flush=True)
                    print("", flush=True)

        overall_elapsed = time.time() - overall_t0
        print(f"\n[probe] job mode done: {completed} conversations in "
              f"{overall_elapsed:.1f}s ({overall_elapsed/60:.1f}min, "
              f"{completed/overall_elapsed:.2f}/s)", flush=True)
        print(f"[probe] final: errors={n_errors} ({n_errors/completed*100:.1f}%), "
              f"flagged={n_flagged} ({n_flagged/completed*100:.1f}%)", flush=True)
        print(f"[probe] session: {session_dir}", flush=True)
        print(f"[probe] jsonl: {json_out}", flush=True)
        print(f"[probe] summary: {summary_path}", flush=True)
        if pool is not None:
            pool.stop()
        return

    # Mode resolution:
    #   pool > 0 → always isolated (each worker holds an exclusive instance)
    #   pool == 0, parallel == 1 → isolated per-scenario wipe on shared vm
    #   pool == 0, parallel > 1 → shared store, no per-scenario isolation
    if pool is not None:
        isolated = True
    else:
        isolated = args.parallel <= 1
        if isolated:
            vm.evaluate("(testHelpState..reset()).nextStep")
        else:
            wipe_test_data(vm)
            for sc in selected:
                if sc.pre_setup:
                    res = vm.evaluate(sc.pre_setup)
                    if "error" in res:
                        print(f"  [pre_setup WARN {sc.id}] {res['error'].get('message', '?')[:120]}", flush=True)
            vm.evaluate("(testHelpState..reset()).nextStep")

    if pool is not None:
        mode_label = f" (Flutter pool x{args.pool}, isolated per-scenario)"
    elif isolated:
        mode_label = " (isolated per-scenario wipe, shared vm)"
    else:
        mode_label = " (shared store, expect write interference)"
    print(f"[probe] running {len(selected)} scenarios via HF '{args.provider}' "
          f"with parallelism {args.parallel}{mode_label}, runs={args.runs}", flush=True)

    # Per-session output dir keeps every run's transcripts + a rolling
    # aggregate. Single-run mode also writes back to /tmp/zekra_hf_probe.{log,json}
    # so existing tools that grep those still work.
    # Lives under the repo so probe history survives reboot.
    session_dir = REPO_ROOT / "data" / "probe_runs" / str(int(time.time()))
    session_dir.mkdir(parents=True, exist_ok=True)
    summary_path = session_dir / "summary.json"
    print(f"[probe] session dir: {session_dir}", flush=True)

    # Aggregate across runs: per-scenario list of (run_idx, flags, final_text per turn).
    aggregate: dict = {sc.id: {"name": sc.name, "runs": []} for sc in selected}

    def write_log_entry(out_log: Path, scenario, res):
        with out_log.open("a", encoding="utf-8") as f:
            f.write(f"\n========== {scenario.id}: {scenario.name} ==========\n")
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

    def health_check(run_idx: int, results: list[dict]) -> dict:
        """Quick smell test on this run's results. Returns counts; prints a
        line summarizing breakage rate so the operator sees rot fast."""
        total = len(results)
        errors = sum(1 for r in results if "error" in r)
        flagged = sum(1 for r in results if r.get("auto_flags"))
        empty = sum(
            1 for r in results
            if r.get("turns") and not any(
                (t.get("final_text") or "").strip() for t in r["turns"]
            )
        )
        bad = errors + (empty - errors if empty > errors else 0)
        verdict = "OK" if bad == 0 and flagged == 0 else (
            "WARN" if (bad + flagged) <= total // 3 else "BAD"
        )
        print(f"[run {run_idx}/{args.runs}] {verdict} — {total} scenarios, "
              f"{errors} errors, {flagged} auto_flagged, {empty} empty replies",
              flush=True)
        return {"errors": errors, "flagged": flagged, "empty": empty, "verdict": verdict}

    def worker(scenario):
        # Fresh client per worker — each holds its own HTTP session.
        client = InferenceClient(
            model=args.model, provider=args.provider, token=token,
        )
        # In pool mode each worker grabs an exclusive instance → no DDS lock
        # needed (no contention). In shared mode, all workers share `vm` →
        # use DDS_LOCK to serialize tool dispatch + isolated wipes.
        if pool is not None:
            inst = pool.acquire()
            try:
                res = run_scenario(client, inst.vm, scenario, system_prompt,
                                   tools, isolated=True, vm_lock=None)
            except Exception as exc:
                traceback.print_exc()
                res = {"id": scenario.id, "error": str(exc)}
            finally:
                pool.release(inst)
        else:
            try:
                res = run_scenario(client, vm, scenario, system_prompt, tools,
                                   isolated=isolated, vm_lock=DDS_LOCK)
            except Exception as exc:
                traceback.print_exc()
                res = {"id": scenario.id, "error": str(exc)}
        flags_part = f" [{','.join(res.get('auto_flags', []))}]" if res.get("auto_flags") else ""
        last_text = ""
        if res.get("turns"):
            last_text = res["turns"][-1].get("final_text") or "(tool-only turn)"
        print(f"  [{scenario.id}]{flags_part} {last_text[:140]}", flush=True)
        return scenario, res

    overall_t0 = time.time()
    for run_idx in range(1, args.runs + 1):
        run_dir = session_dir / f"run_{run_idx:02d}"
        run_dir.mkdir(exist_ok=True)
        out_log = run_dir / "log"
        json_out = run_dir / "results.json"
        out_log.write_text("")
        results: dict = {"pool": POOL_NAME, "run": run_idx, "scenarios": []}

        # When running in isolated mode (pool or single-vm parallel=1),
        # run_scenario does its own wipe per scenario. When NOT isolated, the
        # per-batch wipe + pre_setups need to be redone at the start of each
        # run (the previous run mutated the store).
        if pool is None and not isolated and run_idx > 1:
            wipe_test_data(vm)
            for sc in selected:
                if sc.pre_setup:
                    res = vm.evaluate(sc.pre_setup)
                    if "error" in res:
                        print(f"  [pre_setup WARN {sc.id}] {res['error'].get('message', '?')[:120]}", flush=True)
            vm.evaluate("(testHelpState..reset()).nextStep")
        elif pool is None and isolated and run_idx > 1:
            vm.evaluate("(testHelpState..reset()).nextStep")
        elif pool is not None and run_idx > 1:
            for inst in pool.instances:
                inst.vm.evaluate("(testHelpState..reset()).nextStep")

        run_t0 = time.time()
        print(f"\n[run {run_idx}/{args.runs}] starting...", flush=True)

        with ThreadPoolExecutor(max_workers=args.parallel) as ex:
            for scenario, res in ex.map(worker, selected):
                results["scenarios"].append(res)
                write_log_entry(out_log, scenario, res)
                json_out.write_text(json.dumps(results, indent=2, ensure_ascii=False))

                # Append to aggregate as we go so a mid-run crash still leaves
                # partial summary on disk.
                turn_finals = [t.get("final_text") for t in res.get("turns", [])]
                aggregate[scenario.id]["runs"].append({
                    "run_idx": run_idx,
                    "auto_flags": res.get("auto_flags", []),
                    "turn_finals": turn_finals,
                    "error": res.get("error"),
                })
                summary_path.write_text(json.dumps(aggregate, indent=2, ensure_ascii=False))

        run_elapsed = time.time() - run_t0
        health = health_check(run_idx, results["scenarios"])
        print(f"[run {run_idx}/{args.runs}] done in {run_elapsed:.1f}s "
              f"→ {run_dir}", flush=True)

        # Periodic checkpoint summary every 50 runs so a long overnight run
        # leaves readable progress markers instead of just timing lines.
        if run_idx % 50 == 0 and run_idx < args.runs:
            elapsed_so_far = time.time() - overall_t0
            avg = elapsed_so_far / run_idx
            print(f"\n=== Checkpoint after {run_idx} runs "
                  f"({elapsed_so_far/60:.1f} min, {avg:.1f}s/run avg) ===", flush=True)
            for sid, agg in aggregate.items():
                runs = agg["runs"]
                if not runs:
                    continue
                n = len(runs)
                flag_counter: dict = {}
                for r in runs:
                    for f in r["auto_flags"]:
                        flag_counter[f] = flag_counter.get(f, 0) + 1
                errors = sum(1 for r in runs if r.get("error"))
                turn_count = max(len(r["turn_finals"]) for r in runs) if runs else 0
                diversity = []
                for ti in range(turn_count):
                    uniq = {r["turn_finals"][ti] for r in runs
                            if ti < len(r["turn_finals"]) and r["turn_finals"][ti]}
                    diversity.append(len(uniq))
                flag_part = " ".join(f"{f}={c}/{n}" for f, c in flag_counter.items()) or "clean"
                print(f"  {sid}: {flag_part}, errors={errors}/{n}, "
                      f"turn-diversity={diversity}", flush=True)
            print("", flush=True)

    # Final cross-run summary: per-scenario flag rate + reply diversity.
    overall_elapsed = time.time() - overall_t0
    print(f"\n[probe] all {args.runs} runs done in {overall_elapsed:.1f}s "
          f"({overall_elapsed/args.runs:.1f}s avg)", flush=True)
    print(f"\n=== Cross-run summary ({args.runs} runs) ===", flush=True)
    for sid, agg in aggregate.items():
        runs = agg["runs"]
        if not runs:
            continue
        n = len(runs)
        flag_counter: dict = {}
        for r in runs:
            for f in r["auto_flags"]:
                flag_counter[f] = flag_counter.get(f, 0) + 1
        errors = sum(1 for r in runs if r.get("error"))
        # Distinct final replies per turn position
        turn_count = max(len(r["turn_finals"]) for r in runs) if runs else 0
        diversity_per_turn = []
        for ti in range(turn_count):
            uniq = {r["turn_finals"][ti] for r in runs
                    if ti < len(r["turn_finals"]) and r["turn_finals"][ti]}
            diversity_per_turn.append(len(uniq))
        flag_part = " ".join(f"{f}={c}/{n}" for f, c in flag_counter.items()) or "clean"
        print(f"  {sid}: {flag_part}, errors={errors}/{n}, "
              f"turn-diversity={diversity_per_turn}", flush=True)

    # Mirror the latest run to /tmp/zekra_hf_probe.{log,json} for back-compat
    # with anything that greps the legacy path.
    legacy_log = Path("/tmp/zekra_hf_probe.log")
    legacy_json = Path("/tmp/zekra_hf_probe.json")
    last_run_dir = session_dir / f"run_{args.runs:02d}"
    if (last_run_dir / "log").exists():
        legacy_log.write_text((last_run_dir / "log").read_text())
    if (last_run_dir / "results.json").exists():
        legacy_json.write_text((last_run_dir / "results.json").read_text())
    print(f"\n[probe] session: {session_dir}", flush=True)
    print(f"[probe] aggregate: {summary_path}", flush=True)
    print(f"[probe] last-run mirror: {legacy_log}, {legacy_json}", flush=True)

    if pool is not None:
        pool.stop()


if __name__ == "__main__":
    main()
