"""FastAPI dependencies, shared resources injected via Depends()."""

from functools import lru_cache

import kuzu
from langgraph.graph.state import CompiledStateGraph

from backend.agent.graph import create_agent
from backend.config import Settings, settings
from backend.graph.schema import init_schema
from backend.graph.store import GraphStore
from backend.llm.client import LLMClient
from backend.llm.embeddings import EmbeddingClient
from backend.logging import logger
from backend.pipelines.ingest import build_ingest_graph
from backend.vision import FaceEmbedder


@lru_cache
def get_settings() -> Settings:
    return Settings()


@lru_cache
def get_db() -> kuzu.Database:
    """Create and cache the Kuzu database. Persists to disk automatically."""
    db_path = settings.packs_dir / "zekra.kuzu"
    db_path.parent.mkdir(parents=True, exist_ok=True)
    db = kuzu.Database(str(db_path))
    logger.info("Opened Kuzu database: %s", db_path)

    # Apply schema on first open
    conn = kuzu.Connection(db)
    init_schema(conn)

    return db


@lru_cache
def get_store() -> GraphStore:
    """Create and cache the GraphStore. Shared across requests."""
    return GraphStore(kuzu.Connection(get_db()))


@lru_cache
def get_agent() -> CompiledStateGraph:
    """Create and cache the LangGraph agent."""
    return create_agent(get_store())


@lru_cache
def get_llm_client() -> LLMClient:
    return LLMClient()


@lru_cache
def get_embedding_client() -> EmbeddingClient:
    return EmbeddingClient()


@lru_cache
def get_face_embedder() -> FaceEmbedder:
    return FaceEmbedder()


@lru_cache
def get_ingest_graph() -> CompiledStateGraph:
    """Build and cache the ingest pipeline graph."""
    settings.thumbnails_dir.mkdir(parents=True, exist_ok=True)
    return build_ingest_graph(
        store=get_store(),
        embedder=get_face_embedder(),
        thumbnails_root=settings.thumbnails_dir,
    )
