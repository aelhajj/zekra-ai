"""Shared test fixtures."""

import shutil
from pathlib import Path

import kuzu
import pytest

from backend.graph.schema import init_schema
from backend.graph.store import GraphStore


@pytest.fixture
def store(tmp_path: Path) -> GraphStore:
    """Create a fresh Kuzu GraphStore with schema applied."""
    db_path = tmp_path / "test.kuzu"
    db = kuzu.Database(str(db_path))
    conn = kuzu.Connection(db)
    init_schema(conn)
    return GraphStore(conn)
