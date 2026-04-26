"""Retry helpers for LLM calls."""

import json
import logging

import requests.exceptions
import urllib3.exceptions
from google.api_core.exceptions import ResourceExhausted, ServiceUnavailable
from pydantic import ValidationError
from tenacity import (
    before_sleep_log,
    retry,
    retry_if_exception,
    stop_after_attempt,
    wait_exponential_jitter,
)

from backend.logging import logger


def is_retryable(exc: BaseException) -> bool:
    """Determine if an exception should trigger a retry.

    Covers Python built-ins (TimeoutError, ConnectionError) plus the
    network-layer exception types raised by `requests` / `urllib3` /
    `huggingface_hub` — those don't inherit from Python's built-in
    TimeoutError and would otherwise slip past the isinstance check.
    """
    if isinstance(exc, (json.JSONDecodeError, ValidationError)):
        return True
    if isinstance(exc, ConnectionError | TimeoutError):
        return True
    if isinstance(
        exc,
        urllib3.exceptions.TimeoutError | urllib3.exceptions.ConnectionError,
    ):
        return True
    if isinstance(exc, requests.exceptions.Timeout | requests.exceptions.ConnectionError):
        return True
    if isinstance(exc, ResourceExhausted | ServiceUnavailable):
        return True
    return False


def llm_retry(func):
    """Decorator: retry up to 3 times on transient LLM/JSON errors with exponential backoff."""
    return retry(
        retry=retry_if_exception(is_retryable),
        stop=stop_after_attempt(3),
        wait=wait_exponential_jitter(initial=2, max=30),
        before_sleep=before_sleep_log(logger, logging.WARNING),
        reraise=True,
    )(func)
