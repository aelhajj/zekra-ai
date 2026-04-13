"""Chat endpoints for agent conversation."""

import time
from collections.abc import AsyncGenerator

from fastapi import APIRouter, Depends
from fastapi.responses import StreamingResponse
from langchain_core.callbacks import BaseCallbackHandler
from langchain_core.messages import BaseMessage, HumanMessage
from langgraph.graph.state import CompiledStateGraph

from backend.api.dependencies import get_agent, get_langfuse_handler
from backend.api.models import ChatRequest, ChatResponse, ChatStreamRequest
from backend.llm.context import from_chat_messages
from backend.logging import logger

router = APIRouter(tags=["chat"])

# Nodes that produce patient-facing text. The router node also calls the LLM
# (via chat_structured → invoke) but its JSON output must not reach the client.
_REPLY_NODES = {"reply", "note_reply", "identify_reply"}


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

    Only the reply-family nodes' tokens reach the client (see `_REPLY_NODES`).
    The router node also invokes the chat model via `chat_structured`, and its
    raw JSON would leak into the stream without the langgraph_node filter.
    """
    try:
        async for event in agent.astream_events(
            {"messages": messages},
            version="v2",
            config=_run_config(tracer),
        ):
            if event["event"] != "on_chat_model_stream":
                continue
            if event.get("metadata", {}).get("langgraph_node") not in _REPLY_NODES:
                continue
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
    tracer: BaseCallbackHandler | None = Depends(get_langfuse_handler),
) -> StreamingResponse:
    return StreamingResponse(
        _stream_agent(agent, from_chat_messages(request.messages), tracer),
        media_type="text/plain",
    )
