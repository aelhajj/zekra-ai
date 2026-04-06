"""API request/response schemas."""

import datetime as dt

from pydantic import BaseModel, Field

# --- Chat ---


class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=2000)


class ChatResponse(BaseModel):
    response: str
    tool_calls: list[dict] | None = None


# --- Person ---


class PersonCreate(BaseModel):
    """Manual person creation (fallback until face clustering assigns photos)."""

    name: str = Field(min_length=1, max_length=200)
    relationship: str = Field(min_length=1, max_length=100)
    date_of_birth: dt.date | None = None
    description: str | None = Field(default=None, max_length=1000)
    notes: str | None = Field(default=None, max_length=2000)


class PersonUpdate(BaseModel):
    """Caregiver annotates a person — name, relationship, memories, etc."""

    name: str | None = Field(default=None, min_length=1, max_length=200)
    relationship: str | None = Field(default=None, min_length=1, max_length=100)
    date_of_birth: dt.date | None = None
    description: str | None = Field(default=None, max_length=1000)
    notes: str | None = Field(default=None, max_length=2000)
    # Memories as free-text — caregiver adds context about shared experiences
    memories: str | None = Field(default=None, max_length=5000)
