"""Content and quality filters for care dialogue conversations."""

import re

from scripts.finetune.constants import (
    BANNED_PHRASES,
    CLINICAL_KEYWORDS,
    MAX_CONV_CHARS,
    MIN_RESPONSE_CHARS,
    RELEVANCE_KEYWORDS,
)
from scripts.finetune.loaders import Conversation

# Precompiled patterns
_BANNED_RX = [re.compile(rf"\b{re.escape(p)}\b", re.IGNORECASE) for p in BANNED_PHRASES]
_CLINICAL_RX = [re.compile(rf"\b{re.escape(k)}\b", re.IGNORECASE) for k in CLINICAL_KEYWORDS]


def conv_text(conv: Conversation) -> str:
    """Full text of a conversation for pattern matching."""
    return " ".join(t["value"] for t in conv)


def has_banned_phrase(text: str) -> bool:
    return any(rx.search(text) for rx in _BANNED_RX)


def has_clinical_content(text: str) -> bool:
    return any(rx.search(text) for rx in _CLINICAL_RX)


def quality_ok(conv: Conversation) -> bool:
    """At least 1 user + 1 assistant turn, substantive responses, bounded length."""
    has_human = any(t["from"] == "human" for t in conv)
    has_gpt = any(t["from"] == "gpt" for t in conv)
    if not (has_human and has_gpt):
        return False
    gpt_turns = [t for t in conv if t["from"] == "gpt"]
    if all(len(t["value"]) < MIN_RESPONSE_CHARS for t in gpt_turns):
        return False
    if sum(len(t["value"]) for t in conv) > MAX_CONV_CHARS:
        return False
    return True


def relevance_score(text: str) -> int:
    """Count keyword hits - higher = more relevant to care dialogue."""
    lower = text.lower()
    return sum(1 for kw in RELEVANCE_KEYWORDS if kw in lower)


def keep_conversation(conv: Conversation) -> bool:
    """Return True if conversation passes all filters."""
    text = conv_text(conv)
    return quality_ok(conv) and not has_banned_phrase(text) and not has_clinical_content(text)
