"""Recall observations by topic with frequency-weighted recency ranking."""

import datetime as dt
from dataclasses import dataclass

from backend.graph.store import GraphStore
from backend.memory.decay import freshness_tier, recall_score
from backend.models.graph import DecayCategory, FreshnessTier


@dataclass
class RecallResult:
    """A ranked observation for a topic."""

    content: str
    count: int
    last_observed: dt.datetime
    freshness: FreshnessTier
    score: float
    is_current: bool  # most recent observation overall


def recall_topic(store: GraphStore, topic: str) -> list[RecallResult]:
    """Search memory entries by topic, return frequency-ranked results.

    Groups entries by content, counts occurrences, and ranks by
    score = count * recency_factor. The most recent entry is marked
    as current; the rest are alternatives sorted by score.
    """
    rows = store.query(
        "MATCH (m:MemoryEntry) "
        "WHERE m.topic CONTAINS $topic "
        "RETURN m.content, m.category, m.observed_at, m.event_expires "
        "ORDER BY m.observed_at DESC",
        params={"topic": topic},
    )
    if not rows:
        return []

    # Filter out expired event entries
    now = dt.datetime.now()
    active_rows = []
    for row in rows:
        if row.get("event_expires"):
            try:
                expires = dt.datetime.fromisoformat(str(row["event_expires"]))
                if expires < now:
                    continue
            except (ValueError, TypeError):
                pass
        active_rows.append(row)

    if not active_rows:
        return []

    # Group by content: count occurrences, track most recent
    groups: dict[str, dict] = {}
    for row in active_rows:
        content = str(row["content"])
        observed = dt.datetime.fromisoformat(str(row["observed_at"]))
        category = str(row.get("category", "volatile"))

        if content not in groups:
            groups[content] = {
                "count": 0,
                "last_observed": observed,
                "category": category,
            }
        groups[content]["count"] += 1
        if observed > groups[content]["last_observed"]:
            groups[content]["last_observed"] = observed

    # Find the overall most recent content
    most_recent_content = active_rows[0]["content"]

    # Build ranked results
    results: list[RecallResult] = []
    for content, info in groups.items():
        cat = (
            DecayCategory(info["category"])
            if info["category"] in DecayCategory
            else DecayCategory.VOLATILE
        )
        results.append(
            RecallResult(
                content=content,
                count=info["count"],
                last_observed=info["last_observed"],
                freshness=freshness_tier(info["last_observed"], cat),
                score=recall_score(info["count"], info["last_observed"]),
                is_current=(content == most_recent_content),
            )
        )

    # Sort: current first, then by score descending
    results.sort(key=lambda r: (not r.is_current, -r.score))
    return results
