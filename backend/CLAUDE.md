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

Structured-output router over ReAct. Rationale: [docs/decisions.md § 2026-04-12 Router-over-ReAct](../docs/decisions.md). Gemma 4 E2B is unreliable at free-form tool-calling; every compound decision ("classify + pick tool + extract args + converse") gets split into narrow steps a 2B handles well.

### Flow
```
router ──answer OR hop_count ≥ MAX──▶ reply ──▶ validate ──safe──▶ END
  │                                      ▲           │
  │                                      └─flagged (retries<MAX)
  └──▶ dispatch ──▶ sanitize ──▶ router (loop)
```

### Components
- **Router** — [agent/router.py](agent/router.py). Pydantic discriminated union (one model per action); invoked via `LLMClient.chat_structured`. Prompt at [agent/prompts/router.jinja2](agent/prompts/router.jinja2).
- **Dispatcher** — `make_tool_map(store)` in [agent/tools.py](agent/tools.py) returns `{action_name: @tool callable}`. Dispatch node in [agent/graph.py](agent/graph.py) invokes the matching callable with router-provided args.
- **Reply node** — single `reply` node at [agent/prompts/reply.jinja2](agent/prompts/reply.jinja2); per-tool guidance (note acknowledgment, identify confidence tiers, etc.) lives inside the prompt so compound turns compose. No tools bound at reply time.
- **Validate node** — `validate_node` at module scope in [agent/graph.py](agent/graph.py). On flagged output, strips the flagged AIMessage, appends a feedback `HumanMessage` (tagged `additional_kwargs={"validation_feedback": True}`), bumps `validate_retries`, and loops back to `reply`. On safe output or cap hit, cleans up all feedback messages via `RemoveMessage` so conversation history stays clean for follow-up turns.
- **Safety layers** — system prompt in the reply template; `sanitize_tool_result` on every tool observation ([agent/validation.py](agent/validation.py)); `validate_response` on every final reply with retry-on-flag (banned phrases, clinical safety).

### Invariants — do not break
- **The reply model is never tool-bound.** New tools go into the router schema + `make_tool_map`, not `bind_tools`.
- **Router prompt stays under ~500 tokens.** Adding a new intent = one-line catalog entry + one few-shot at most. Prompt_eval on a 2B is ~300 tok/s; long prompts = high TTFT.
- **State is JSON-serializable.** `AgentState` is a TypedDict; `decision` is stored as `dict` and hydrated via `RouterDecision.model_validate(...)` at node boundaries.
- **Router loop is capped at `MAX_HOPS=3`.** `dispatch` increments `hop_count`; `route_from_router` forces a reply when the cap is hit.
- **Validate loop is capped at `MAX_VALIDATE_RETRIES=2`.** On cap hit, the sanitized (redacted) text is used as the floor so the patient never sees a banned phrase.
- **Image-bearing messages bypass the router** (once `ChatRequest` carries images) and dispatch `identify_person` directly. Schema already includes `IdentifyPerson` for this path.

### Gemma 4 knobs in [llm/factory.py](llm/factory.py)
- `reasoning=False` — Gemma 4's default is thinking-on, which adds a hidden `<think>` block of hundreds of tokens (~12s latency on M4). Maps to Ollama's `think: false` at the HTTP level. Must stay `False` for structured output.
- `num_ctx=4096` — patient conversations don't reach 4K. Smaller KV cache = faster on Apple Silicon.
- `temperature=0` — greedy decoding stabilizes router JSON.

### Streaming
`/chat/stream` buffers the full graph via `ainvoke` then chunk-yields the final `AIMessage`. Live token streaming from `reply` would leak banned phrases to the client before `validate` could catch them and retry, so the server waits until the graph exits before emitting anything. Trade: ~1–2s silent wait on a 2B before first token. Acceptable for patient-facing safety; chunk-size and tick are tunable in [api/v1/chat.py](api/v1/chat.py). `/chat` (non-streaming) was already `ainvoke`-based and safe by construction.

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
