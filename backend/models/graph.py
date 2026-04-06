"""Domain models for the Zekra knowledge graph."""

import datetime as dt
from enum import StrEnum

from pydantic import BaseModel, Field


class DecayCategory(StrEnum):
    """How quickly a memory entry goes stale."""

    VOLATILE = "volatile"      # location observations, <24h
    SLOW_DECAY = "slow_decay"  # routines, habits, <7d
    PERMANENT = "permanent"    # identity facts, never expires
    EVENT = "event"            # expires after a specific date


class FreshnessTier(StrEnum):
    """How confidently the agent should present a memory entry."""

    FRESH = "fresh"  # present confidently
    HEDGE = "hedge"  # present with uncertainty ("last I heard...")
    STALE = "stale"  # deprioritize, mention only if nothing fresher exists


class Person(BaseModel):
    """A person in the patient's life."""

    id: str
    name: str
    relationship: str = Field(
        description="Relationship to the patient, e.g. 'grandson', 'doctor', 'neighbor'"
    )
    date_of_birth: dt.date | None = None
    description: str | None = Field(
        default=None, description="Physical description, personality, key traits"
    )
    notes: str | None = None


class Photo(BaseModel):
    """A photo of a person, potentially at different ages."""

    id: str
    person_id: str
    file_path: str = Field(description="Relative path to the image file")
    label: str = Field(description="Short description, e.g. 'Ahmad age 5 at the park'")
    date_taken: dt.date | None = None
    age_era: str | None = Field(
        default=None,
        description="Life stage: child, teen, young_adult, adult, middle_aged, elderly",
    )


class Memory(BaseModel):
    """A shared memory or experience between the patient and people."""

    id: str
    title: str = Field(description="Short title, e.g. 'Friday park visits with Ahmad'")
    description: str = Field(description="Detailed description of the memory")
    date: dt.date | None = None
    people_ids: list[str] = Field(default_factory=list, description="IDs of people involved")


class Event(BaseModel):
    """A scheduled event like an appointment, birthday, or gathering."""

    id: str
    title: str
    description: str | None = None
    event_date: dt.datetime
    person_id: str | None = Field(default=None, description="Person this event is with")
    event_type: str = Field(description="appointment, birthday, gathering, medication, other")


class Reminder(BaseModel):
    """A daily life note (where are my keys, what medication do I take)."""

    id: str
    title: str
    content: str
    category: str = Field(description="keys, medication, routine, important, other")
    person_id: str | None = Field(default=None, description="Optional person this relates to")
    created_at: dt.datetime = Field(default_factory=dt.datetime.now)
    updated_at: dt.datetime = Field(default_factory=dt.datetime.now)


# --- Phase 3: Memory Layer & Medication ---


class MemoryEntry(BaseModel):
    """A single observation from conversation, grouped by topic.

    Multiple entries per topic build a history — "keys were on counter (5x),
    on table (2x)". Frequency + recency ranking surfaces the best suggestions.
    """

    id: str
    topic: str = Field(description="Normalized slug, e.g. 'keys_location', 'wallet_location'")
    content: str = Field(description="The observation, e.g. 'on the kitchen counter'")
    category: DecayCategory = Field(
        description="Decay category: volatile (<24h), slow_decay (<7d), permanent, event"
    )
    observed_at: dt.datetime = Field(default_factory=dt.datetime.now)
    event_expires: dt.datetime | None = Field(
        default=None, description="For 'event' category: when this entry expires"
    )


class MedSchedule(BaseModel):
    """A medication prescription set by the caregiver."""

    id: str
    medication: str = Field(description="Medication name, e.g. 'Donepezil'")
    dosage: str = Field(description="Dosage, e.g. '10mg', '1 tablet'")
    times: list[str] = Field(description="Times per day, e.g. ['08:00', '20:00']")
    notes: str | None = None
    active: bool = True


class MedLog(BaseModel):
    """Confirmation that a dose was taken."""

    id: str
    med_schedule_id: str = Field(description="ID of the MedSchedule this confirms")
    taken_at: dt.datetime = Field(default_factory=dt.datetime.now)
    confirmed_by: str = Field(description="'patient' or 'caregiver'")
    notes: str | None = None
