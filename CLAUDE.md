# Project: Zekra (ذكرة) — Alzheimer's Memory Care App

Alzheimer's care app using a Knowledge Graph of people through time + Gemma 4 multimodal vision. Patients upload a photo of someone they don't recognize → the KG + Gemma 4 identifies the person and retrieves shared memories to jog their memory. Built for the Kaggle Gemma 4 Good Hackathon (Health & Sciences track).

## Quick Reference

- **Roadmap:** see TODO.md
- **Competition:** Kaggle Gemma 4 Good Hackathon, deadline May 18 2026
- **Local LLM prerequisite:** `ollama serve` must be running, with `ollama pull gemma4:e2b` and `ollama pull embeddinggemma`
- **Seed demo KG:** `uv run python scripts/seed_demo.py` (requires FG-NET dataset in `data/datasets/fgnet/`)
- **Run backend:** `uv run uvicorn backend.api.app:app --reload`
- **Run frontend:** `cd frontend && npm run dev`
- **Run tests:** `uv run pytest tests/ -v`

## Backend Conventions

- Python 3.13, uv for deps, pyproject.toml for config
- `pydantic-settings` BaseSettings for config (`backend/config.py`)
- Pydantic BaseModel for domain models and API schemas
- Factory pattern for components that have multiple backends
- Type annotations on all public functions, return types always specified
- `backend/` is the Python package root
- `__init__.py` should export only what's needed — explicit `__all__` or named imports, no wildcard re-exports
- Clean, Pythonic code — readability over cleverness
- Use the global logger from `backend.logging` — don't create per-file loggers
- Rule of 3 : if you have to write it 3x, make it a function

### Key packages
- **kuzu** (0.11.3) — embedded graph DB, Cypher, native HNSW vector search, auto-persistence
- **langgraph + langchain** — agentic orchestration, tool definitions
- **langchain-ollama** — Ollama integration for LLM + embeddings
- **fastapi** — API layer
- **pillow** — image handling for photo uploads

### Structure
```
backend/
├── config.py              # Settings, env vars
├── errors.py              # Domain exceptions (GraphError, NodeNotFoundError, etc.)
├── models/                # Pydantic domain models (Person, Photo, Memory, etc.)
├── data/                  # Graph builder pipeline
│   └── graph_builder.py   # Person/photo/memory data → Kuzu graph
├── graph/                 # Graph layer
│   ├── store.py           # GraphStore — typed Kuzu wrapper, Pydantic-aware
│   └── schema.py          # DDL derived from Pydantic models
├── memory/                # Memory layer (Phase 3)
│   ├── decay.py           # Passive freshness tiers
│   ├── store.py           # store_observation()
│   └── recall.py          # recall_topic() with frequency-weighted ranking
├── agent/                 # LangGraph agent (tools, state, prompts)
├── vision/                # Gemma 4 multimodal face matching
└── api/                   # FastAPI app + routes
```

### Two user roles
- **Patient** — simplified interface, uploads/takes photo → sees person profile + memories
- **Caregiver/Family** — manages KG: adds people, uploads photos, records memories, sets reminders

## Frontend Conventions

- Separate `frontend/` directory at project root
- React + Vite + TypeScript
- Tailwind CSS v4 + shadcn/ui + Radix
- lucide-react for icons
- Large, accessible UI for elderly users

## Progress Tracking

- **Keep `TODO.md` up to date** — check off items as they're completed, add new items as they emerge

## Documentation

- **Always update `docs/` when making decisions or using new resources**
- `docs/decisions.md` — log every architecture/tech decision with reasoning
- `docs/resources.md` — log every URL, paper, tool, or data source used
- These feed directly into the Kaggle writeup — keep them current

## Data

- Photos stored in `data/photos/{person_id}/` (gitignored)
- Person/memory/event data stored in `data/profiles/` as JSONL (gitignored)
- Built .kgl packs in `packs/` (gitignored)
