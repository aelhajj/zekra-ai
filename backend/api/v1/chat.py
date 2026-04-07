"""Chat endpoints for agent conversation."""

import json
import time
from collections.abc import AsyncGenerator

from fastapi import APIRouter, Depends
from fastapi.responses import StreamingResponse
from langchain_core.messages import HumanMessage
from langgraph.graph.state import CompiledStateGraph

from backend.agent.event_log import log_turn_end, log_turn_start
from backend.api.dependencies import get_agent
from backend.api.models import ChatRequest, ChatResponse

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


async def _stream_agent(agent: CompiledStateGraph, message: str) -> AsyncGenerator[str]:
    """Stream agent events as SSE in Vercel AI SDK format (frontend expects this)."""
    async for event in agent.astream_events(
        {"messages": [HumanMessage(content=message)]},
        version="v2",
    ):
        kind = event["event"]

        if kind == "on_chat_model_stream":
            content = event["data"]["chunk"].content
            if content:
                yield f"0:{json.dumps(content)}\n"

        elif kind == "on_tool_start":
            tool_name = event["name"]
            yield f"8:{json.dumps([{'toolCallId': event['run_id'], 'toolName': tool_name}])}\n"

        elif kind == "on_tool_end":
            yield f"9:{json.dumps([{'toolCallId': event['run_id'], 'result': str(event['data']['output'])[:500]}])}\n"

    yield 'd:{"finishReason":"stop"}\n'


@router.post("/chat/stream")
async def chat_stream(
    request: ChatRequest,
    agent: CompiledStateGraph = Depends(get_agent),
) -> StreamingResponse:
    return StreamingResponse(
        _stream_agent(agent, request.message),
        media_type="text/plain",
    )
