"""Domain models for the Zekra knowledge graph."""

import datetime as dt

from pydantic import BaseModel, Field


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
