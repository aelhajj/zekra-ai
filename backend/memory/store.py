"""Store observations as MemoryEntry nodes in Kuzu via GraphStore."""

import datetime as dt
import uuid

from backend.graph.store import GraphStore
from backend.logging import logger
from backend.models.graph import DecayCategory, MemoryEntry


def store_observation(
    store: GraphStore,
    topic: str,
    content: str,
    category: DecayCategory = DecayCategory.VOLATILE,
    event_expires: dt.datetime | None = None,
) -> str:
    """Store a new observation as a MemoryEntry node.

    Returns the ID of the created entry.
    """
    entry_id = f"me-{uuid.uuid4().hex[:8]}"
    entry = MemoryEntry(
        id=entry_id,
        topic=topic,
        content=content,
        category=category,
        observed_at=dt.datetime.now(),
        event_expires=event_expires,
    )
    store.create_node("MemoryEntry", entry)
    logger.info("Stored observation: topic=%s, content=%s", topic, content)
    return entry_id
