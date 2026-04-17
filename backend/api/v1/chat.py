"""Chat endpoints for agent conversation."""

import asyncio
import time
from collections.abc import AsyncGenerator

from fastapi import APIRouter, Depends
from fastapi.responses import StreamingResponse
from langchain_core.callbacks import BaseCallbackHandler
from langchain_core.messages import AIMessage, BaseMessage, HumanMessage
from langgraph.graph.state import CompiledStateGraph

from backend.api.dependencies import get_agent, get_langfuse_handler
from backend.api.models import ChatRequest, ChatResponse, ChatStreamRequest
from backend.llm.context import from_chat_messages
from backend.logging import logger

router = APIRouter(tags=["chat"])

# Chunk size for simulated streaming after buffered completion.
_STREAM_CHUNK_SIZE = 20
_STREAM_CHUNK_DELAY_S = 0.01


def _run_config(tracer: BaseCallbackHandler | None) -> dict:
    """LangGraph run config: attach the Langfuse tracer when enabled."""
    return {"callbacks": [tracer]} if tracer else {}


@router.post("/chat", response_model=ChatResponse)
async def chat(
    request: ChatRequest,
    agent: CompiledStateGraph = Depends(get_agent),
    tracer: BaseCallbackHandler | None = Depends(get_langfuse_handler),
) -> ChatResponse:
    start = time.perf_counter()

    result = await agent.ainvoke(
        {"messages": [HumanMessage(content=request.message)]},
        config=_run_config(tracer),
    )

    last_message = result["messages"][-1]

    tool_calls = [
        {"tool": msg.name, "content": msg.content}
        for msg in result["messages"]
        if hasattr(msg, "name") and msg.name
    ]

    duration_ms = (time.perf_counter() - start) * 1000
    logger.info(
        "chat completed: %d chars, %d tool calls, %.1fms",
        len(str(last_message.content)),
        len(tool_calls),
        duration_ms,
    )

    return ChatResponse(
        response=last_message.content,
        tool_calls=tool_calls or None,
    )


async def _stream_agent(
    agent: CompiledStateGraph,
    messages: list[BaseMessage],
    tracer: BaseCallbackHandler | None,
) -> AsyncGenerator[str]:
    """Stream agent response as plain text (TextStreamChatTransport on frontend).

    Runs the graph to completion with `ainvoke` then chunk-yields the final
    validated `AIMessage`. Token-by-token streaming from the raw `reply` node
    would leak banned phrases to the client before `validate` could catch
    them and force a retry; buffering until the graph exits means the client
    only ever sees the final safe response.
    """
    try:
        final_state = await agent.ainvoke(
            {"messages": messages},
            config=_run_config(tracer),
        )
        final_message = final_state["messages"][-1]
        if not isinstance(final_message, AIMessage) or not final_message.content:
            return
        content = str(final_message.content)
        for start in range(0, len(content), _STREAM_CHUNK_SIZE):
            yield content[start : start + _STREAM_CHUNK_SIZE]
            await asyncio.sleep(_STREAM_CHUNK_DELAY_S)
    except Exception:
        logger.exception("Error during chat stream")
        yield "\n\nSorry, something went wrong. Please try again."


@router.post("/chat/stream")
async def chat_stream(
    request: ChatStreamRequest,
    agent: CompiledStateGraph = Depends(get_agent),
    tracer: BaseCallbackHandler | None = Depends(get_langfuse_handler),
) -> StreamingResponse:
    return StreamingResponse(
        _stream_agent(agent, from_chat_messages(request.messages), tracer),
        media_type="text/plain",
    )
