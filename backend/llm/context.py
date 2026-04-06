"""Context window management — trimming and message preparation.

Centralizes the logic for fitting conversation history into the model's
context budget so it's shared across sync/async/streaming agent paths.
"""

from langchain_core.messages import BaseMessage, SystemMessage, trim_messages

# Approximate token budget for conversation history (excludes system prompt).
MAX_CONTEXT_TOKENS = 8000


def prepare_messages(
    messages: list[BaseMessage],
    system_message: SystemMessage,
) -> list[BaseMessage]:
    """Trim conversation history and prepend the system prompt.

    Args:
        messages: Full conversation history (human + AI + tool messages).
        system_message: The system prompt to prepend.

    Returns:
        Trimmed message list ready for LLM invocation.
    """
    trimmed = trim_messages(
        messages,
        max_tokens=MAX_CONTEXT_TOKENS,
        token_counter="approximate",
        strategy="last",
        include_system=False,
        start_on="human",
    )
    return [system_message, *trimmed]
