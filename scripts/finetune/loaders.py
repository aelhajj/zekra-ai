"""Dataset loaders - each yields conversations in ShareGPT format.

ShareGPT message: {"from": "human"|"gpt", "value": str}
Conversation: list[Message]
"""

import ast
import csv
import json
import re
from collections.abc import Callable, Iterator
from pathlib import Path

from datasets import load_from_disk

from scripts.finetune.constants import DATA_DIR

type Message = dict[str, str]
type Conversation = list[Message]


def load_empathetic_dialogues() -> Iterator[Conversation]:
    """Empathetic Dialogues LLM-ready (19.5K, Apache-2.0). Multi-turn chat."""
    ds = load_from_disk(str(DATA_DIR / "empathetic_dialogues_llm/train"))
    for row in ds:
        conv: Conversation = []
        for turn in row["conversations"]:
            role = "human" if turn["role"] == "user" else "gpt"
            conv.append({"from": role, "value": turn["content"].strip()})
        if conv:
            yield conv


def load_mentalchat16k() -> Iterator[Conversation]:
    """MentalChat16K (16K, MIT). Single-turn instruction -> response."""
    ds = load_from_disk(str(DATA_DIR / "mentalchat16k/train"))
    for row in ds:
        inp, out = (row["input"] or "").strip(), (row["output"] or "").strip()
        if inp and out:
            yield [{"from": "human", "value": inp}, {"from": "gpt", "value": out}]


def load_mental_health_counseling() -> Iterator[Conversation]:
    """Mental Health Counseling 3.5K (real licensed professionals)."""
    ds = load_from_disk(str(DATA_DIR / "mental_health_counseling/train"))
    for row in ds:
        ctx = (row["Context"] or "").strip()
        resp = (row["Response"] or "").strip()
        if ctx and resp:
            yield [{"from": "human", "value": ctx}, {"from": "gpt", "value": resp}]


def _parse_conv_repr(raw: str) -> Conversation | None:
    """Parse a Python repr conversation string into ShareGPT format."""
    fixed = re.sub(r"\}\s*\{", "},{", raw)
    try:
        turns = ast.literal_eval(fixed)
    except (ValueError, SyntaxError):
        return None
    conv: Conversation = [
        {"from": "human" if t["from"] == "human" else "gpt", "value": t["value"]}
        for t in turns
        if t.get("value")
    ]
    return conv or None


def load_synthetic_therapy() -> Iterator[Conversation]:
    """Synthetic Therapy 99K (CC0). Polars bulk read + JSONL cache."""
    csv_path = DATA_DIR / "synthetic_therapy/train.csv"
    cache_path = DATA_DIR / "synthetic_therapy/.parsed_cache.jsonl"

    # Fast path: read from JSONL cache
    if cache_path.exists() and cache_path.stat().st_mtime > csv_path.stat().st_mtime:
        with cache_path.open() as f:
            for line in f:
                yield json.loads(line)
        return

    # Slow path: bulk-read with Polars, parse, then cache
    import polars as pl

    df = pl.read_csv(csv_path, columns=["conversations"])
    convos: list[Conversation] = []
    for raw in df["conversations"].to_list():
        if raw and (conv := _parse_conv_repr(raw)):
            convos.append(conv)

    cache_path.parent.mkdir(parents=True, exist_ok=True)
    with cache_path.open("w") as f:
        for conv in convos:
            f.write(json.dumps(conv, ensure_ascii=False) + "\n")

    yield from convos


def load_mental_health_chatbot() -> Iterator[Conversation]:
    """Mental Health Chatbot (202, CC0). Professional-mode responses only."""
    path = (
        DATA_DIR
        / "mental_health_chatbot"
        / "Mental Health Chatbot Dataset - Friend mode and Professional mode Responses.csv"
    )
    with path.open() as f:
        reader = csv.DictReader(f)
        for row in reader:
            user = (row.get("User Input") or "").strip()
            pro = (row.get("Professional Mode Response") or "").strip().strip('"')
            if user and pro:
                yield [{"from": "human", "value": user}, {"from": "gpt", "value": pro}]


ALL_LOADERS: dict[str, Callable[[], Iterator[Conversation]]] = {
    "empathetic_dialogues": load_empathetic_dialogues,
    "mentalchat16k": load_mentalchat16k,
    "mental_health_counseling": load_mental_health_counseling,
    "synthetic_therapy": load_synthetic_therapy,
    "mental_health_chatbot": load_mental_health_chatbot,
}
