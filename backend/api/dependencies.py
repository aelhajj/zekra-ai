"""FastAPI dependencies, shared resources injected via Depends()."""

from functools import lru_cache

import kuzu
from langchain_core.callbacks import BaseCallbackHandler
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
def get_langfuse_handler() -> BaseCallbackHandler | None:
    """Return a Langfuse CallbackHandler if keys are configured, else None.

    Initializes the Langfuse SDK once on first call. Passing the handler via
    `config={"callbacks": [handler]}` to any LangChain/LangGraph invocation
    streams the full trace (prompts, tool calls, responses, errors) to
    Langfuse Cloud. Keys absent → tracing silently disabled.

    `flush_interval=1` makes the background OTEL exporter upload spans every
    second so traces appear near-immediately in dev without any per-request
    blocking flush. Graceful shutdown is handled by the lifespan hook in
    `backend/api/app.py`.
    """
    if not settings.langfuse_public_key or not settings.langfuse_secret_key:
        logger.info("Langfuse keys not set — tracing disabled")
        return None

    from langfuse import Langfuse
    from langfuse.langchain import CallbackHandler

    Langfuse(
        public_key=settings.langfuse_public_key,
        secret_key=settings.langfuse_secret_key,
        host=settings.langfuse_base_url,
        flush_interval=1,
    )
    logger.info("Langfuse tracing enabled: %s", settings.langfuse_base_url)
    return CallbackHandler()


@lru_cache
def get_ingest_graph() -> CompiledStateGraph:
    """Build and cache the ingest pipeline graph."""
    settings.thumbnails_dir.mkdir(parents=True, exist_ok=True)
    return build_ingest_graph(
        store=get_store(),
        embedder=get_face_embedder(),
        thumbnails_root=settings.thumbnails_dir,
    )
