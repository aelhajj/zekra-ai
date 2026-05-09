"""Micro-benchmark for HF Inference Providers serving Gemma 4.

Strips away the agent harness — no tools, no DDS, no multi-turn — to confirm
that raw model.generate() latency is what we think it is. Tests both
gemma-4-26B-A4B-it (MoE, 4B active) and gemma-4-31B-it (dense), across
each provider that lists the model as live.

Two phases per (model, provider):
  - Single sequential call, 3x for warm/cold/warm
  - 10 concurrent calls

Run: .venv/bin/python3 scripts/hf_bench.py
"""

from __future__ import annotations

import os
import statistics
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

from dotenv import load_dotenv
from huggingface_hub import InferenceClient

REPO_ROOT = Path(__file__).resolve().parent.parent
load_dotenv(REPO_ROOT / ".env")
TOKEN = os.environ.get("HF_TOKEN")
if not TOKEN:
    sys.exit("HF_TOKEN missing")

MATRIX = [
    ("google/gemma-4-26B-A4B-it", "auto"),
    ("google/gemma-4-26B-A4B-it", "deepinfra"),
    ("google/gemma-4-26B-A4B-it", "featherless-ai"),
    ("google/gemma-4-26B-A4B-it", "novita"),
    ("google/gemma-4-31B-it", "auto"),
    ("google/gemma-4-31B-it", "together"),
    ("google/gemma-4-31B-it", "deepinfra"),
    ("google/gemma-4-31B-it", "featherless-ai"),
]

SYSTEM = "You are Zekra, a memory care companion. Reply briefly."
USER = "Hello, how are you today?"
MAX_TOKENS = 80


def out(s: str) -> None:
    print(s, flush=True)


def one_call(model: str, provider: str) -> tuple[float, str]:
    client = InferenceClient(model=model, provider=provider, token=TOKEN)
    t0 = time.time()
    try:
        r = client.chat.completions.create(
            messages=[
                {"role": "system", "content": SYSTEM},
                {"role": "user", "content": USER},
            ],
            max_tokens=MAX_TOKENS,
        )
        latency = time.time() - t0
        content = (r.choices[0].message.content or "").strip()
        return latency, content[:80] if content else "<EMPTY>"
    except Exception as exc:
        return time.time() - t0, f"<ERROR: {type(exc).__name__}: {str(exc)[:80]}>"


def bench_seq(model: str, provider: str, n: int = 3):
    latencies = []
    contents = []
    for _ in range(n):
        lat, content = one_call(model, provider)
        latencies.append(lat)
        contents.append(content)
    return latencies, contents


def bench_concurrent(model: str, provider: str, n: int = 10):
    t0 = time.time()
    latencies = []
    empties = 0
    with ThreadPoolExecutor(max_workers=n) as ex:
        futures = [ex.submit(one_call, model, provider) for _ in range(n)]
        for f in as_completed(futures):
            lat, content = f.result()
            latencies.append(lat)
            if content == "<EMPTY>" or content.startswith("<ERROR"):
                empties += 1
    wall = time.time() - t0
    return wall, latencies, empties


def main():
    out(f"{'model':<35} {'provider':<16} {'lat':<8} reply")
    out("-" * 120)
    for model, provider in MATRIX:
        lat, content = one_call(model, provider)
        out(f"{model:<35} {provider:<16} {lat:<8.2f} {content}")


if __name__ == "__main__":
    main()
