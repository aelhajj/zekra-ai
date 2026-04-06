"""API error helpers."""

from fastapi import HTTPException
from kglite import KnowledgeGraph

from backend.graph.queries import cypher_dicts


def get_or_404(kg: KnowledgeGraph, node_type: str, node_id: str) -> None:
    """Raise 404 if a node doesn't exist."""
    rows = cypher_dicts(
        kg, f"MATCH (n:{node_type} {{id: $id}}) RETURN n.id", params={"id": node_id}
    )
    if not rows:
        raise HTTPException(404, f"{node_type} '{node_id}' not found")
