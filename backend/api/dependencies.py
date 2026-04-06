"""FastAPI dependencies — shared resources injected via Depends()."""

from functools import lru_cache

from langgraph.graph.state import CompiledStateGraph

from backend.agent.graph import create_agent
from backend.config import Settings
from backend.llm.client import LLMClient
from backend.llm.embeddings import EmbeddingClient


@lru_cache
def get_settings() -> Settings:
    return Settings()


@lru_cache
def get_agent() -> CompiledStateGraph:
    """Create and cache the LangGraph agent. Loaded once on first request."""
    return create_agent()


@lru_cache
def get_llm_client() -> LLMClient:
    """Create and cache the LLM client for direct use outside the agent."""
    return LLMClient()


@lru_cache
def get_embedding_client() -> EmbeddingClient:
    """Create and cache the embedding client."""
    return EmbeddingClient()
