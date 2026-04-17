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
    ToolMessage,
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


def _render_tool_message(msg: ToolMessage) -> HumanMessage:
    """Render a ToolMessage as a markdown-tagged HumanMessage.

    Ollama's Gemma template only renders `user` / `model` turns — a raw
    `role=tool` payload gets dropped. Folding into a HumanMessage with a
    bolded tool header + fenced block guarantees the observation reaches the
    model, and the markdown structure is easy for a small model to parse.
    """
    name = msg.name or "unknown"
    return HumanMessage(content=f"**Tool result — `{name}`:**\n\n```\n{msg.content}\n```")


def prepare_messages_for_agent(
    messages: Sequence[BaseMessage],
    system_message: SystemMessage,
) -> list[BaseMessage]:
    """Prepare messages for an agent-loop LLM call.

    Folds ToolMessages into markdown-formatted HumanMessages so the observation
    survives Gemma's chat template, trims to the context budget, and prepends
    the system prompt.

    Args:
        messages: Full conversation history (human + AI + tool messages).
        system_message: The system prompt to prepend.

    Returns:
        Message list ready for LLM invocation.
    """
    rendered: list[BaseMessage] = [
        _render_tool_message(msg) if isinstance(msg, ToolMessage) else msg for msg in messages
    ]
    trimmed = trim_messages(
        rendered,
        max_tokens=MAX_CONTEXT_TOKENS,
        token_counter="approximate",
        strategy="last",
        include_system=False,
        start_on="human",
    )
    return [system_message, *trimmed]
