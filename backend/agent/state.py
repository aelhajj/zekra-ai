"""Agent state, extends LangGraph's MessagesState."""

from langgraph.graph import MessagesState


class AgentState(MessagesState):
    """State passed between agent nodes.

    Inherits `messages` from MessagesState (with add_messages reducer).
    """
