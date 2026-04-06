"""Shared KGLite query and persistence helpers.

Wraps kg.cypher() with result normalization (prefix stripping, type narrowing).
Used by API routes, vision search, and pipelines.
"""

from kglite import KnowledgeGraph

from backend.config import Settings
from backend.logging import logger


def cypher_dicts(kg: KnowledgeGraph, query: str, params: dict | None = None) -> list[dict]:
    """Run a Cypher query and return results as a list of dicts.

    Handles KGLite's union return type (ResultView | DataFrame | str)
    and normalizes column names by stripping alias prefixes (e.g. 'p.id' → 'id').
    """
    result = kg.cypher(query, params=params)
    if isinstance(result, str):
        return []
    if len(result) == 0:
        return []
    df = result.to_df()
    df.columns = [c.rsplit(".", 1)[-1] if "." in c else c for c in df.columns]
    return df.to_dict(orient="records")


def save_pack(kg: KnowledgeGraph, settings: Settings) -> None:
    """Persist the graph to disk after a mutation.

    Disables columnar storage before saving to work around a KGLite bug
    where add_nodes() after save() doesn't update columnar_total_rows,
    causing field loss on reload. See docs/kglite-issues.md.
    """
    pack_path = settings.packs_dir / "zekra.kgl"
    settings.packs_dir.mkdir(parents=True, exist_ok=True)
    kg.disable_columnar()
    kg.save(str(pack_path))
    logger.info("Saved graph pack: %s", pack_path)
