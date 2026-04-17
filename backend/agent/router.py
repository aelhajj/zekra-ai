"""Structured-output router for the chat agent.

Replaces free-form tool-calling by picking one action (and its args) via a
Pydantic discriminated union. Small open models (Gemma 4 2B) are reliable at
JSON classification into a fixed label set; they are not reliable at deciding
whether to invoke a tool in the middle of a conversation.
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
    """Save an observation the patient has just stated."""

    action: Literal["make_note"] = "make_note"
    topic: str = Field(description="Normalized slug, e.g. 'keys_location', 'coffee_preference'.")
    content: str = Field(description="The specific observation, e.g. 'on the kitchen counter'.")


class Lookup(BaseModel):
    """Search stored observations for a topic."""

    action: Literal["lookup"] = "lookup"
    topic: str


class FindPerson(BaseModel):
    """Find a person by name."""

    action: Literal["find_person"] = "find_person"
    name: str


class GetPersonProfile(BaseModel):
    """Get the full profile of a person by ID."""

    action: Literal["get_person_profile"] = "get_person_profile"
    person_id: str


class ListPeople(BaseModel):
    """List all people in the knowledge graph."""

    action: Literal["list_people"] = "list_people"


class GetMemories(BaseModel):
    """Get shared memories, optionally filtered by a person."""

    action: Literal["get_memories"] = "get_memories"
    person_id: str | None = None


class GetEvents(BaseModel):
    """Get scheduled events."""

    action: Literal["get_events"] = "get_events"


class GetReminders(BaseModel):
    """Get reminders due within the next 24 hours."""

    action: Literal["get_reminders"] = "get_reminders"
    category: str | None = None


class CheckMeds(BaseModel):
    """Check today's medication status."""

    action: Literal["check_meds"] = "check_meds"


class TodaySummary(BaseModel):
    """Get today's agenda."""

    action: Literal["today_summary"] = "today_summary"


class IdentifyPerson(BaseModel):
    """Identify a person from a photo. Dispatched via image bypass, not via router."""

    action: Literal["identify_person"] = "identify_person"
    image_path: str


Decision = Annotated[
    Answer
    | MakeNote
    | Lookup
    | FindPerson
    | GetPersonProfile
    | ListPeople
    | GetMemories
    | GetEvents
    | GetReminders
    | CheckMeds
    | TodaySummary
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
        # asyncio.to_thread loses the generic return type; cast recovers it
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
