"""LangGraph agent with bounded routing loop and deterministic tool dispatch.

Flow::

    router ──answer OR hop_count ≥ MAX_HOPS──▶ (by last tool)
      │                                          ├──make_note──▶ note_reply
      │                                          ├──identify_person──▶ identify_reply
      │                                          └──other / none──▶ reply
      │                                                            │
      │  tool name                                                 ▼
      └──▶ dispatch ──▶ sanitize ──▶ router (loop)             validate ──▶ END

The chat model (Gemma 4 2B on Ollama) is unreliable at free-form tool-calling,
so the router picks one action via a Pydantic discriminated union (structured
output), the dispatcher runs the tool deterministically in Python, and a
specialized reply node composes the final message — no tools bound at reply
time. Specialized reply prompts (`note_reply`, `identify_reply`) keep each
post-tool model call narrow and easy for a small model to follow.

The router can loop: after a tool dispatch, control returns to the router,
which sees the tool observation and can choose another tool or `answer`.
Bounded at `MAX_HOPS` dispatches per turn to prevent runaway loops on a
small model.

Three safety layers remain intact:
    1. System prompt (clinical guardrails in each reply template)
    2. Tool result sanitization (scrub KG data before the reply model sees it)
    3. Output validation (catch banned phrases in the final response)
"""

import uuid

from langchain_core.messages import AIMessage, SystemMessage, ToolMessage
from langgraph.graph import END, StateGraph
from langgraph.graph.state import CompiledStateGraph

from backend.agent.event_log import (
    log_output_flagged,
    log_output_validated,
    log_tool_sanitized,
)
from backend.agent.prompts import load_system_prompt
from backend.agent.router import RouterDecision, router_node
from backend.agent.state import AgentState
from backend.agent.tools import make_tool_map
from backend.agent.validation import sanitize_tool_result, validate_response
from backend.graph.store import GraphStore
from backend.llm.client import LLMClient
from backend.llm.context import prepare_messages
from backend.logging import logger

# Map a tool's name to the specialized reply node that handles its result.
# Tools not listed here fall through to the generic `reply` node.
_SPECIALIZED_REPLY: dict[str, str] = {
    "make_note": "note_reply",
    "identify_person": "identify_reply",
}

# Maximum number of tool dispatches per turn before the router is forced to
# answer. Small models can loop on their own confusion — the cap keeps a
# runaway within bounded cost + latency.
MAX_HOPS = 3


def _make_reply_node(client: LLMClient, system_message: SystemMessage):
    """Build a reply node that invokes the chat model with a specific system prompt."""

    async def reply_node(state: AgentState) -> dict:
        messages = prepare_messages(state["messages"], system_message)
        response = await client.achat(messages)
        return {"messages": [response]}

    return reply_node


def create_agent(store: GraphStore) -> CompiledStateGraph:
    """Create the one-shot routed agent bound to a GraphStore."""
    tool_map = make_tool_map(store)
    client = LLMClient()

    reply = _make_reply_node(client, load_system_prompt("reply"))
    note_reply = _make_reply_node(client, load_system_prompt("note_reply"))
    identify_reply = _make_reply_node(client, load_system_prompt("identify_reply"))

    async def dispatch(state: AgentState) -> dict:
        decision = RouterDecision.model_validate(state["decision"])
        action = decision.decision
        action_name = action.action
        hop_count = state.get("hop_count", 0) + 1
        tool = tool_map.get(action_name)
        if tool is None:
            logger.warning("router emitted unknown action %s; skipping dispatch", action_name)
            return {"hop_count": hop_count}

        args = action.model_dump(exclude={"action"})
        result = tool.invoke(args)
        tool_message = ToolMessage(
            content=str(result),
            tool_call_id=f"router-{uuid.uuid4().hex[:8]}",
            name=action_name,
        )
        return {"messages": [tool_message], "hop_count": hop_count}

    def sanitize(state: AgentState) -> dict:
        sanitized: list[ToolMessage] = []
        for msg in reversed(state["messages"]):
            if not isinstance(msg, ToolMessage):
                break
            clean_content = sanitize_tool_result(str(msg.content))
            if clean_content != str(msg.content):
                log_tool_sanitized(msg.name or "unknown", [])
                sanitized.append(
                    ToolMessage(
                        content=clean_content,
                        tool_call_id=msg.tool_call_id,
                        name=msg.name,
                    )
                )
        return {"messages": sanitized}

    def validate(state: AgentState) -> dict:
        last_message = state["messages"][-1]
        if not isinstance(last_message, AIMessage) or not last_message.content:
            return {"messages": []}

        result = validate_response(str(last_message.content))
        if result.is_safe:
            log_output_validated()
            return {"messages": []}

        log_output_flagged(result.flagged_phrases)
        return {"messages": [AIMessage(content=result.sanitized_text)]}

    def _reply_node_for_last_tool(state: AgentState) -> str:
        """Pick the specialized reply node based on the last tool observation."""
        for msg in reversed(state["messages"]):
            if isinstance(msg, ToolMessage):
                return _SPECIALIZED_REPLY.get(msg.name or "", "reply")
        return "reply"

    def route_from_router(state: AgentState) -> str:
        decision = state.get("decision") or {}
        action = decision.get("decision", {}).get("action", "answer")
        hop_count = state.get("hop_count", 0)

        if action == "answer":
            return _reply_node_for_last_tool(state)
        if hop_count >= MAX_HOPS:
            logger.warning(
                "router hit MAX_HOPS=%d without emitting answer; forcing reply", MAX_HOPS
            )
            return _reply_node_for_last_tool(state)
        return "dispatch"

    builder = StateGraph(AgentState)  # type: ignore
    builder.add_node("router", router_node)
    builder.add_node("dispatch", dispatch)
    builder.add_node("sanitize", sanitize)
    builder.add_node("reply", reply)
    builder.add_node("note_reply", note_reply)
    builder.add_node("identify_reply", identify_reply)
    builder.add_node("validate", validate)

    builder.set_entry_point("router")
    builder.add_conditional_edges(
        "router",
        route_from_router,
        {
            "dispatch": "dispatch",
            "reply": "reply",
            "note_reply": "note_reply",
            "identify_reply": "identify_reply",
        },
    )
    builder.add_edge("dispatch", "sanitize")
    builder.add_edge("sanitize", "router")
    builder.add_edge("reply", "validate")
    builder.add_edge("note_reply", "validate")
    builder.add_edge("identify_reply", "validate")
    builder.add_edge("validate", END)

    return builder.compile()
