"""Safety validation — multi-layer guardrails for clinically safe output.

Layer 1: System prompt (baked-in rules — see prompts/system.jinja2)
Layer 2: Tool result sanitization — scrub KG data before the agent sees it
Layer 3: Output validation — catch banned phrases in the final response

Inspired by Claude Code's layered approach: every check runs, no short-circuits.
"""

import re

from pydantic import BaseModel

from backend.logging import logger

# Phrases that must NEVER appear in patient-facing output.
# Grouped by clinical concern for clarity.
BANNED_PHRASES: list[str] = [
    # Memory failure highlighting
    "you forgot",
    "you don't remember",
    "you can't remember",
    "you couldn't remember",
    "don't you remember",
    "i already told you",
    "i just told you",
    "as i mentioned",
    "as i said",
    "you should know",
    "you keep asking",
    "you asked that already",
    "you just asked",
    "we talked about this",
    # Recognition testing
    "do you know who",
    "do you recognize",
    "do you remember",
    "try to remember",
    "think hard",
    "try harder",
    "can you recall",
    # Diagnostic / labeling
    "you have alzheimer",
    "your alzheimer",
    "your dementia",
    "your condition",
    "your disease",
    "your memory is",
    "your memory has",
    "memory loss",
    "memory problem",
    "cognitive decline",
    # Condescending
    "good job remembering",
    "i'm proud of you for remembering",
    "see, you do remember",
]

# Precompile patterns for performance — case-insensitive word-boundary match.
_BANNED_PATTERNS: list[re.Pattern[str]] = [
    re.compile(rf"\b{re.escape(phrase)}\b", re.IGNORECASE) for phrase in BANNED_PHRASES
]


class ValidationResult(BaseModel):
    """Result of validating an agent response."""

    is_safe: bool
    flagged_phrases: list[str]
    original_text: str
    sanitized_text: str


def validate_response(text: str) -> ValidationResult:
    """Check agent output for banned phrases and return a sanitized version.

    If banned phrases are found, they are redacted and a warning is logged.
    The caller decides whether to use the sanitized version or regenerate.

    Args:
        text: The raw agent response text.

    Returns:
        ValidationResult with safety status and optionally sanitized text.
    """
    flagged: list[str] = []
    sanitized = text

    for pattern, phrase in zip(_BANNED_PATTERNS, BANNED_PHRASES, strict=True):
        if pattern.search(sanitized):
            flagged.append(phrase)
            # Redact the phrase — better to have a gap than harmful language
            sanitized = pattern.sub("[...]", sanitized)

    if flagged:
        logger.warning("Output validation flagged %d phrase(s): %s", len(flagged), flagged)

    return ValidationResult(
        is_safe=len(flagged) == 0,
        flagged_phrases=flagged,
        original_text=text,
        sanitized_text=sanitized,
    )


# --- Layer 2: Tool result sanitization ---
# Caregiver-entered data in the KG could contain harmful phrases that the LLM
# would parrot back. Scrub tool results before they enter the agent context.

# Subset of banned phrases that could plausibly appear in caregiver-authored data.
# We don't check for "do you remember" etc. here — those are conversational patterns
# that wouldn't appear in a memory description.
_KG_TOXIC_PHRASES: list[str] = [
    "you forgot",
    "you don't remember",
    "you can't remember",
    "don't you remember",
    "you should know",
    "try to remember",
    "you have alzheimer",
    "your alzheimer",
    "your dementia",
    "your condition",
    "your disease",
    "memory loss",
    "memory problem",
    "cognitive decline",
]

_KG_TOXIC_PATTERNS: list[re.Pattern[str]] = [
    re.compile(rf"\b{re.escape(phrase)}\b", re.IGNORECASE) for phrase in _KG_TOXIC_PHRASES
]


def sanitize_tool_result(text: str) -> str:
    """Scrub KG data for phrases that would be harmful if the agent echoed them.

    Runs on every tool result before it enters the agent context window.
    All patterns are checked — no early exit.

    Args:
        text: Raw tool result string from a KG query.

    Returns:
        Sanitized string with toxic phrases redacted.
    """
    result = text
    flagged: list[str] = []

    for pattern, phrase in zip(_KG_TOXIC_PATTERNS, _KG_TOXIC_PHRASES, strict=True):
        if pattern.search(result):
            flagged.append(phrase)
            result = pattern.sub("[redacted]", result)

    if flagged:
        logger.warning("Tool result sanitization flagged %d phrase(s): %s", len(flagged), flagged)

    return result
