"""Bulk loads Pydantic models into KGLite.

Thin bridge between our typed models and KGLite's DataFrame API.
"""

from collections.abc import Sequence

import pandas as pd
from kglite import KnowledgeGraph
from pydantic import BaseModel

from backend.graph.schema import NodeType, RelationType
from backend.logging import logger


def add_nodes(
    graph: KnowledgeGraph,
    nodes: Sequence[BaseModel],
    node_type: NodeType,
    drop_fields: list[str] | None = None,
    extra_columns: dict[str, str] | None = None,
) -> dict[str, int]:
    """Load a list of Pydantic models as graph nodes.

    Args:
        graph: KGLite graph instance.
        nodes: list of Pydantic model instances.
        node_type: schema NodeType defining the type name and title field.
        drop_fields: fields to exclude from node properties (e.g. foreign keys
                     that become relationships instead).
        extra_columns: constant columns to add (e.g. {"face": "face"} as an
                       embedding anchor for KGLite vector search).
    """
    if not nodes:
        return {}

    records = [n.model_dump() for n in nodes]
    df = pd.DataFrame(records)

    if drop_fields:
        df = df.drop(columns=drop_fields, errors="ignore")

    if extra_columns:
        for col, val in extra_columns.items():
            df[col] = val

    result = graph.add_nodes(
        df,
        node_type.name,
        "id",
        node_title_field=node_type.title_field,
        conflict_handling="skip",
    )
    logger.info("Loaded %d %s nodes", len(nodes), node_type.name)
    return result


def add_connections(
    graph: KnowledgeGraph,
    pairs: list[tuple[str, str]],
    rel_type: RelationType,
) -> dict[str, int]:
    """Create relationships from (source_id, target_id) pairs.

    Args:
        graph: KGLite graph instance.
        pairs: list of (source_id, target_id) tuples.
        rel_type: schema RelationType defining the relationship.
    """
    if not pairs:
        return {}

    df = pd.DataFrame(pairs, columns=["source", "target"])
    result = graph.add_connections(
        df, rel_type.name, rel_type.source, "source", rel_type.target, "target"
    )
    logger.info("Loaded %d %s connections", len(pairs), rel_type.name)
    return result
