"""Domain models for the Zekra knowledge graph."""

import datetime as dt
from enum import StrEnum

from pydantic import BaseModel, Field


class DecayCategory(StrEnum):
    """How quickly a Note goes stale."""

    VOLATILE = "volatile"  # location observations, <24h
    SLOW_DECAY = "slow_decay"  # routines, habits, <7d
    PERMANENT = "permanent"  # identity facts, never expires
    EVENT = "event"  # expires after a specific date


class FreshnessTier(StrEnum):
    """How confidently the agent should present a note."""

    FRESH = "fresh"  # present confidently
    HEDGE = "hedge"  # present with uncertainty ("last I heard...")
    STALE = "stale"  # deprioritize, mention only if nothing fresher exists


# --- Cross-cutting mixins ---


class Identifiable(BaseModel):
    """Server-generated primary key — present on read, absent on create."""

    id: str


class Timestamped(BaseModel):
    """Audit timestamps — insertion + update."""

    created_at: dt.datetime = Field(default_factory=dt.datetime.now)
    updated_at: dt.datetime = Field(default_factory=dt.datetime.now)


# --- Person / Photo / FaceDetection ---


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
    """A raw uploaded image. A photo may contain zero, one, or many detected faces.

    Face-level attributes (embedding, bbox, age_era) live on FaceDetection — a single
    photo can contain multiple people at different life stages, so those can't be
    photo-level fields.
    """

    id: str
    file_path: str = Field(description="Relative path to the image file on disk")
    label: str = Field(description="Caregiver-provided caption, e.g. 'Family Eid 2023'")
    date_taken: dt.date | None = Field(default=None, description="EXIF capture date if available")
    uploaded_at: dt.datetime = Field(
        default_factory=dt.datetime.now,
        description="Server clock at ingest; distinct from EXIF date_taken",
    )
    caption: str = Field(
        default="", description="Caregiver description of what's happening in the photo"
    )
    location: str = Field(default="", description="Where the photo was taken")
    occasion: str = Field(default="", description="Event or occasion, e.g. 'Eid 2023', 'birthday'")


class FaceDetection(BaseModel):
    """A single detected face within a Photo.

    One Photo can have many FaceDetections (group photos). Each face carries its
    own age_era because people in the same photo can be at different life stages.
    The 512-d embedding and 4-d bbox live in the Kuzu schema as FLOAT[N] columns,
    not on this Pydantic model — see backend/graph/schema.py.
    """

    id: str
    photo_id: str = Field(description="Parent Photo id; persisted as HAS_FACE edge")
    detection_score: float = Field(description="InsightFace detector confidence (0..1)")
    age_era: str | None = Field(
        default=None,
        description="Life stage inferred for this face: child, teen, young_adult, adult, middle_aged, elderly",
    )
    thumbnail_path: str = Field(
        description="Cropped face thumbnail on disk, for caregiver review UI"
    )


# --- Memory: nostalgic souvenirs tied to people ---


class MemoryCreate(BaseModel):
    """Business fields for creating a Memory."""

    title: str = Field(description="Short title, e.g. 'Friday park visits with Ahmad'")
    description: str = Field(description="Detailed description of the memory")
    date: dt.date | None = None
    people_ids: list[str] = Field(default_factory=list, description="IDs of people involved")


class Memory(Identifiable, Timestamped, MemoryCreate):
    """Persisted Memory record — a shared experience tied to people."""


# --- Event: dated things to attend ---


class EventCreate(BaseModel):
    """Business fields for creating an Event."""

    title: str
    description: str | None = None
    event_date: dt.datetime
    person_id: str | None = Field(default=None, description="Person this event is with")
    event_type: str = Field(description="appointment, birthday, gathering, medication, other")


class Event(Identifiable, Timestamped, EventCreate):
    """Persisted Event record."""


# --- Reminder: unified proactive surfacing layer ---


class ReminderCreate(BaseModel):
    """Business fields for creating a Reminder.

    A Reminder can stand alone (freeform todo) or link to an Event / MedSchedule
    via `FOR_EVENT` / `FOR_MEDICATION` edges. The link IDs are resolved from
    those edges on read — not stored on the node.
    """

    title: str
    content: str = ""
    trigger_at: dt.datetime | None = Field(
        default=None, description="When this reminder should surface"
    )
    recurrence: str | None = Field(default=None, description="RRULE string for recurring reminders")
    category: str = Field(default="todo", description="Free-form label: todo, routine, important, other")
    person_id: str | None = Field(default=None, description="Optional person this relates to")


class Reminder(Identifiable, Timestamped, ReminderCreate):
    """Persisted Reminder — proactive surfacing layer with a done state."""

    done: bool = False


class ReminderRead(Reminder):
    """Reminder response shape: adds `event_id` / `med_schedule_id` resolved from edges."""

    event_id: str | None = None
    med_schedule_id: str | None = None


# --- Note: reactive-lookup observations (renamed from MemoryEntry) ---


class NoteCreate(BaseModel):
    """Business fields for creating a Note."""

    topic: str = Field(description="Normalized slug, e.g. 'keys_location', 'wallet_location'")
    content: str = Field(description="The observation, e.g. 'on the kitchen counter'")
    category: DecayCategory = Field(
        default=DecayCategory.VOLATILE,
        description="Decay category: volatile (<24h), slow_decay (<7d), permanent, event",
    )
    event_expires: dt.datetime | None = Field(
        default=None, description="For 'event' category: when this entry expires"
    )


class Note(Identifiable, NoteCreate):
    """A single observation stored for reactive lookup.

    Multiple entries per topic build a history — "keys were on counter (5x),
    on table (2x)". Frequency + recency ranking surfaces the best suggestions.
    `observed_at` is the semantic timestamp (the freshness/decay key), so no
    `Timestamped` mixin — `created_at` would be redundant noise.
    """

    observed_at: dt.datetime = Field(default_factory=dt.datetime.now)


# --- Medication ---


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
