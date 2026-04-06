"""FastAPI dependencies, shared resources injected via Depends()."""

from functools import lru_cache

import kglite
from kglite import KnowledgeGraph
from langgraph.graph.state import CompiledStateGraph

from backend.agent.graph import create_agent
from backend.config import Settings, settings
from backend.llm.client import LLMClient
from backend.llm.embeddings import EmbeddingClient
from backend.logging import logger
from backend.vision import FaceEmbedder


@lru_cache
def get_settings() -> Settings:
    return Settings()


@lru_cache
def get_kg() -> KnowledgeGraph:
    """Load and cache the knowledge graph. Shared by agent and CRUD routes."""
    pack_path = settings.packs_dir / "zekra.kgl"
    if not pack_path.exists():
        logger.warning("No pack at %s — starting with empty graph", pack_path)
        return KnowledgeGraph()
    kg = kglite.load(str(pack_path))
    logger.info("Loaded graph pack: %s", pack_path)
    return kg


@lru_cache
def get_agent() -> CompiledStateGraph:
    """Create and cache the LangGraph agent. Loaded once on first request."""
    return create_agent(get_kg())


@lru_cache
def get_llm_client() -> LLMClient:
    """Create and cache the LLM client for direct use outside the agent."""
    return LLMClient()


@lru_cache
def get_embedding_client() -> EmbeddingClient:
    """Create and cache the embedding client."""
    return EmbeddingClient()


@lru_cache
def get_face_embedder() -> FaceEmbedder:
    """Create and cache the face embedder. Model loads on first use."""
    return FaceEmbedder()
