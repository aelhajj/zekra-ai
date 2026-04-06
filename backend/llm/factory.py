"""LLM factory — creates the right LangChain chat model from config + backend.

Usage::

    model = make_chat_model(config, backend=Backend.OLLAMA)
    response = model.invoke(messages)
"""

from typing import Any

from langchain_core.language_models import BaseChatModel

from backend.llm.models import Backend, ModelConfig


def make_chat_model(config: ModelConfig, backend: Backend) -> BaseChatModel:
    """Factory — returns a provider-agnostic LangChain chat model."""
    match backend:
        case Backend.OLLAMA:
            from langchain_ollama import ChatOllama

            return ChatOllama(model=config.ollama_tag)

        case Backend.HF:
            from langchain_huggingface import ChatHuggingFace

            kwargs: dict[str, Any] = {"model": config.hf_repo}
            if config.provider:
                kwargs["provider"] = config.provider
            return ChatHuggingFace(**kwargs)
