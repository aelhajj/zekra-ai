"""Structured event logging for clinical safety signals.

Full conversation traces (prompts, tool calls, tool results, model decisions,
timing) are captured by Langfuse — see `backend/api/dependencies.py`.

This module keeps only the events that matter as first-class app logs too:
the agent's clinical safety layers firing. Those are worth surfacing in
stdout/CloudWatch independent of a trace backend.
"""

import json
import time
from enum import StrEnum

from backend.logging import logger


class EventType(StrEnum):
    TOOL_SANITIZED = "tool_sanitized"
    OUTPUT_VALIDATED = "output_validated"
    OUTPUT_FLAGGED = "output_flagged"
    ERROR = "error"


def _emit(event_type: EventType, **data: object) -> None:
    """Emit a structured log event as JSON."""
    record = {"event": event_type.value, "ts": time.time(), **data}
    logger.info("agent_event: %s", json.dumps(record, default=str))


def log_tool_sanitized(tool_name: str, flagged_phrases: list[str]) -> None:
    _emit(EventType.TOOL_SANITIZED, tool=tool_name, flagged_phrases=flagged_phrases)


def log_output_validated() -> None:
    _emit(EventType.OUTPUT_VALIDATED)


def log_output_flagged(flagged_phrases: list[str]) -> None:
    _emit(EventType.OUTPUT_FLAGGED, flagged_phrases=flagged_phrases)


def log_error(error: str, context: str = "") -> None:
    _emit(EventType.ERROR, error=error, context=context)
