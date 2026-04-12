"""LangGraph agent with ReAct pattern and person/memory search tools.

Flow:
    user message > model > tool > sanitize > model > ... > validate > response

Three safety layers:
    1. System prompt (clinical guardrails baked into every LLM call)
    2. Tool result sanitization (scrub KG data before agent sees it)
    3. Output validation (catch banned phrases in final response)
"""

from langchain_core.messages import AIMessage, ToolMessage
from langgraph.graph import StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.prebuilt import ToolNode, tools_condition

from backend.agent.event_log import (
    log_output_flagged,
    log_output_validated,
    log_tool_call,
    log_tool_result,
    log_tool_sanitized,
)
from backend.agent.prompts import load_system_prompt
from backend.agent.state import AgentState
from backend.agent.tools import make_tools
from backend.agent.validation import sanitize_tool_result, validate_response
from backend.graph.store import GraphStore
from backend.llm.client import LLMClient
from backend.llm.context import prepare_messages


def create_agent(store: GraphStore) -> CompiledStateGraph:
    """Create the LangGraph agent bound to a GraphStore.

    Args:
        store: GraphStore wrapping a Kuzu connection.

    Returns:
        Compiled LangGraph StateGraph.
    """

    # Build tools that operate on this store
    tools = make_tools(store)

    # LLM with tool binding
    client = LLMClient()
    llm = client.bind_tools(tools)

    # System prompt (tools already describe what the model can query)
    system_message = load_system_prompt()

    # Agent node: trim context, prepend system message, invoke model
    async def call_model(state: AgentState) -> dict:
        # Log tool calls the model is about to make (from previous response)
        last = state["messages"][-1] if state["messages"] else None
        if isinstance(last, AIMessage) and last.tool_calls:
            for tc in last.tool_calls:
                log_tool_call(tc["name"], tc.get("args", {}))

        messages = prepare_messages(state["messages"], system_message)
        response = await llm.ainvoke(messages)
        return {"messages": [response]}

    # Layer 3: validate the final response for banned phrases
    def validate_output(state: AgentState) -> dict:
        last_message = state["messages"][-1]
        # Only validate text responses (not tool calls)
        if not isinstance(last_message, AIMessage) or not last_message.content:
            return {"messages": []}
        if last_message.tool_calls:
            return {"messages": []}

        result = validate_response(str(last_message.content))
        if result.is_safe:
            log_output_validated()
            return {"messages": []}

        # Replace the unsafe message with the sanitized version
        log_output_flagged(result.flagged_phrases)
        return {"messages": [AIMessage(content=result.sanitized_text)]}

    # Layer 2: sanitize tool results before the agent sees them
    def sanitize_tools(state: AgentState) -> dict:
        sanitized: list[ToolMessage] = []
        for msg in reversed(state["messages"]):
            if not isinstance(msg, ToolMessage):
                break
            log_tool_result(msg.name or "unknown", len(str(msg.content)))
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

    # Build the graph
    builder = StateGraph(AgentState)  # type: ignore
    builder.add_node("model", call_model)
    builder.add_node("tools", ToolNode(tools))
    builder.add_node("sanitize", sanitize_tools)
    builder.add_node("validate", validate_output)

    # Routing: tool calls → tools node, final response → validate node
    def route_model(state: AgentState) -> str:
        result = tools_condition(state["messages"])
        if result == "tools":
            return "tools"
        return "validate"

    builder.set_entry_point("model")
    builder.add_conditional_edges("model", route_model)
    builder.add_edge("tools", "sanitize")
    builder.add_edge("sanitize", "model")
    builder.add_edge("validate", "__end__")

    return builder.compile()
