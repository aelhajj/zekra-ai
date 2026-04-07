"""Dataset loaders - each yields conversations in ShareGPT format.

ShareGPT message: {"from": "human"|"gpt", "value": str}
Conversation: list[Message]
"""

import ast
import csv
import re
from collections.abc import Callable, Iterator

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


def load_synthetic_therapy() -> Iterator[Conversation]:
    """Synthetic Therapy 99K (CC0). Multi-turn, stored as Python repr."""
    path = DATA_DIR / "synthetic_therapy/train.csv"
    with path.open() as f:
        reader = csv.DictReader(f)
        for row in reader:
            raw = row.get("conversations", "")
            if not raw:
                continue
            # Items separated by newline instead of comma - fix before eval
            fixed = re.sub(r"\}\s*\{", "},{", raw)
            try:
                turns = ast.literal_eval(fixed)
            except (ValueError, SyntaxError):
                continue
            conv: Conversation = [
                {"from": "human" if t["from"] == "human" else "gpt", "value": t["value"]}
                for t in turns
                if t.get("value")
            ]
            if conv:
                yield conv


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
