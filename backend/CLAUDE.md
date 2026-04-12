# Backend — Claude Instructions

These supplement the root `CLAUDE.md`. Read that first.

## API routes

- Versioned at directory level: `backend/api/v1/`
- Each resource gets its own `APIRouter` with tags: `router = APIRouter(tags=["chat"])`
- Routers composed in `backend/api/v1/__init__.py` under `/api/v1` prefix
- Health/utility routes mount directly on the app, not versioned

## Dependency injection

- All singletons in `backend/api/dependencies.py`, wrapped with `@lru_cache`
- Dependencies compose hierarchically: `get_store()` calls `get_db()`, `get_agent()` calls `get_store()` + `get_llm()`
- Routes use `Depends()`: `agent: CompiledStateGraph = Depends(get_agent)`
- Never instantiate shared objects (DB, LLM, embedder) inside route handlers

## Error handling

- Domain exceptions in `backend/errors.py`: `GraphError` → `NodeNotFoundError`, `DuplicateNodeError`, `QueryError`
- HTTP mapping in `backend/api/errors.py`: `NodeNotFoundError` → 404, `DuplicateNodeError` → 409
- Agent tools catch domain errors and return user-friendly strings
- API handlers let the global exception handler map to HTTP codes

## Imports

- Always absolute from package root: `from backend.graph.store import GraphStore`
- Never relative imports
- Explicit `__all__` or named imports in `__init__.py` — no wildcard re-exports

## Pipelines (LangGraph)

- State is `TypedDict` (JSON-serializable), not Pydantic
- Nodes hydrate dicts → domain objects on entry, dehydrate back before writing state
- `interrupt()` for human-in-the-loop checkpoints
- SqliteSaver for dev checkpointing, keyed by `thread_id`

## Agent

- ReAct pattern via LangGraph, tools defined as `@tool` decorators in `agent/tools.py`
- Tools are bound to a `GraphStore` instance (closure over dependency)
- Output validation layer in `agent/validation.py` — banned phrases, confidence tiers, safety checks
- System prompt in `agent/prompts.py` — "warm sharing" tone, never quiz the patient

## Tests

- `pytest` with fixtures in `tests/conftest.py`
- `store` fixture: fresh Kuzu DB in `tmp_path` with schema applied
- Tests grouped by class: `class TestValidateResponse`
- Descriptive names: `test_banned_phrase_flagged`, `test_case_insensitive`
- No mocks for graph — use real Kuzu instances via the `store` fixture

## GraphStore

- Typed Kuzu wrapper in `backend/graph/store.py`
- Pydantic-aware: accepts and returns domain models
- Methods: `create_node()`, `get_or_raise()`, `query()`, `vector_search()`
- Raises domain exceptions, never raw Kuzu errors
