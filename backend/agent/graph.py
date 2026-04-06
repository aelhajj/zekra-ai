"""LangGraph agent — ReAct pattern with person/memory search tools.

Flow:
    user message → model (decides tool or response) → tool → model → ... → response
"""

import kglite
from langchain_core.messages import trim_messages
from langgraph.graph import StateGraph
from langgraph.graph.state import CompiledStateGraph
from langgraph.prebuilt import ToolNode, tools_condition

from backend.agent.prompts import load_system_prompt
from backend.agent.state import AgentState
from backend.agent.tools import make_tools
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

    # Build the graph
    builder = StateGraph(AgentState)
    builder.add_node("model", call_model)
    builder.add_node("tools", ToolNode(tools))

    builder.set_entry_point("model")
    builder.add_conditional_edges("model", tools_condition)
    builder.add_edge("tools", "model")

    return builder.compile()
