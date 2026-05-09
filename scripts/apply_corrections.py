"""Apply hand-written corrections from /tmp/zekra_corrections/all_corrections.jsonl
to flagged rows in a probe's results.jsonl, producing the final corrected SFT corpus.

Each correction targets a specific (scenario_id, patient, turn) and replaces the
flawed `final_text` with the doctrine-correct rewrite. After applying, we re-check
the row against AUTO_FLAGS — anything still flagged stays in `auto_flags` so it
can be triaged.

Output:
    corrected.jsonl   — clean rows + corrected rows (the SFT corpus)
    uncorrected.jsonl — rows that were flagged but had no correction available
                        (e.g. flagged after this batch was prepared)

Usage:
    .venv/bin/python3 scripts/apply_corrections.py \\
        data/probe_runs/<session>/results.jsonl \\
        --corrections /tmp/zekra_corrections/all_corrections.jsonl
"""

import argparse
import json
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))
from teacher_dataset_gen import AUTO_FLAGS  # noqa: E402


def per_text_flags(text: str) -> list[str]:
    if not text:
        return []
    return [
        name for name, pat in AUTO_FLAGS.items()
        if pat.search(text) and not (name == "identity_flip" and "I am Zekra" in text)
    ]


def conversation_flags(turns: list[dict]) -> list[str]:
    all_text = " ".join((t.get("final_text") or "") for t in turns)
    return per_text_flags(all_text)


def apply_to_row(row: dict, corrections_for_row: list[dict]) -> dict:
    """corrections_for_row: list of {turn, old, new} entries for this (scenario_id, patient)."""
    pre_flags = list(row.get("auto_flags") or [])
    turns = row.get("turns") or []

    applied = []
    for c in corrections_for_row:
        ti = c["turn"]
        if ti < 0 or ti >= len(turns):
            applied.append({"error": f"turn index {ti} out of range", **c})
            continue
        turn = turns[ti]
        original = (turn.get("final_text") or "").strip()
        # Sanity: the old_text in the correction should match what's in the row.
        # If not, it means results.jsonl drifted — log but still apply.
        if original != c["old"].strip():
            applied.append({"warning": "text mismatch", "expected": c["old"], "found": original, **c})
        turn["final_text"] = c["new"]
        applied.append({"applied": True, "turn": ti, "old": original, "new": c["new"]})

    final_flags = conversation_flags(turns)
    row["auto_flags_pre_correction"] = pre_flags
    row["auto_flags"] = final_flags
    row["corrected"] = True
    row["corrections_applied"] = applied
    return row


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", help="results.jsonl from a probe session")
    parser.add_argument("--corrections", required=True,
                        help="all_corrections.jsonl with hand-written rewrites")
    parser.add_argument("--output", default=None,
                        help="Output (default: corrected.jsonl alongside input)")
    parser.add_argument("--uncorrected-output", default=None,
                        help="Output for flagged rows without corrections "
                             "(default: uncorrected.jsonl alongside input)")
    parser.add_argument("--keep-errored", action="store_true",
                        help="Keep rows with `error` set (default: drop them)")
    args = parser.parse_args()

    inp = Path(args.input)
    corrections_path = Path(args.corrections)
    out = Path(args.output) if args.output else inp.parent / "corrected.jsonl"
    uncorrected_out = (Path(args.uncorrected_output) if args.uncorrected_output
                       else inp.parent / "uncorrected.jsonl")

    rows = [json.loads(l) for l in inp.read_text().splitlines() if l.strip()]
    corrections = [json.loads(l) for l in corrections_path.read_text().splitlines() if l.strip()]

    # Group corrections by (scenario_id, patient)
    by_key: dict[tuple[str, str], list[dict]] = {}
    for c in corrections:
        by_key.setdefault((c["scenario_id"], c["patient"]), []).append(c)

    print(f"[apply] {len(rows)} rows, {len(corrections)} corrections covering "
          f"{len(by_key)} unique (scenario, patient) pairs", flush=True)

    final_rows: list[dict] = []
    uncorrected: list[dict] = []
    stats = {
        "clean": 0, "errored_dropped": 0, "errored_kept": 0,
        "corrected_clean": 0, "corrected_still_flagged": 0,
        "flagged_no_correction": 0,
    }

    for r in rows:
        if r.get("error"):
            if args.keep_errored:
                final_rows.append(r)
                stats["errored_kept"] += 1
            else:
                stats["errored_dropped"] += 1
            continue

        flags = r.get("auto_flags") or []
        key = (r["scenario_id"], r["patient"])
        corr_list = by_key.get(key)

        # Apply corrections if they exist (regardless of flag state — therapy
        # corrections target rows that passed the regex but contain therapy-speak)
        if corr_list:
            corrected_row = apply_to_row(r, corr_list)
            if corrected_row.get("auto_flags"):
                stats["corrected_still_flagged"] += 1
                uncorrected.append(corrected_row)
            else:
                final_rows.append(corrected_row)
                if flags:
                    stats["corrected_clean"] += 1
                else:
                    stats["clean_with_therapy_fix"] = stats.get("clean_with_therapy_fix", 0) + 1
            continue

        # No correction available
        if not flags:
            final_rows.append(r)
            stats["clean"] += 1
        else:
            uncorrected.append(r)
            stats["flagged_no_correction"] += 1

    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", encoding="utf-8") as f:
        for r in final_rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")

    if uncorrected:
        with uncorrected_out.open("w", encoding="utf-8") as f:
            for r in uncorrected:
                f.write(json.dumps(r, ensure_ascii=False) + "\n")

    print(f"\n[apply] wrote {len(final_rows)} rows -> {out}")
    if uncorrected:
        print(f"[apply] wrote {len(uncorrected)} uncorrected rows -> {uncorrected_out}")
    print()
    for k, v in stats.items():
        print(f"  {k}: {v}")


if __name__ == "__main__":
    main()
