"""Shared utilities."""

import json
import re
import uuid
from pathlib import Path

from pydantic import BaseModel


def load_jsonl[T: BaseModel](filepath: Path, model_cls: type[T]) -> list[T]:
    """Load a JSONL file into a list of Pydantic models. Returns [] if file missing."""
    if not filepath.exists():
        return []
    items: list[T] = []
    with open(filepath) as f:
        for line in f:
            items.append(model_cls.model_validate_json(line))
    return items


def load_json(filepath: Path, default: dict | list | None = None):
    """Load a JSON file. Returns default if file missing."""
    if not filepath.exists():
        return default if default is not None else {}
    with open(filepath) as f:
        return json.load(f)


def slugify(text: str) -> str:
    """Convert text to a URL-safe slug."""
    return re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_")


def new_id(prefix: str) -> str:
    """Generate a short unique ID with a prefix (e.g. 'p_a1b2c3d4')."""
    return f"{prefix}_{uuid.uuid4().hex[:8]}"
