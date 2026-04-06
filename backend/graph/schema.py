"""Graph schema definition — declarative node types and relationships.

Defines the Zekra knowledge graph structure: people through time,
their photos, shared memories, events, and reminders.
"""

from dataclasses import dataclass


@dataclass(frozen=True)
class NodeType:
    name: str
    title_field: str = "title"


@dataclass(frozen=True)
class RelationType:
    name: str
    source: str
    target: str


# --- Node types ---

PERSON = NodeType("Person", title_field="name")
PHOTO = NodeType("Photo", title_field="label")
MEMORY = NodeType("Memory", title_field="title")
EVENT = NodeType("Event", title_field="title")
REMINDER = NodeType("Reminder", title_field="title")

NODE_TYPES = [PERSON, PHOTO, MEMORY, EVENT, REMINDER]

# --- Relationship types ---

# Person relationships
RELATED_TO = RelationType("RELATED_TO", source="Person", target="Person")

# Photo → Person
HAS_PHOTO = RelationType("HAS_PHOTO", source="Person", target="Photo")

# Memory → Person (who's involved)
HAS_MEMORY = RelationType("HAS_MEMORY", source="Person", target="Memory")
SHARED_MEMORY = RelationType("SHARED_MEMORY", source="Memory", target="Person")

# Event → Person
HAS_EVENT = RelationType("HAS_EVENT", source="Person", target="Event")

# Reminder (standalone, optionally linked to person)
REMINDER_FOR = RelationType("REMINDER_FOR", source="Reminder", target="Person")

RELATION_TYPES = [RELATED_TO, HAS_PHOTO, HAS_MEMORY, SHARED_MEMORY, HAS_EVENT, REMINDER_FOR]
