"""GraphStore — single abstraction over Kuzu for all graph operations.

Wraps a Kuzu connection and provides typed Pydantic-aware methods
for node creation, relationships, and queries.
"""

import json
from collections.abc import Sequence
from typing import cast

import kuzu
from pydantic import BaseModel

from backend.errors import DuplicateNodeError, NodeNotFoundError, QueryError
from backend.logging import logger


class GraphStore:
    """Typed wrapper over a Kuzu connection."""

    def __init__(self, conn: kuzu.Connection) -> None:
        self.conn = conn

    # --- Low-level execution ---

    def _execute(self, cypher: str, params: dict | None = None) -> kuzu.QueryResult:
        """Execute a single Cypher statement and return the QueryResult.

        Classifies Kuzu's generic RuntimeError into domain exceptions.
        """
        try:
            raw = self.conn.execute(cypher, params or {})
        except RuntimeError as e:
            msg = str(e).lower()
            if "duplicated primary key" in msg:
                raise DuplicateNodeError("unknown", "") from e
            raise QueryError(cypher, e) from e
        if isinstance(raw, list):
            return cast(kuzu.QueryResult, raw[0])
        return cast(kuzu.QueryResult, raw)

    # --- Queries ---

    def query(self, cypher: str, params: dict | None = None) -> list[dict]:
        """Run a Cypher query and return results as a list of dicts.

        Column names are stripped of alias prefixes (e.g. 'p.id' → 'id').
        """
        result = self._execute(cypher, params)
        columns = result.get_column_names()
        clean_cols = [c.rsplit(".", 1)[-1] if "." in c else c for c in columns]

        rows: list[dict] = []
        while result.has_next():
            values = result.get_next()
            # Convert empty strings back to None (Kuzu stores NULL as "")
            row = {k: (None if v == "" else v) for k, v in zip(clean_cols, values)}
            rows.append(row)
        return rows

    def execute(self, cypher: str, params: dict | None = None) -> None:
        """Run a Cypher statement with no return value."""
        self._execute(cypher, params)

    # --- Node operations ---

    def _prepare(
        self,
        model: BaseModel,
        drop_fields: list[str] | None = None,
        extra: dict | None = None,
    ) -> dict:
        """Convert a Pydantic model to Kuzu-compatible params dict."""
        data = model.model_dump()
        if drop_fields:
            for f in drop_fields:
                data.pop(f, None)
        if extra:
            data.update(extra)

        for k, v in data.items():
            if v is None:
                data[k] = ""
            elif isinstance(v, list) and v and isinstance(v[0], str):
                data[k] = json.dumps(v)  # list[str] → JSON string (e.g. times)
            elif isinstance(v, (int, float, bool, str)):
                pass  # native Kuzu types
            elif isinstance(v, list):
                pass  # list[float] for embeddings — keep as-is
            elif hasattr(v, "isoformat"):
                data[k] = v.isoformat()  # datetime, date → ISO string
            else:
                data[k] = str(v)  # enum, etc.
        return data

    def create_node(
        self,
        table: str,
        model: BaseModel,
        drop_fields: list[str] | None = None,
        extra: dict | None = None,
    ) -> None:
        """Insert a single Pydantic model as a graph node.

        Raises:
            DuplicateNodeError: if a node with this ID already exists.
            QueryError: on any other Kuzu error.
        """
        data = self._prepare(model, drop_fields, extra)
        node_id = str(data.get("id", ""))
        props = ", ".join(f"{k}: ${k}" for k in data)
        try:
            self._execute(f"CREATE (n:{table} {{{props}}})", data)
        except DuplicateNodeError:
            raise DuplicateNodeError(table, node_id)

    def add_nodes(
        self,
        table: str,
        nodes: Sequence[BaseModel],
        drop_fields: list[str] | None = None,
        extra: dict | None = None,
    ) -> int:
        """Bulk insert Pydantic models as graph nodes. Skips duplicates.

        Returns:
            Number of nodes inserted.
        """
        if not nodes:
            return 0

        count = 0
        for node in nodes:
            try:
                self.create_node(table, node, drop_fields, extra)
                count += 1
            except DuplicateNodeError:
                continue

        logger.info("Loaded %d %s nodes", count, table)
        return count

    def get_or_raise(self, node_type: str, node_id: str) -> dict:
        """Fetch a node by type and ID, or raise NodeNotFoundError.

        Returns:
            The node as a dict.

        Raises:
            NodeNotFoundError: if the node does not exist.
        """
        rows = self.query(
            f"MATCH (n:{node_type} {{id: $id}}) RETURN n.id", params={"id": node_id}
        )
        if not rows:
            raise NodeNotFoundError(node_type, node_id)
        return rows[0]

    # --- Relationship operations ---

    def connect(
        self,
        rel_type: str,
        source_table: str,
        source_id: str,
        target_table: str,
        target_id: str,
    ) -> None:
        """Create a single relationship between two nodes."""
        self._execute(
            f"MATCH (a:{source_table} {{id: $src}}), (b:{target_table} {{id: $tgt}}) "
            f"CREATE (a)-[:{rel_type}]->(b)",
            {"src": source_id, "tgt": target_id},
        )

    def add_connections(
        self,
        rel_type: str,
        source_table: str,
        target_table: str,
        pairs: list[tuple[str, str]],
    ) -> int:
        """Bulk create relationships from (source_id, target_id) pairs.

        Returns:
            Number of connections created.
        """
        if not pairs:
            return 0

        count = 0
        for src, tgt in pairs:
            try:
                self.connect(rel_type, source_table, src, target_table, tgt)
                count += 1
            except QueryError:
                continue

        logger.info("Loaded %d %s connections", count, rel_type)
        return count

    # --- Utility ---

    def exists(self, node_type: str, node_id: str) -> bool:
        """Check if a node exists."""
        rows = self.query(
            f"MATCH (n:{node_type} {{id: $id}}) RETURN n.id", params={"id": node_id}
        )
        return len(rows) > 0
