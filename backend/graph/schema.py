"""Kuzu graph schema derived from Pydantic models.

DDL is generated from model type annotations — no hardcoded table definitions.
"""

import datetime as dt
import types
from dataclasses import dataclass

import kuzu
from pydantic import BaseModel

from backend.logging import logger
from backend.models.graph import (
    Event,
    FaceDetection,
    MedLog,
    MedSchedule,
    Memory,
    Note,
    Person,
    Photo,
    Reminder,
)

# --- Type mapping: Python → Kuzu ---

_TYPE_MAP: dict[type, str] = {
    str: "STRING",
    int: "INT64",
    float: "DOUBLE",
    bool: "BOOL",
    dt.date: "STRING",  # stored as ISO string
    dt.datetime: "STRING",  # stored as ISO string
    list[str]: "STRING",  # JSON-encoded
    list[float]: "STRING",  # JSON-encoded (except embeddings)
}


def _kuzu_type(annotation: type) -> str:
    """Map a Python type annotation to a Kuzu column type."""
    # Unwrap Optional (X | None)
    if isinstance(annotation, types.UnionType):
        args = [a for a in annotation.__args__ if a is not type(None)]
        if args:
            return _kuzu_type(args[0])
    return _TYPE_MAP.get(annotation, "STRING")


# --- Node table definitions ---


@dataclass(frozen=True)
class NodeTable:
    """A node table derived from a Pydantic model."""

    name: str
    model: type[BaseModel]
    extra_columns: dict[str, str] | None = None  # e.g. {"embedding": "FLOAT[512]"}
    drop_fields: tuple[str, ...] = ()  # fields that become relationships

    def ddl(self) -> str:
        """Generate CREATE NODE TABLE DDL from the model."""
        cols: list[str] = []
        for field_name, field_info in self.model.model_fields.items():
            if field_name in self.drop_fields:
                continue
            if field_name == "id":
                cols.append("id STRING PRIMARY KEY")
            else:
                kuzu_type = _kuzu_type(field_info.annotation)
                cols.append(f"{field_name} {kuzu_type}")

        if self.extra_columns:
            for col_name, col_type in self.extra_columns.items():
                cols.append(f"{col_name} {col_type}")

        return f"CREATE NODE TABLE IF NOT EXISTS {self.name}({', '.join(cols)})"


@dataclass(frozen=True)
class RelTable:
    """A relationship table, optionally with edge properties."""

    name: str
    source: str
    target: str
    extra_columns: tuple[tuple[str, str], ...] = ()

    def ddl(self) -> str:
        parts = [f"FROM {self.source} TO {self.target}"]
        for col_name, col_type in self.extra_columns:
            parts.append(f"{col_name} {col_type}")
        return f"CREATE REL TABLE IF NOT EXISTS {self.name}({', '.join(parts)})"


# --- Registry ---

PERSON = NodeTable("Person", Person)
PHOTO = NodeTable("Photo", Photo)
FACE_DETECTION = NodeTable(
    "FaceDetection",
    FaceDetection,
    extra_columns={"embedding": "FLOAT[512]", "bounding_box": "FLOAT[4]"},
    drop_fields=("photo_id",),  # photo_id becomes a HAS_FACE relationship
)
MEMORY = NodeTable("Memory", Memory, drop_fields=("people_ids",))
EVENT = NodeTable("Event", Event, drop_fields=("person_id",))
REMINDER = NodeTable("Reminder", Reminder)
NOTE = NodeTable("Note", Note)
MED_SCHEDULE = NodeTable("MedSchedule", MedSchedule)
MED_LOG = NodeTable("MedLog", MedLog)

NODE_TABLES = [
    PERSON,
    PHOTO,
    FACE_DETECTION,
    MEMORY,
    EVENT,
    REMINDER,
    NOTE,
    MED_SCHEDULE,
    MED_LOG,
]

RELATED_TO = RelTable(
    "RELATED_TO", "Person", "Person", extra_columns=(("relation_type", "STRING"),)
)
HAS_FACE = RelTable("HAS_FACE", "Photo", "FaceDetection")
OF_PERSON = RelTable("OF_PERSON", "FaceDetection", "Person")
HAS_MEMORY = RelTable("HAS_MEMORY", "Person", "Memory")
SHARED_MEMORY = RelTable("SHARED_MEMORY", "Memory", "Person")
HAS_EVENT = RelTable("HAS_EVENT", "Person", "Event")
REMINDER_FOR = RelTable("REMINDER_FOR", "Reminder", "Person")
FOR_EVENT = RelTable("FOR_EVENT", "Reminder", "Event")
FOR_MEDICATION = RelTable("FOR_MEDICATION", "Reminder", "MedSchedule")
MED_LOG_FOR = RelTable("MED_LOG_FOR", "MedLog", "MedSchedule")

REL_TABLES = [
    RELATED_TO,
    HAS_FACE,
    OF_PERSON,
    HAS_MEMORY,
    SHARED_MEMORY,
    HAS_EVENT,
    REMINDER_FOR,
    FOR_EVENT,
    FOR_MEDICATION,
    MED_LOG_FOR,
]

# --- Init ---


def init_schema(conn: kuzu.Connection) -> None:
    """Apply all DDL to a Kuzu database. Safe to call repeatedly (IF NOT EXISTS)."""
    conn.execute("INSTALL vector")
    conn.execute("LOAD EXTENSION vector")

    for table in NODE_TABLES:
        conn.execute(table.ddl())

    for rel in REL_TABLES:
        conn.execute(rel.ddl())

    # Vector index for face embeddings — lives on FaceDetection, not Photo
    try:
        conn.execute(
            "CALL CREATE_VECTOR_INDEX('FaceDetection', 'face_embedding_index', 'embedding', metric := 'cosine')"
        )
    except RuntimeError as e:
        if "already exists" not in str(e).lower():
            raise

    logger.info("Kuzu schema initialized")
