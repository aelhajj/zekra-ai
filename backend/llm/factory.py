"""LLM factory, creates the right LangChain chat model from config and backend.

Usage::

    model = make_chat_model(config, backend=Backend.OLLAMA)
    response = model.invoke(messages)
"""

from typing import Any

from langchain_core.language_models import BaseChatModel

from backend.llm.models import Backend, ModelConfig


def make_chat_model(config: ModelConfig, backend: Backend) -> BaseChatModel:
    """Return a provider-agnostic LangChain chat model."""
    match backend:
        case Backend.OLLAMA:
            from langchain_ollama import ChatOllama

            # temperature=0 — greedy decoding. We dispatch tools deterministically
            # via the structured-output router, not via LLM function-calling, so
            # sampling noise has no tool-selection cost to avoid — but greedy still
            # stabilizes the router's JSON output.
            # reasoning=False — Gemma 4's default is thinking-on, which adds a hidden
            # <think>...</think> block of hundreds of tokens before every visible
            # response (confirmed via `ollama run` at 12s for "say hi" vs 0.5s with
            # `think: false` at the HTTP level). We don't do function-calling where
            # Google's thinking benefit applies; structured output + specialized
            # reply prompts don't need it. Maps to Ollama's `think` request field.
            # num_ctx=4096 — patient conversations stay well under this; KV cache
            # allocation scales with num_ctx, so smaller = faster on Metal.
            # keep_alive=-1 — keep the model resident; default 5min unload causes
            # cold reloads during dev iteration.
            return ChatOllama(
                model=config.ollama_tag,
                temperature=0,
                reasoning=False,
                num_ctx=4096,
                keep_alive=-1,
            )

        case Backend.HF:
            import os

            from langchain_huggingface import ChatHuggingFace, HuggingFaceEndpoint

            # `provider` selects the HF inference provider (novita, together, ...).
            # Passing it on the constructor makes both sync and async clients use
            # the right token + endpoint. Post-construction `llm.client = ...`
            # overrides only set the sync client and break chat completion auth.
            llm = HuggingFaceEndpoint(
                repo_id=config.hf_repo,
                task="text-generation",
                max_new_tokens=config.max_tokens,
                huggingfacehub_api_token=os.environ.get("HF_TOKEN"),
                provider=config.provider or "novita",  # type: ignore[call-arg]
            )
            return ChatHuggingFace(llm=llm, model_id=config.hf_repo)

        case Backend.GENAI:
            from langchain_google_genai import ChatGoogleGenerativeAI

            return ChatGoogleGenerativeAI(
                model=config.genai_model or "gemini-2.0-flash",
                max_retries=8,
            )
