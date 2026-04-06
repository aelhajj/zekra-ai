"""LangGraph agent — ReAct pattern with person/memory search tools.

Flow:
    user message → model → tool → sanitize → model → ... → validate → response

Three safety layers:
    1. System prompt (clinical guardrails baked into every LLM call)
    2. Tool result sanitization (scrub KG data before agent sees it)
    3. Output validation (catch banned phrases in final response)
"""

import kglite
from langchain_core.messages import AIMessage, ToolMessage, trim_messages
from langgraph.graph import StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.prebuilt import ToolNode, tools_condition

from backend.agent.prompts import load_system_prompt
from backend.agent.state import AgentState
from backend.agent.tools import make_tools
from backend.agent.validation import sanitize_tool_result, validate_response
from backend.config import settings
from backend.llm.client import LLMClient
from backend.logging import logger


def create_agent() -> CompiledStateGraph:
    """Create the LangGraph agent.

    Returns:
        Compiled LangGraph StateGraph.
    """
    # Load the knowledge graph
    pack_path = settings.packs_dir / "zekra.kgl"
    if not pack_path.exists():
        raise FileNotFoundError(f"No pack at {pack_path}. Run: make setup-kg")
    kg = kglite.load(str(pack_path))
    logger.info("Loaded graph pack: %s", pack_path)

    # Build tools that operate on this graph
    tools = make_tools(kg)

    # LLM with tool binding
    client = LLMClient()
    llm = client.bind_tools(tools)

    # System prompt with graph schema injected
    system_message = load_system_prompt(
        graph_schema=kg.describe(),
    )

    # Agent node: trim context, prepend system message, invoke model
    def call_model(state: AgentState) -> dict:
        trimmed = trim_messages(
            state["messages"],
            max_tokens=8000,
            token_counter="approximate",
            strategy="last",
            include_system=False,
            start_on="human",
        )
        messages = [system_message, *trimmed]
        response = llm.invoke(messages)
        return {"messages": [response]}

    # Validation node: check the final response for banned phrases
    def validate_output(state: AgentState) -> dict:
        last_message = state["messages"][-1]
        # Only validate text responses (not tool calls)
        if not isinstance(last_message, AIMessage) or not last_message.content:
            return {"messages": []}
        if last_message.tool_calls:
            return {"messages": []}

        result = validate_response(str(last_message.content))
        if result.is_safe:
            return {"messages": []}

        # Replace the unsafe message with the sanitized version
        logger.warning("Sanitized agent output — flagged: %s", result.flagged_phrases)
        return {"messages": [AIMessage(content=result.sanitized_text)]}

    # Layer 2: sanitize tool results before the agent sees them
    def sanitize_tools(state: AgentState) -> dict:
        sanitized: list[ToolMessage] = []
        for msg in reversed(state["messages"]):
            if not isinstance(msg, ToolMessage):
                break
            clean_content = sanitize_tool_result(str(msg.content))
            if clean_content != str(msg.content):
                sanitized.append(
                    ToolMessage(
                        content=clean_content,
                        tool_call_id=msg.tool_call_id,
                        name=msg.name,
                    )
                )
        return {"messages": sanitized}

    # Build the graph
    builder = StateGraph(AgentState)
    builder.add_node("model", call_model)
    builder.add_node("tools", ToolNode(tools))
    builder.add_node("sanitize", sanitize_tools)
    builder.add_node("validate", validate_output)

    # Routing: tool calls → tools node, final response → validate node
    def route_model(state: AgentState) -> str:
        result = tools_condition(state)
        if result == "tools":
            return "tools"
        return "validate"

    builder.set_entry_point("model")
    builder.add_conditional_edges("model", route_model)
    builder.add_edge("tools", "sanitize")
    builder.add_edge("sanitize", "model")
    builder.add_edge("validate", "__end__")

    return builder.compile()
