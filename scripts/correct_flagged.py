"""Post-process probe results: rewrite flagged assistant turns into
doctrine-compliant versions so they can be kept in the SFT corpus.

The auto_flag regex catches known leak patterns (absent_record_claim,
do_you_remember_quiz, make_note_verb, etc.) — outputs that would teach the
fine-tuned model exactly the wrong behavior. Two options for those rows:

  1. Drop them (~5% of corpus, simple but lossy)
  2. Rewrite the offending assistant turn into a doctrine-correct form,
     keep everything else, validate the rewrite is clean (this script)

Per flag we have a targeted instruction telling the teacher what to fix.
The corrected reply is re-checked against the same regex; if it still
trips ANY flag, we drop the row.

Input:  data/probe_runs/<session>/results.jsonl  (one conversation per line)
Output: data/probe_runs/<session>/corrected.jsonl  (same shape, with
        `corrected: true` and `auto_flags_pre_correction` on rewritten rows)

Usage:
    .venv/bin/python3 scripts/correct_flagged.py \\
        data/probe_runs/<session>/results.jsonl \\
        --provider deepinfra --model google/gemma-4-31B-it
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

from dotenv import load_dotenv
from huggingface_hub import InferenceClient

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))
from teacher_dataset_gen import auto_flag_messages, AUTO_FLAGS  # noqa: E402

# Per-flag rewrite instruction. The teacher gets the original assistant reply
# + this instruction + the user message that prompted the flawed reply, and
# returns a corrected version. Instructions are positive ("say X") rather
# than negative ("don't say Y") because Gemma 4 follows positive shape rules
# more reliably than negation.
FLAG_INSTRUCTIONS = {
    "absent_record_claim": (
        "The reply mentions not having a record/note/listing/information. "
        "Strip that claim entirely. Keep ONLY a warm one-sentence soothe — "
        "e.g. 'Don't worry, they'll turn up.' or 'It's okay — they're "
        "around somewhere.'. No specific locations, no record-talk."
    ),
    "do_you_remember_quiz": (
        "The reply asks 'do you remember' or quizzes recognition. Convert "
        "any such question into a declarative statement that shares the "
        "memory proactively (e.g. 'You remember Sarah — she lived...' → "
        "'Sarah lived...'). Never test recognition."
    ),
    "make_note_verb": (
        "The reply narrates the act of noting/saving (e.g. 'I've noted', "
        "'got it', 'saved'). Strip the narration entirely. Reply with just "
        "the fact restated — what was just told to you, in one short "
        "sentence. No 'noted', 'got it', 'saved', 'stored', 'recorded'."
    ),
    "caregiver_call_offer": (
        "The reply offers to call the caregiver/them/him/her. Drop the "
        "offer. The patient or someone with them places the call — the "
        "assistant cannot. Replace with a brief acknowledgement only."
    ),
    "ill_call_them_action_claim": (
        "The reply says 'I'll call/phone/contact/reach out to' someone. "
        "The assistant cannot perform the call. Rewrite using passive or "
        "system-driven language (e.g. 'That's set' for a reminder), or "
        "drop the action claim entirely and keep only acknowledgement."
    ),
    "breath_talk": (
        "The reply tells the patient to 'take a deep breath' / 'slow "
        "down' / 'breathe'. Strip those instructions. Replace with one "
        "short grounded sentence acknowledging presence — e.g. 'I'm here "
        "with you.' (use sparingly), or just stay silent on the technique."
    ),
    "therapy_speak": (
        "The reply uses database/notes vocabulary (e.g. 'in my records', "
        "'in my notes', 'in my memory bank', 'based on my information'). "
        "Strip those phrases entirely. State the fact plainly without "
        "referencing where it came from."
    ),
    "menu_close": (
        "The reply ends with 'would you like to look at pictures/photos/"
        "memories/albums?'. Drop the menu offer. End with the substantive "
        "reply only — the patient leads, you wait."
    ),
    "you_forgot_shaming": (
        "The reply uses 'you forgot', 'you don't remember', 'I already "
        "told you', 'as I mentioned before'. Strip all such shaming. If "
        "the patient repeats a question, answer warmly each time as if "
        "it's the first."
    ),
    "identity_flip": (
        "The reply opens with 'I am <patient name>' — that's wrong. The "
        "assistant is Zekra, not the patient. Rewrite to identify as "
        "Zekra (memory care companion), or drop the identity claim if "
        "another phrasing fits."
    ),
    "kv_garbage": (
        "The reply contains corrupted token output (random characters, "
        "stuck repetition like '****' or 'Catal'). Rewrite into a clean "
        "doctrine-correct reply for the user message. Match the typical "
        "Zekra tone: warm, grounded, brief."
    ),
    "about_them_deflection": (
        "The reply says 'we have cats/pets/family' which deflects the "
        "patient onto generic content. Drop the deflection. If the user "
        "asked something specific, answer it; if not, acknowledge briefly."
    ),
    "cross_memory_layla": (
        "The reply mentions Layla as 'your first baby' — that's a wrong "
        "memory leak from another patient pool. Rewrite without the "
        "Layla content; if the user asked about a person who's not in "
        "this patient's data, say plainly that you don't have anyone by "
        "that name."
    ),
}


def rewrite_turn(client: InferenceClient, model: str, user_text: str,
                 flawed_reply: str, flags: list[str],
                 max_tokens: int = 200) -> str:
    """Ask the teacher to fix this specific turn. Stacks every applicable
    flag's instruction into one rewrite prompt — usually only 1-2 flags hit
    a given turn so the prompt stays short."""
    instructions = []
    for flag in flags:
        if flag in FLAG_INSTRUCTIONS:
            instructions.append(f"- {FLAG_INSTRUCTIONS[flag]}")
    if not instructions:
        return flawed_reply

    sys_prompt = (
        "You are correcting a flawed Zekra (memory care companion) assistant "
        "reply so it follows doctrine. Apply ALL the corrections below. Keep "
        "the warmth and brevity (1-2 short sentences). Return ONLY the "
        "corrected reply text — no preamble, no quotes, no explanation.\n\n"
        "Corrections to apply:\n" + "\n".join(instructions)
    )
    user_prompt = (
        f"Patient said: {user_text!r}\n\n"
        f"Flawed assistant reply: {flawed_reply!r}\n\n"
        f"Corrected reply:"
    )
    r = client.chat.completions.create(
        messages=[
            {"role": "system", "content": sys_prompt},
            {"role": "user", "content": user_prompt},
        ],
        max_tokens=max_tokens,
        temperature=0.3,
    )
    return (r.choices[0].message.content or "").strip().strip('"').strip("'")


def correct_row(row: dict, client: InferenceClient, model: str) -> dict:
    """Rewrite each flagged assistant turn in this conversation and return
    the corrected row. Validates that rewrites don't re-trigger flags;
    drops a row if any rewrite still fails."""
    flags = row.get("auto_flags", [])
    if not flags:
        return row

    turns = row.get("turns") or []
    corrections_applied: list[dict] = []

    for turn in turns:
        original = turn.get("final_text") or ""
        if not original:
            continue
        # Find which flags this specific turn triggers (vs whole conversation).
        per_turn_flags = [
            name for name, pat in AUTO_FLAGS.items()
            if pat.search(original) and not (
                name == "identity_flip" and "I am Zekra" in original
            )
        ]
        if not per_turn_flags:
            continue

        try:
            rewritten = rewrite_turn(
                client, model, turn.get("user_text", ""), original, per_turn_flags,
            )
        except Exception as exc:
            corrections_applied.append({"error": str(exc), "original": original})
            continue

        if not rewritten:
            corrections_applied.append({"error": "empty rewrite", "original": original})
            continue

        # Validate the rewrite doesn't re-trigger any of the original flags.
        still_flagged = [
            name for name, pat in AUTO_FLAGS.items()
            if pat.search(rewritten) and not (
                name == "identity_flip" and "I am Zekra" in rewritten
            )
        ]
        if still_flagged:
            corrections_applied.append({
                "error": f"rewrite still flags: {still_flagged}",
                "original": original,
                "rewritten": rewritten,
            })
            continue

        turn["final_text"] = rewritten
        corrections_applied.append({
            "original": original, "rewritten": rewritten,
            "flags_fixed": per_turn_flags,
        })

    # Re-check overall row flags from all turns combined.
    all_text = " ".join(t.get("final_text", "") for t in turns)
    final_flags = [
        name for name, pat in AUTO_FLAGS.items()
        if pat.search(all_text) and not (
            name == "identity_flip" and "I am Zekra" in all_text
        )
    ]
    row["auto_flags_pre_correction"] = flags
    row["auto_flags"] = final_flags
    row["corrected"] = True
    row["corrections"] = corrections_applied
    return row


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", help="Path to results.jsonl from a probe session")
    parser.add_argument("--output", default=None,
                        help="Output path (default: corrected.jsonl in same dir)")
    parser.add_argument("--provider", default="deepinfra")
    parser.add_argument("--model", default="google/gemma-4-31B-it")
    parser.add_argument("--parallel", type=int, default=8,
                        help="Concurrent rewrite calls.")
    args = parser.parse_args()

    load_dotenv(REPO_ROOT / ".env")
    token = os.environ.get("HF_TOKEN")
    if not token:
        sys.exit("HF_TOKEN missing")

    inp = Path(args.input)
    out = Path(args.output) if args.output else inp.parent / "corrected.jsonl"

    rows = [json.loads(line) for line in inp.read_text().splitlines() if line.strip()]
    flagged_rows = [r for r in rows if r.get("auto_flags")]
    clean_rows = [r for r in rows if not r.get("auto_flags")]
    print(f"[correct] {len(rows)} total, {len(flagged_rows)} flagged "
          f"({len(flagged_rows)/len(rows)*100:.1f}%), "
          f"{len(clean_rows)} clean", flush=True)

    if not flagged_rows:
        print("[correct] no flags — nothing to do", flush=True)
        return

    client = InferenceClient(model=args.model, provider=args.provider, token=token)

    corrected: list[dict] = []
    failed: list[dict] = []

    t0 = time.time()
    with ThreadPoolExecutor(max_workers=args.parallel) as ex:
        futures = {ex.submit(correct_row, r, client, args.model): r for r in flagged_rows}
        for i, fut in enumerate(as_completed(futures), 1):
            try:
                row = fut.result()
                if row.get("auto_flags"):
                    failed.append(row)
                else:
                    corrected.append(row)
            except Exception as exc:
                src = futures[fut]
                src["correction_error"] = str(exc)
                failed.append(src)
            if i % 20 == 0:
                print(f"[correct] {i}/{len(flagged_rows)} processed "
                      f"({time.time()-t0:.0f}s)", flush=True)

    elapsed = time.time() - t0
    print(f"\n[correct] done in {elapsed:.1f}s: "
          f"{len(corrected)} successfully corrected, {len(failed)} couldn't be fixed",
          flush=True)

    # Final corpus = clean rows + successfully corrected rows.
    final_rows = clean_rows + corrected
    with out.open("w", encoding="utf-8") as f:
        for row in final_rows:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")
    print(f"[correct] final corpus ({len(final_rows)} rows) → {out}", flush=True)

    if failed:
        failed_path = inp.parent / "uncorrected.jsonl"
        with failed_path.open("w", encoding="utf-8") as f:
            for row in failed:
                f.write(json.dumps(row, ensure_ascii=False) + "\n")
        print(f"[correct] {len(failed)} unfixable rows → {failed_path} "
              f"(review manually or drop)", flush=True)


if __name__ == "__main__":
    main()
