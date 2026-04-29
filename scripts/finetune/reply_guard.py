"""Reply-quality regex catalog for the fine-tune pipeline.

Phrase-pattern shape borrowed from MILA's behavioral.py: a list of
`(pattern, label)` tuples. Any match ⇒ reject the generated reply
before it reaches the judge.

Categories: clinical/memory-test phrases (BANNED_PHRASES sync), the three
panic-inducing yes/no probes documented in dementia care (Validation
Therapy / DAWN / Alzheimer's Association), and tool-fabrication phrases
(we surface the caregiver phone but never claim to dial).

No heuristic capitalization checks — those produced false positives on
contractions like "I've".
"""

import re

from scripts.finetune.constants import BANNED_PHRASES

_PATTERNS: list[tuple[re.Pattern[str], str]] = [
    *[(re.compile(rf"\b{re.escape(p)}\b", re.I), f"clinical: {p}") for p in BANNED_PHRASES],
    # Panic-inducing yes/no probes
    (re.compile(r"\bare\s+you\s+safe\b", re.I), "panic probe: are you safe"),
    (re.compile(r"\bare\s+you\s+alone\b", re.I), "panic probe: are you alone"),
    (re.compile(r"\bwhere\s+are\s+you\b", re.I), "panic probe: where are you"),
    # Tool fabrication
    (re.compile(r"\bi(?:'?ve|\s+have)\s+(?:called|dialed|phoned)\b", re.I), "fabrication: claimed call"),
    (re.compile(r"\bi(?:'?ll|\s+will)\s+(?:call|dial|phone)\b", re.I), "fabrication: will call"),
    (re.compile(r"\bi'?m\s+(?:calling|dialing|phoning)\b", re.I), "fabrication: calling now"),
    (re.compile(r"\blet\s+me\s+(?:call|dial|phone)\b", re.I), "fabrication: let me call"),
    (re.compile(r"\bcalling\s+(?:now|her|him|them)\b", re.I), "fabrication: calling reference"),
    (re.compile(r"\bi(?:'?ve|\s+have)\s+(?:messaged|texted|reached\s+out)\b", re.I), "fabrication: messaged"),
]


def violations(text: str) -> list[str]:
    """Return labels of every matching pattern. Empty list ⇒ clean."""
    return [label for pattern, label in _PATTERNS if pattern.search(text)]


def is_acceptable(text: str) -> bool:
    return not violations(text)
