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

            # Google's prescribed settings for Gemma 4 function calling —
            # https://ai.google.dev/gemma/docs/capabilities/text/function-calling-gemma4
            # temperature=0 (greedy decoding) — Google recommends do_sample=False
            # for tool-calling reliability; sampling noise degrades tool selection.
            # reasoning=True — enables Gemma 4's native thinking mode; Google
            # states this "significantly enhances function-calling accuracy."
            # Reasoning tokens land in response.additional_kwargs.reasoning_content
            # (visible in Langfuse), keeping the main content clean.
            # num_ctx=8192 — matches MAX_CONTEXT_TOKENS in context.py. Ollama's
            # default 32K KV cache quadruples per-token attention compute for
            # context we never use.
            # keep_alive=-1 — keep the model resident between requests; default
            # 5min unload triggers cold reloads during dev iteration.
            return ChatOllama(
                model=config.ollama_tag,
                temperature=0,
                reasoning=True,
                num_ctx=8192,
                keep_alive=-1,
            )

        case Backend.HF:
            import os

            from huggingface_hub import InferenceClient
            from langchain_huggingface import ChatHuggingFace, HuggingFaceEndpoint

            llm = HuggingFaceEndpoint(
                model=config.hf_repo,
                repo_id=config.hf_repo,
                task="text-generation",
                max_new_tokens=config.max_tokens,
                huggingfacehub_api_token=os.environ.get("HF_TOKEN"),
            )
            # Override the default client to use 'together' provider
            # (default 'novita' has aggressive rate limits)
            llm.client = InferenceClient(
                token=os.environ.get("HF_TOKEN"),
                provider=config.provider or "together",  # type: ignore
            )
            return ChatHuggingFace(llm=llm, model_id=config.hf_repo)

        case Backend.GENAI:
            from langchain_google_genai import ChatGoogleGenerativeAI

            return ChatGoogleGenerativeAI(
                model=config.genai_model or "gemini-2.0-flash",
                max_retries=8,
            )
