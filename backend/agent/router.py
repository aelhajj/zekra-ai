"""Structured-output router for the chat agent.

Replaces free-form tool-calling by picking one action (and its args) via a
Pydantic discriminated union. Small open models (Gemma 4 2B) are reliable at
JSON classification into a fixed label set; they are not reliable at deciding
whether to invoke a tool in the middle of a conversation.

The action set mirrors `backend/agent/tool_schemas.py` (the source of truth
shared with fine-tune data generation): seven user-facing actions plus
`answer` for prose-only turns and `identify_person` reserved for the image
bypass path.
"""

import asyncio
from typing import Annotated, Literal, cast

from pydantic import BaseModel, Field

from backend.agent.prompts import load_system_prompt
from backend.agent.state import AgentState
from backend.llm.client import LLMClient
from backend.llm.context import prepare_messages_for_agent
from backend.logging import logger


class Answer(BaseModel):
    """Reply directly without calling any tool."""

    action: Literal["answer"] = "answer"


class MakeNote(BaseModel):
    """Save an observation the patient just stated."""

    action: Literal["make_note"] = "make_note"
    topic: str = Field(description="Normalized slug, e.g. 'keys_location', 'coffee_preference'.")
    content: str = Field(description="The specific observation, e.g. 'on the kitchen counter'.")


class Lookup(BaseModel):
    """Search stored observations for a topic."""

    action: Literal["lookup"] = "lookup"
    topic: str


class CheckMeds(BaseModel):
    """Check today's medication status."""

    action: Literal["check_meds"] = "check_meds"


class TodaySummary(BaseModel):
    """Get today's agenda."""

    action: Literal["today_summary"] = "today_summary"


class GetMemories(BaseModel):
    """Retrieve shared memories about a person the patient named."""

    action: Literal["get_memories"] = "get_memories"
    person_name: str = Field(
        description="The person's name as the patient said it; the dispatcher fuzzy-matches."
    )


class GetHelp(BaseModel):
    """Surface caregiver contact info when the patient signals distress."""

    action: Literal["get_help"] = "get_help"


class CreateReminder(BaseModel):
    """Schedule a reminder at a natural-language time."""

    action: Literal["create_reminder"] = "create_reminder"
    title: str = Field(description="Short label, e.g. 'water the plant'.")
    trigger_at: str = Field(
        description=(
            "Natural-language time phrase, e.g. '5pm', 'tomorrow morning', "
            "'in 2 hours'. Pass the patient's words verbatim — do NOT convert to ISO 8601."
        )
    )


class IdentifyPerson(BaseModel):
    """Identify a person from a photo. Dispatched via image bypass, not via router."""

    action: Literal["identify_person"] = "identify_person"
    image_path: str


Decision = Annotated[
    Answer
    | MakeNote
    | Lookup
    | CheckMeds
    | TodaySummary
    | GetMemories
    | GetHelp
    | CreateReminder
    | IdentifyPerson,
    Field(discriminator="action"),
]


class RouterDecision(BaseModel):
    """Router output: chosen action (with args) + short reasoning for traces."""

    decision: Decision
    reasoning: str = ""


_client: LLMClient | None = None


def _get_client() -> LLMClient:
    global _client
    if _client is None:
        _client = LLMClient()
    return _client


async def router_node(state: AgentState) -> dict:
    """Classify the patient's latest turn into one action + args.

    On structured-output failure, falls back to `Answer` so the patient
    never sees a crash.
    """
    system_message = load_system_prompt("router")
    messages = prepare_messages_for_agent(state["messages"], system_message)
    decision: RouterDecision
    try:
        decision = cast(
            RouterDecision,
            await asyncio.to_thread(
                _get_client().chat_structured, messages, RouterDecision
            ),
        )
    except Exception as exc:  # noqa: BLE001 — last-resort fallback, any failure routes to Answer
        logger.warning(
            "router structured-output failed after retries: %s; defaulting to answer", exc
        )
        decision = RouterDecision(decision=Answer(), reasoning="router_fallback")

    logger.debug("router decision: %s (%s)", decision.decision.action, decision.reasoning)
    return {"decision": decision.model_dump()}
