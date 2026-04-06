"""Structured event logging for agent interactions.

Emits JSON-structured log records for every meaningful agent event:
tool calls, responses, validation flags, and errors. Useful for dev
debugging now and usage analytics later.

All events go through the standard Python logger — no separate storage.
A structured log aggregator (Loki, CloudWatch, etc.) can parse these later.
"""

import json
import time
from collections.abc import Iterator
from contextlib import contextmanager
from enum import StrEnum

from backend.logging import logger


class EventType(StrEnum):
    TURN_START = "turn_start"
    TURN_END = "turn_end"
    TOOL_CALL = "tool_call"
    TOOL_RESULT = "tool_result"
    TOOL_SANITIZED = "tool_sanitized"
    OUTPUT_VALIDATED = "output_validated"
    OUTPUT_FLAGGED = "output_flagged"
    ERROR = "error"


def _emit(event_type: EventType, **data: object) -> None:
    """Emit a structured log event as JSON."""
    record = {"event": event_type.value, "ts": time.time(), **data}
    logger.info("agent_event: %s", json.dumps(record, default=str))


def log_turn_start(message: str) -> None:
    _emit(EventType.TURN_START, message_length=len(message))


def log_turn_end(response_length: int, tool_calls_count: int, duration_ms: float) -> None:
    _emit(
        EventType.TURN_END,
        response_length=response_length,
        tool_calls_count=tool_calls_count,
        duration_ms=round(duration_ms, 1),
    )


def log_tool_call(tool_name: str, args: dict) -> None:
    _emit(EventType.TOOL_CALL, tool=tool_name, args=args)


def log_tool_result(tool_name: str, result_length: int) -> None:
    _emit(EventType.TOOL_RESULT, tool=tool_name, result_length=result_length)


def log_tool_sanitized(tool_name: str, flagged_phrases: list[str]) -> None:
    _emit(EventType.TOOL_SANITIZED, tool=tool_name, flagged_phrases=flagged_phrases)


def log_output_validated() -> None:
    _emit(EventType.OUTPUT_VALIDATED)


def log_output_flagged(flagged_phrases: list[str]) -> None:
    _emit(EventType.OUTPUT_FLAGGED, flagged_phrases=flagged_phrases)


def log_error(error: str, context: str = "") -> None:
    _emit(EventType.ERROR, error=error, context=context)


@contextmanager
def log_turn(message: str) -> Iterator[None]:
    """Context manager that logs turn start/end with timing."""
    log_turn_start(message)
    start = time.perf_counter()
    try:
        yield
    except Exception as e:
        log_error(str(e), context="agent_turn")
        raise
    finally:
        duration_ms = (time.perf_counter() - start) * 1000
        # Turn end details are filled in by the caller — this just logs timing
        _emit(EventType.TURN_END, duration_ms=round(duration_ms, 1))
