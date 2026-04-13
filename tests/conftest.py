"""Shared test fixtures."""

from collections.abc import Iterator
from pathlib import Path

import kuzu
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from backend.api.dependencies import get_store
from backend.api.errors import register_error_handlers
from backend.api.v1 import router as v1_router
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


@pytest.fixture
def client(store: GraphStore) -> Iterator[TestClient]:
    """FastAPI TestClient with the v1 router and `get_store` overridden."""
    app = FastAPI()
    register_error_handlers(app)
    app.include_router(v1_router)
    app.dependency_overrides[get_store] = lambda: store
    yield TestClient(app)
    app.dependency_overrides.clear()
