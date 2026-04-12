# Zekra (ذكرة) — Memory Care for Alzheimer's

Zekra helps people with Alzheimer's recognize their loved ones and recall their daily life. A Knowledge Graph of people through time + Gemma 4 multimodal vision identifies faces across ages and retrieves shared memories in a warm, clinically safe way.

**Kaggle Gemma 4 Good Hackathon** — Health & Sciences track | Deadline: May 18, 2026

## How it works

1. **Caregiver onboarding** — Upload photos of people at different ages, add relationships, shared memories, medication schedules
2. **Photo ingestion** — LangGraph pipeline: detect faces → embed (ArcFace) → cluster → auto-assign known people → caregiver reviews unknowns
3. **Patient interaction** — Upload or take a photo of someone → face matching + KG context → Gemma 4 generates a warm narrative ("This is your daughter Sara...")
4. **Memory layer** — Topic-based observations from conversation (where are my keys?), frequency-weighted recall, freshness decay
5. **Medication tracking** — Caregiver sets schedules, patient/caregiver confirms doses, agent checks pending meds

## Stack

| Layer | Technology |
|-------|-----------|
| LLM | Gemma 4 E2B via Ollama (multimodal vision + agent) |
| Graph DB | Kuzu 0.11.3 (embedded, Cypher, native HNSW vector search) |
| Face detection | InsightFace SCRFD |
| Face embedding | InsightFace ArcFace MobileFaceNet (512-dim, ONNX) |
| Orchestration | LangGraph + LangChain |
| Backend | FastAPI, Python 3.13 |
| Frontend | React + Vite + TypeScript, Tailwind CSS v4 + shadcn/ui |
| Fine-tuning | Unsloth LoRA on Kaggle T4 (care dialogue + cross-age face verification) |

## Quick start

### Prerequisites

- Python 3.13, [uv](https://docs.astral.sh/uv/)
- Node.js 18+
- [Ollama](https://ollama.com/) — `brew install ollama` (macOS) or [download](https://ollama.com/download)

### Setup

```bash
# Install all dependencies (Python + Node)
make install

# Pull LLM models
ollama pull gemma4:e2b
ollama pull embeddinggemma

# Seed demo knowledge graph (requires FG-NET dataset in data/datasets/fgnet/)
uv run python scripts/seed_demo.py

# Run everything (Ollama + backend + frontend)
make dev
```

### Individual commands

```bash
make run              # Backend only
make dev-frontend     # Frontend only
make setup-db         # Initialize Kuzu + SQLite
make reset-db         # Wipe and recreate databases
make format           # Format code (ruff)
make check            # Lint + typecheck (Python + TypeScript)
make test             # Tests
```

## Project structure

```
backend/
├── config.py              # Settings, env vars
├── errors.py              # Domain exceptions
├── models/                # Pydantic domain models (Person, Photo, Memory, etc.)
├── graph/                 # Kuzu graph layer (store, schema)
├── vision/                # Face detection, embedding, search, clustering
├── pipelines/             # LangGraph pipelines (photo ingestion)
├── memory/                # Memory layer (decay, store, recall)
├── agent/                 # LangGraph agent (tools, state, prompts)
├── llm/                   # LLM utilities (checkpointer, context trimming)
└── api/                   # FastAPI app + routes

frontend/                  # React + Vite + TypeScript

notebooks/
├── care_dialogue_seed.ipynb       # Adapter 1 — filter + export seed data
├── care_dialogue_generate.ipynb   # Adapter 1 — synthetic generation + combine
├── face_recognition_dataset.ipynb # Adapter 2 — build pairs + export
└── face_recognition_finetune.ipynb# Adapter 2 — train on Colab

scripts/
├── seed_demo.py           # Seed demo KG from FG-NET
├── eval_faces.py          # Face matching evaluation
└── finetune/              # Dataset prep scripts
    ├── prepare_dialogue.py
    └── prepare_faces.py

docs/
├── decisions.md           # Architecture decision log
└── resources.md           # Datasets, papers, tools used
```

## Documentation

- [TODO.md](TODO.md) — roadmap and task tracking
- [docs/decisions.md](docs/decisions.md) — architecture decisions with reasoning
- [docs/resources.md](docs/resources.md) — all datasets, papers, and tools used
- [CLAUDE.md](CLAUDE.md) — coding conventions and project rules

## License

CC-BY 4.0
