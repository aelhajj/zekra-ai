"""Chat endpoints for agent conversation."""

import time
from collections.abc import AsyncGenerator

from fastapi import APIRouter, Depends
from fastapi.responses import StreamingResponse
from langchain_core.messages import BaseMessage, HumanMessage
from langgraph.graph.state import CompiledStateGraph

from backend.agent.event_log import log_turn_end, log_turn_start
from backend.api.dependencies import get_agent
from backend.api.models import ChatRequest, ChatResponse, ChatStreamRequest
from backend.llm.context import from_chat_messages
from backend.logging import logger

router = APIRouter(tags=["chat"])


@router.post("/chat", response_model=ChatResponse)
async def chat(
    request: ChatRequest,
    agent: CompiledStateGraph = Depends(get_agent),
) -> ChatResponse:
    log_turn_start(request.message)
    start = time.perf_counter()

    result = await agent.ainvoke({"messages": [HumanMessage(content=request.message)]})

    last_message = result["messages"][-1]

    tool_calls = [
        {"tool": msg.name, "content": msg.content}
        for msg in result["messages"]
        if hasattr(msg, "name") and msg.name
    ]

    duration_ms = (time.perf_counter() - start) * 1000
    log_turn_end(len(str(last_message.content)), len(tool_calls), duration_ms)

    return ChatResponse(
        response=last_message.content,
        tool_calls=tool_calls or None,
    )


async def _stream_agent(
    agent: CompiledStateGraph,
    messages: list[BaseMessage],
) -> AsyncGenerator[str]:
    """Stream agent response as plain text (TextStreamChatTransport on frontend)."""
    try:
        async for event in agent.astream_events(
            {"messages": messages},
            version="v2",
        ):
            if event["event"] == "on_chat_model_stream":
                content = event["data"]["chunk"].content
                if content:
                    yield content
    except Exception:
        logger.exception("Error during chat stream")
        yield "\n\nSorry, something went wrong. Please try again."


@router.post("/chat/stream")
async def chat_stream(
    request: ChatStreamRequest,
    agent: CompiledStateGraph = Depends(get_agent),
) -> StreamingResponse:
    return StreamingResponse(
        _stream_agent(agent, from_chat_messages(request.messages)),
        media_type="text/plain",
    )
