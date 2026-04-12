"""API request/response schemas."""

import datetime as dt
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

from backend.models.graph import ReminderCreate

# --- Chat ---


class ChatMessagePart(BaseModel):
    """A single part within an AI SDK v4 message."""

    model_config = ConfigDict(extra="ignore")

    type: str
    text: str | None = None


class ChatMessage(BaseModel):
    """AI SDK v4 message format: text lives in parts, not content."""

    model_config = ConfigDict(extra="ignore")

    role: Literal["user", "assistant", "system"]
    parts: list[ChatMessagePart] = Field(min_length=1)

    @property
    def text(self) -> str:
        """Extract concatenated text from all text parts."""
        return "".join(p.text for p in self.parts if p.type == "text" and p.text)


class ChatStreamRequest(BaseModel):
    """Request body sent by the Vercel AI SDK TextStreamChatTransport."""

    model_config = ConfigDict(extra="ignore")

    messages: list[ChatMessage] = Field(min_length=1)


class ChatRequest(BaseModel):
    """Simple single-message request (non-streaming endpoint)."""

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


# --- Identify ---


class IdentifyCandidate(BaseModel):
    person_id: str
    person_name: str
    face_id: str = Field(
        description="ID of the matched FaceDetection node, for traceability "
        "(not the query face — the KG face this one was matched against)"
    )
    score: float
    confidence: str = Field(
        description="Confidence tier: 'high' (score > 0.7), 'low' (0.4–0.7), or 'none' (< 0.4)",
        examples=["high", "low", "none"],
    )


class IdentifyResponse(BaseModel):
    candidates: list[IdentifyCandidate]
    face_detected: bool


# --- Person ---


class PersonUpdate(BaseModel):
    """Caregiver annotates a person: name, relationship, memories, etc."""

    name: str | None = Field(default=None, min_length=1, max_length=200)
    relationship: str | None = Field(default=None, min_length=1, max_length=100)
    date_of_birth: dt.date | None = None
    description: str | None = Field(default=None, max_length=1000)
    notes: str | None = Field(default=None, max_length=2000)
    # Memories as free-text — caregiver adds context about shared experiences
    memories: str | None = Field(default=None, max_length=5000)


# --- Ingest ---


class IngestRequest(BaseModel):
    """Resume a paused ingest session with caregiver labels and optional merges."""

    thread_id: str
    labels: dict[str, str] = Field(
        description="Cluster labels from caregiver review. "
        "Keys are cluster_ids; values are an existing person_id, "
        "'new:<Name>' for new persons, or 'skip' to discard."
    )
    merges: list[list[str]] = Field(
        default_factory=list,
        description="Cluster merge pairs: [[surviving_id, absorbed_id], ...]. "
        "Applied before labels are processed.",
    )


class IngestResponse(BaseModel):
    thread_id: str
    status: str = Field(
        description="'awaiting_review' (graph paused for caregiver input), "
        "'done' (all faces resolved), or 'failed'"
    )
    photo_count: int
    review_payload: dict | None = Field(
        default=None,
        description="Present when status='awaiting_review': clusters, "
        "merge_hints, and per-cluster match candidates",
    )


class IngestSessionResponse(BaseModel):
    thread_id: str
    status: str
    created_at: str
    updated_at: str
    photo_count: int
    error: str | None = None


class SessionClusterResponse(BaseModel):
    """A cluster result from a completed ingest session."""

    cluster_id: str
    thumbnails: list[str]
    face_count: int
    date_range: tuple[str, str] | None = None
    candidates: list[IdentifyCandidate] = []
    label: str
    person_id: str | None = None
    person_name: str | None = None
    photo_ids: list[str] = []


class FaceInPhoto(BaseModel):
    """A detected face within a photo, with its person assignment."""

    face_id: str
    person_id: str | None = None
    person_name: str | None = None
    thumbnail_path: str


class PhotoDetailResponse(BaseModel):
    """A photo with its annotations and detected faces."""

    photo_id: str
    file_path: str
    caption: str = ""
    location: str = ""
    occasion: str = ""
    date_taken: str | None = None
    faces: list[FaceInPhoto] = []


class SessionDetailResponse(BaseModel):
    """Full detail view for a completed ingest session."""

    thread_id: str
    status: str
    created_at: str
    updated_at: str
    photo_count: int
    clusters: list[SessionClusterResponse] = []
    photos: list[PhotoDetailResponse] = []


class PhotoUpdate(BaseModel):
    """Caregiver updates photo annotations."""

    caption: str | None = Field(default=None, max_length=2000)
    location: str | None = Field(default=None, max_length=500)
    occasion: str | None = Field(default=None, max_length=500)


# --- Medication ---


class MedScheduleCreate(BaseModel):
    """Caregiver creates a medication schedule."""

    medication: str = Field(min_length=1, max_length=200)
    dosage: str = Field(min_length=1, max_length=100)
    times: list[str] = Field(min_length=1, description="Times per day, e.g. ['08:00', '20:00']")
    notes: str | None = Field(default=None, max_length=1000)


class MedConfirm(BaseModel):
    """Patient or caregiver confirms a dose was taken."""

    med_schedule_id: str
    confirmed_by: str = Field(pattern="^(patient|caregiver)$")
    notes: str | None = Field(default=None, max_length=500)


class PendingDose(BaseModel):
    """A medication dose that hasn't been confirmed today."""

    schedule_id: str
    medication: str
    dosage: str
    times: list[str]
    notes: str | None = None


# --- Reminder ---


class ReminderCreateRequest(ReminderCreate):
    """Request body for POST /reminders — extends ReminderCreate with edge targets."""

    event_id: str | None = Field(default=None, description="If set, create FOR_EVENT edge")
    med_schedule_id: str | None = Field(
        default=None, description="If set, create FOR_MEDICATION edge"
    )


# --- Relationships ---


class RelationshipUpsert(BaseModel):
    """Set or update a RELATED_TO edge between two People."""

    relation_type: str = Field(
        min_length=1,
        max_length=100,
        description="e.g. 'sister', 'son', 'doctor', 'neighbor'",
    )


class RelationshipRead(BaseModel):
    """Flattened view of a RELATED_TO edge."""

    person_a_id: str
    person_b_id: str
    relation_type: str
