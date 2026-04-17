"""Agent state, extends LangGraph's MessagesState."""

from typing import NotRequired

from langgraph.graph import MessagesState


class AgentState(MessagesState):
    """State passed between agent nodes.

    Inherits `messages` from MessagesState (with add_messages reducer).

    `decision` carries the router's chosen action as a JSON-serializable dict
    (`RouterDecision.model_dump()`). Nodes that need the typed form re-validate
    via `RouterDecision.model_validate(state["decision"])`, per the backend
    LangGraph convention of keeping state JSON-clean and hydrating at node
    boundaries.

    `hop_count` tracks how many tool dispatches have run this turn. Capped in
    `graph.py` to keep the router loop bounded on a small model.

    `validate_retries` tracks how many times the reply has been regenerated
    this turn after `validate` flagged banned phrases. Capped at
    `MAX_VALIDATE_RETRIES` in `graph.py`; resets to 0 at turn end.
    """

    decision: NotRequired[dict]
    hop_count: NotRequired[int]
    validate_retries: NotRequired[int]
