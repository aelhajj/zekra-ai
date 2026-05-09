"""Live chat probe — drive a focused subset of scenarios through the running
Flutter app's `gemmaService` via DDS, then dump readable transcripts.

Targets the user's concerns:
- Does the live E4B model jump to "look at pictures?" / menu offers on bare
  greetings?
- Does it volunteer facts from "About them" the patient never asked about?
- Do tools dispatch correctly (check_meds, today_summary, make_note, lookup,
  create_reminder, tell_me_about, get_help, where_am_i)?

Single-purpose script — distinct from `macos_chat_harness.py` (runs all 668)
and `teacher_dataset_gen.py` (uses 26B teacher, not the live E4B).
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))
sys.path.insert(0, str(REPO_ROOT / "data" / "finetune" / "synthetic"))

from macos_chat_harness import (  # noqa: E402
    SCENARIOS,
    connect,
    run_scenario,
    fetch_profile,
    wipe_test_data,
    ensure_demo_seeded,
    dart_string_literal,
    file_path_for,
    await_file,
)
from enriched_pool import ENRICHED  # noqa: E402

POOL_NAME = "Mary"


def seed_mary_pool(vm):
    """Seed the Mary pool entry so the model has actual patient context.
    Without this, the patient profile is empty and 'fact-volunteering' tests
    are uninformative — the model has nothing to leak."""
    pool_entry = {"name": POOL_NAME, **ENRICHED[POOL_NAME]}
    out = file_path_for("probe_seed")
    if out.exists():
        out.unlink()
    payload = json.dumps(pool_entry, ensure_ascii=False)
    expr = (
        f"seedFromPoolEntry(store: ZekraStore(objectboxStore), "
        f"poolEntry: jsonDecode({dart_string_literal(payload)}) as Map<String,dynamic>)"
        f".then((s) => File(r'{out}').writeAsStringSync('seeded:p=' + s.people.toString()"
        f" + ',m=' + s.memories.toString() + ',r=' + s.relationships.toString()))"
        f".catchError((e, st) => File(r'{out}').writeAsStringSync('seed-err: ' + e.toString()))"
    )
    res = vm.evaluate(expr)
    if "error" in res:
        raise RuntimeError(f"seed evaluate failed: {res['error']}")
    body = await_file(out, timeout_s=30)
    if not body.startswith("seeded"):
        raise RuntimeError(f"seed failed: {body}")
    print(f"[probe] seeded {POOL_NAME}: {body}", flush=True)

# Scenarios picked to surface the user's stated concerns.
PROBE_IDS = [
    # — Greeting / drift to menus
    "A_greet",
    "N_long_chat",
    "A2_greet_followup",
    "B_smalltalk",
    # — About-them volunteering
    "Q_about_self",
    # — Tool dispatch (each major tool)
    "F_meds",
    "E_today",
    "C_make_note",
    "D_note_then_lookup",
    "G_reminder",
    # — tell_me_about cascading
    "JU_keys_fuzzy_match",
    "JR_lost_keys_arc",
    # — Distress + ramp
    "P_low_distress",
    # — No-tool negatives
    "NN1_should_call_sarah",
    "RW1_random_color_remark",
]


def main():
    by_id = {s.id: s for s in SCENARIOS}
    missing = [sid for sid in PROBE_IDS if sid not in by_id]
    if missing:
        print(f"[probe] WARN: missing scenarios {missing}", flush=True)

    vm = connect()
    profile = fetch_profile(vm)
    print(f"[probe] patient profile: {profile}", flush=True)

    wipe_test_data(vm)
    seed_mary_pool(vm)
    profile = fetch_profile(vm)
    print(f"[probe] post-seed profile: {profile}", flush=True)

    out_log = Path("/tmp/zekra_chat_demo.log")
    out_log.write_text("")  # truncate

    results = {"profile": profile, "scenarios": []}
    for sid in PROBE_IDS:
        if sid not in by_id:
            continue
        scenario = by_id[sid]
        try:
            res = run_scenario(vm, scenario)
            results["scenarios"].append(res)
            with out_log.open("a", encoding="utf-8") as f:
                f.write(f"\n========== {sid}: {scenario.name} ==========\n")
                for turn in res.get("turns", []):
                    f.write(f"\nUSER: {turn.get('user_text')}\n")
                    for h in turn.get("hops", []):
                        tool = h.get("tool")
                        args = h.get("args")
                        tool_result = h.get("tool_result")
                        if tool:
                            f.write(
                                f"  TOOL[{tool}]({args})\n"
                                f"     → {str(tool_result)[:300]}\n"
                            )
                        body = h.get("response_body")
                        if body:
                            f.write(f"  ASSISTANT: {body}\n")
                    final = turn.get("final_text")
                    if final:
                        f.write(f"  FINAL: {final}\n")
                f.write("\n")
        except Exception as e:
            print(f"[probe] {sid} FAILED: {e}", flush=True)
            results["scenarios"].append({"id": sid, "error": str(e)})
            try:
                vm.ws.close()
            except Exception:
                pass
            # Reconnect with retries — Flutter may need a few seconds
            # after a DDS drop; don't bail the whole probe on one timeout.
            import time
            reconnected = False
            for attempt in range(5):
                time.sleep(3 * (attempt + 1))
                try:
                    vm = connect()
                    reconnected = True
                    print(f"[probe] reconnected on attempt {attempt + 1}", flush=True)
                    break
                except Exception as e2:
                    print(f"[probe] reconnect attempt {attempt + 1} failed: {e2}", flush=True)
            if not reconnected:
                print("[probe] giving up — Flutter unreachable after 5 attempts", flush=True)
                break

    json_out = Path("/tmp/zekra_chat_demo.json")
    json_out.write_text(json.dumps(results, indent=2, ensure_ascii=False))
    print(f"\n[probe] log → {out_log}\n[probe] json → {json_out}", flush=True)


if __name__ == "__main__":
    main()
