"""Store observations as MemoryEntry nodes in KGLite."""

import datetime as dt
import uuid

import pandas as pd
from kglite import KnowledgeGraph

from backend.config import Settings
from backend.graph.queries import save_pack
from backend.logging import logger
from backend.models.graph import DecayCategory


def store_observation(
    graph: KnowledgeGraph,
    settings: Settings,
    topic: str,
    content: str,
    category: DecayCategory = DecayCategory.VOLATILE,
    event_expires: dt.datetime | None = None,
) -> str:
    """Store a new observation as a MemoryEntry node.

    Returns the ID of the created entry.
    """
    entry_id = f"me-{uuid.uuid4().hex[:8]}"
    now = dt.datetime.now().isoformat()

    df = pd.DataFrame([{
        "id": entry_id,
        "topic": topic,
        "content": content,
        "category": str(category),
        "observed_at": now,
        "event_expires": event_expires.isoformat() if event_expires else "",
    }])

    graph.add_nodes(
        df,
        "MemoryEntry",
        "id",
        node_title_field="topic",
        conflict_handling="skip",
    )
    save_pack(graph, settings)
    logger.info("Stored observation: topic=%s, content=%s", topic, content)
    return entry_id
