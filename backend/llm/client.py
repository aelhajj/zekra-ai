"""Unified LLM client over Ollama and HuggingFace backends.

Same pattern as alert_system_leb generators: one interface, backend dispatch
handled internally. Consumers only see LLMClient.

Usage::

    client = LLMClient(config=settings.llm_model_config)
    response = client.chat([SystemMessage(...), HumanMessage(...)])
    data = client.chat_structured([HumanMessage(...)], schema=MyModel)
"""

import json
from typing import Any

from langchain_core.language_models import BaseChatModel
from langchain_core.messages import AIMessage, BaseMessage, HumanMessage
from langchain_core.runnables import Runnable
from pydantic import BaseModel, ValidationError

from backend.config import settings
from backend.llm.factory import make_chat_model
from backend.llm.json_salvage import salvage_json
from backend.llm.retry import llm_retry
from backend.logging import logger


class LLMClient:
    """Provider-agnostic LLM client with retries and structured output.

    All backends expose the same interface:
      .chat(messages) → AIMessage
      .achat(messages) → AIMessage
      .chat_structured(messages, schema) → BaseModel
      .bind_tools(tools) → BaseChatModel
    """

    def __init__(self) -> None:
        self._config = settings.llm_model_config
        self._model = make_chat_model(self._config, settings.llm_backend)

    @property
    def model(self) -> BaseChatModel:
        """Access the underlying ChatModel."""
        return self._model

    @llm_retry
    def chat(self, messages: list[BaseMessage], **kwargs: Any) -> AIMessage:
        """Send messages and return the response. Retries on transient failures."""
        return self._model.invoke(messages, **kwargs)

    @llm_retry
    async def achat(self, messages: list[BaseMessage], **kwargs: Any) -> AIMessage:
        """Async version of chat."""
        return await self._model.ainvoke(messages, **kwargs)

    def chat_structured[T: BaseModel](
        self,
        messages: list[BaseMessage],
        schema: type[T],
        max_retries: int = 3,
        **kwargs: Any,
    ) -> T:
        """Chat and parse response into a Pydantic model.

        On parse/validation failure, feeds the error back to the LLM and retries.
        """
        attempt_messages = list(messages)

        for attempt in range(max_retries):
            response = self.chat(attempt_messages, **kwargs)
            content = (
                response.content if isinstance(response.content, str) else str(response.content)
            )

            try:
                data = salvage_json(content)
                return schema.model_validate(data)
            except (json.JSONDecodeError, ValueError, ValidationError) as exc:
                if attempt == max_retries - 1:
                    raise

                error_msg = f"{type(exc).__name__}: {exc}"
                logger.warning(
                    "Structured output attempt %d/%d failed: %s",
                    attempt + 1,
                    max_retries,
                    error_msg,
                )

                attempt_messages.extend(
                    [
                        response,
                        HumanMessage(
                            content=(
                                f"Your response could not be parsed. Error: {error_msg}\n"
                                f"Please return valid JSON matching this schema:\n"
                                f"{schema.model_json_schema()}"
                            )
                        ),
                    ]
                )

        raise RuntimeError("Unreachable")

    def bind_tools(self, tools: list) -> Runnable:
        """Bind tools to the model for function calling."""
        return self._model.bind_tools(tools)
