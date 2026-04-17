"""Context window management, trimming and message preparation.

Centralizes the logic for fitting conversation history into the model's
context budget so it's shared across sync/async/streaming agent paths.
"""

from collections.abc import Sequence

from langchain_core.messages import (
    AIMessage,
    BaseMessage,
    HumanMessage,
    SystemMessage,
    trim_messages,
)

from backend.api.models import ChatMessage

_ROLE_MAP = {
    "user": HumanMessage,
    "assistant": AIMessage,
    "system": SystemMessage,
}


def from_chat_messages(messages: list[ChatMessage]) -> list[BaseMessage]:
    """Convert AI SDK v4 messages to LangChain message objects."""
    return [_ROLE_MAP[m.role](content=m.text) for m in messages]


# Approximate token budget for conversation history (excludes system prompt).
MAX_CONTEXT_TOKENS = 8000


def prepare_messages_for_agent(
    messages: Sequence[BaseMessage],
    system_message: SystemMessage,
) -> list[BaseMessage]:
    """Prepare messages for an agent-loop LLM call.

    Trims to the context budget and prepends the system prompt. AIMessage
    tool_calls and ToolMessage pairs are passed through as-is — ChatOllama
    handles role=tool natively.

    Args:
        messages: Full conversation history (human + AI + tool messages).
        system_message: The system prompt to prepend.

    Returns:
        Message list ready for LLM invocation.
    """
    trimmed = trim_messages(
        list(messages),
        max_tokens=MAX_CONTEXT_TOKENS,
        token_counter="approximate",
        strategy="last",
        include_system=False,
        start_on="human",
    )
    return [system_message, *trimmed]
