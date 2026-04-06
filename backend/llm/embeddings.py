"""Embedding client — generates embeddings via Ollama or HuggingFace.

Same structure as LLMClient: factory picks backend from settings, retries on failure.

Usage::

    embedder = EmbeddingClient()
    vector = embedder.embed("Tell me about Ahmad")
    vectors = embedder.embed_batch(["text1", "text2", ...])
"""

from langchain_core.embeddings import Embeddings

from backend.config import settings
from backend.llm.models import Backend
from backend.llm.retry import llm_retry


def _make_embeddings(model: str, backend: Backend) -> Embeddings:
    """Factory — returns the right embedding model for the backend."""
    match backend:
        case Backend.OLLAMA:
            from langchain_ollama import OllamaEmbeddings

            return OllamaEmbeddings(model=model)

        case Backend.HF:
            from langchain_huggingface import HuggingFaceEmbeddings

            return HuggingFaceEmbeddings(model_name=model)


class EmbeddingClient:
    """Provider-agnostic embedding client with retries."""

    def __init__(self) -> None:
        self._model = _make_embeddings(settings.embedding_model, settings.llm_backend)

    @llm_retry
    def embed(self, text: str) -> list[float]:
        """Embed a single text string."""
        return self._model.embed_query(text)

    @llm_retry
    def embed_batch(self, texts: list[str]) -> list[list[float]]:
        """Embed multiple texts."""
        return self._model.embed_documents(texts)
