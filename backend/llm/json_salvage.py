"""JSON salvage — extract JSON from malformed LLM output.

Same approach as alert_system_leb. Handles:
- Clean JSON
- Markdown fenced blocks (```json ... ```)
- Unclosed fences (```json ... <EOF>)
- Truncated JSON (missing closing braces/brackets)
"""

import json
import re

from backend.logging import logger

_JSON_BLOCK_RE = re.compile(r"```(?:json)?\s*([\s\S]*?)```")
_JSON_BLOCK_OPEN_RE = re.compile(r"```(?:json)?\s*([\s\S]*)")


def _salvage(raw: str) -> dict | list:
    """Inner salvage — called when direct json.loads fails."""
    # Closed fence
    if match := _JSON_BLOCK_RE.search(raw):
        return json.loads(match.group(1).strip())

    # Open fence (truncated)
    match = _JSON_BLOCK_OPEN_RE.search(raw)
    fragment = match.group(1).strip() if match else None

    # No fence — find first {
    if fragment is None:
        idx = raw.find("{")
        fragment = raw[idx:] if idx != -1 else None

    # Try repairing truncated JSON
    if fragment:
        for suffix in ("", "]}", "}", "]}"):
            try:
                return json.loads(fragment + suffix)
            except json.JSONDecodeError:
                continue

    raise json.JSONDecodeError("Cannot salvage JSON", raw, 0)


def salvage_json(raw: str) -> dict | list:
    """Parse JSON from raw LLM output, handling fences and truncation.

    Raises:
        json.JSONDecodeError: If no valid JSON can be extracted.
    """
    raw = raw.strip()
    if not raw:
        raise json.JSONDecodeError("Empty response", raw, 0)

    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        try:
            return _salvage(raw)
        except json.JSONDecodeError:
            logger.warning("LLM returned non-JSON: %r", raw[:200])
            raise
