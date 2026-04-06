"""Shared helpers for v1 endpoints."""

import uuid

from fastapi import HTTPException
from kglite import KnowledgeGraph

from backend.config import Settings
from backend.logging import logger


def new_id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:8]}"


def save_pack(kg: KnowledgeGraph, settings: Settings) -> None:
    """Persist the graph to disk after a mutation."""
    pack_path = settings.packs_dir / "zekra.kgl"
    settings.packs_dir.mkdir(parents=True, exist_ok=True)
    kg.save(str(pack_path))
    logger.info("Saved graph pack: %s", pack_path)


def cypher_dicts(kg: KnowledgeGraph, query: str, params: dict | None = None) -> list[dict]:
    """Run a Cypher query and return results as a list of dicts.

    Column names like 'p.id' are normalized to 'id' by stripping the alias prefix.
    """
    result = kg.cypher(query, params=params)
    if len(result) == 0:
        return []
    df = result.to_df()
    df.columns = [c.rsplit(".", 1)[-1] if "." in c else c for c in df.columns]
    return df.to_dict(orient="records")


def get_or_404(kg: KnowledgeGraph, node_type: str, node_id: str) -> None:
    """Raise 404 if a node doesn't exist."""
    rows = cypher_dicts(
        kg, f"MATCH (n:{node_type} {{id: $id}}) RETURN n.id", params={"id": node_id}
    )
    if not rows:
        raise HTTPException(404, f"{node_type} '{node_id}' not found")
