"""Domain exceptions for the Zekra backend.

EAFP approach: raise specific exceptions, let callers decide how to handle.
API layer maps these to HTTP codes. Agent tools catch and return user-friendly strings.
"""


class GraphError(Exception):
    """Base exception for all graph operations."""


class NodeNotFoundError(GraphError):
    """A node with the given type and ID does not exist."""

    def __init__(self, node_type: str, node_id: str) -> None:
        self.node_type = node_type
        self.node_id = node_id
        super().__init__(f"{node_type} '{node_id}' not found")


class DuplicateNodeError(GraphError):
    """A node with this primary key already exists."""

    def __init__(self, node_type: str, node_id: str) -> None:
        self.node_type = node_type
        self.node_id = node_id
        super().__init__(f"{node_type} '{node_id}' already exists")


class QueryError(GraphError):
    """A Cypher query failed."""

    def __init__(self, query: str, cause: Exception) -> None:
        self.query = query
        self.cause = cause
        super().__init__(f"Query failed: {cause}")
