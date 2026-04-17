"""LangGraph agent with bounded routing loop and deterministic tool dispatch.

Flow::

    router ──answer OR hop_count ≥ MAX_HOPS──▶ reply ──▶ validate ──safe──▶ END
      │                                          ▲           │
      │                                          └─flagged (retries<MAX)
      └──▶ dispatch ──▶ sanitize ──▶ router (loop)

The chat model (Gemma 4 2B on Ollama) is unreliable at free-form tool-calling,
so the router picks one action via a Pydantic discriminated union (structured
output), the dispatcher runs the tool deterministically in Python, and a
single `reply` node composes the final message — no tools bound at reply
time. Per-tool guidance lives in the reply prompt itself, so compound turns
(multiple tools or tool + conversational content) compose cleanly.

The router can loop: after a tool dispatch, control returns to the router,
which sees the tool observation and can choose another tool or `answer`.
Bounded at `MAX_HOPS` dispatches per turn to prevent runaway loops on a
small model.

If `validate` flags banned phrases in the reply, it strips the flagged
AIMessage, appends a feedback HumanMessage explaining what was wrong, and
loops back to `reply`. Bounded at `MAX_VALIDATE_RETRIES`; on cap the
sanitized (redacted) text is the floor. Feedback messages are cleaned up
with `RemoveMessage` on exit so conversation history stays clean for
follow-up turns.

Three safety layers remain intact:
    1. System prompt (clinical guardrails in the reply template)
    2. Tool result sanitization (scrub KG data before the reply model sees it)
    3. Output validation with retry-on-flag (catch banned phrases + regenerate)
"""

import uuid

from langchain_core.messages import (
    AIMessage,
    HumanMessage,
    RemoveMessage,
    SystemMessage,
    ToolMessage,
)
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
from backend.llm.context import prepare_messages_for_agent
from backend.logging import logger

# Maximum number of tool dispatches per turn before the router is forced to
# answer. Small models can loop on their own confusion — the cap keeps a
# runaway within bounded cost + latency.
MAX_HOPS = 3

# Maximum number of times `reply` will be regenerated per turn after `validate`
# flags banned phrases. If the model is stuck, the sanitized (redacted) text is
# used as the floor so the patient never sees a banned phrase.
MAX_VALIDATE_RETRIES = 2


def _make_reply_node(client: LLMClient, system_message: SystemMessage):
    """Build a reply node that invokes the chat model with a specific system prompt."""

    async def reply_node(state: AgentState) -> dict:
        messages = prepare_messages_for_agent(state["messages"], system_message)
        response = await client.achat(messages)
        return {"messages": [response]}

    return reply_node


def validate_node(state: AgentState) -> dict:
    """Validate the latest reply; emit retry feedback or finalize.

    - Safe → strip any leftover feedback HumanMessages, reset counter, exit.
    - Flagged + retries < `MAX_VALIDATE_RETRIES` → remove the flagged AIMessage,
      append a feedback HumanMessage, bump the counter; conditional edge routes
      back to `reply`.
    - Flagged + cap hit → replace the flagged AIMessage with the sanitized
      (redacted) floor and clean up feedback.

    Module-level so the behavior is directly unit-testable without building
    the full compiled graph.
    """
    last_message = state["messages"][-1]
    if not isinstance(last_message, AIMessage) or not last_message.content:
        return {"messages": []}

    result = validate_response(str(last_message.content))
    retries = state.get("validate_retries", 0)
    feedback_ids = [
        msg.id
        for msg in state["messages"]
        if isinstance(msg, HumanMessage)
        and msg.additional_kwargs.get("validation_feedback")
        and msg.id is not None
    ]
    cleanup = [RemoveMessage(id=msg_id) for msg_id in feedback_ids]

    if result.is_safe:
        log_output_validated()
        return {"messages": cleanup, "validate_retries": 0}

    log_output_flagged(result.flagged_phrases)

    if retries >= MAX_VALIDATE_RETRIES:
        logger.warning(
            "validate hit MAX_VALIDATE_RETRIES=%d; falling back to sanitized text",
            MAX_VALIDATE_RETRIES,
        )
        messages_update: list = [*cleanup]
        if last_message.id is not None:
            messages_update.append(RemoveMessage(id=last_message.id))
        messages_update.append(AIMessage(content=result.sanitized_text))
        return {"messages": messages_update, "validate_retries": 0}

    feedback = HumanMessage(
        content=(
            f"Your previous reply used phrases we avoid in patient care: "
            f"{', '.join(result.flagged_phrases)}. "
            f"Rewrite it without those phrases, keeping the same warm tone."
        ),
        additional_kwargs={"validation_feedback": True},
    )
    retry_update: list = []
    if last_message.id is not None:
        retry_update.append(RemoveMessage(id=last_message.id))
    retry_update.append(feedback)
    return {"messages": retry_update, "validate_retries": retries + 1}


def route_from_validate(state: AgentState) -> str:
    """After validate: if it injected a feedback HumanMessage, retry reply; else END."""
    return "reply" if isinstance(state["messages"][-1], HumanMessage) else END


def create_agent(store: GraphStore) -> CompiledStateGraph:
    """Create the one-shot routed agent bound to a GraphStore."""
    tool_map = make_tool_map(store)
    client = LLMClient()

    reply = _make_reply_node(client, load_system_prompt("reply"))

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
        tool_call_id = f"router-{uuid.uuid4().hex[:8]}"
        ai_message = AIMessage(
            content="",
            tool_calls=[{"id": tool_call_id, "name": action_name, "args": args}],
        )
        tool_message = ToolMessage(
            content=str(result),
            tool_call_id=tool_call_id,
            name=action_name,
        )
        return {"messages": [ai_message, tool_message], "hop_count": hop_count}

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

    def route_from_router(state: AgentState) -> str:
        decision = state.get("decision") or {}
        action = decision.get("decision", {}).get("action", "answer")
        hop_count = state.get("hop_count", 0)

        if action == "answer":
            return "reply"
        if hop_count >= MAX_HOPS:
            logger.warning(
                "router hit MAX_HOPS=%d without emitting answer; forcing reply", MAX_HOPS
            )
            return "reply"
        return "dispatch"

    builder = StateGraph(AgentState)  # type: ignore
    builder.add_node("router", router_node)
    builder.add_node("dispatch", dispatch)
    builder.add_node("sanitize", sanitize)
    builder.add_node("reply", reply)
    builder.add_node("validate", validate_node)

    builder.set_entry_point("router")
    builder.add_conditional_edges(
        "router",
        route_from_router,
        {
            "dispatch": "dispatch",
            "reply": "reply",
        },
    )
    builder.add_edge("dispatch", "sanitize")
    builder.add_edge("sanitize", "router")
    builder.add_edge("reply", "validate")
    builder.add_conditional_edges(
        "validate",
        route_from_validate,
        {"reply": "reply", END: END},
    )

    return builder.compile()
