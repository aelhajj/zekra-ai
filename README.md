# Zekra (ذكرة) — Memory Care for Alzheimer's

Zekra helps people with Alzheimer's recognize their loved ones and remember their daily life. Built with Gemma 4 multimodal + a Knowledge Graph of people through time.

**Kaggle Gemma 4 Good Hackathon** — Health & Sciences track.

## How it works

1. **Caregiver onboarding** — Family members upload photos of people at different ages, add relationships, shared memories, activities
2. **Patient interaction** — Upload/take a photo of someone → Gemma 4 vision matches the face → shows the person's profile, relationship, and shared memories
3. **Memory layer** — Daily notes (where are my keys?), medication reminders, doctor appointments
4. **Reminders** — Appointments tied to person profiles (shows the doctor's face + context)

## Stack

- **Gemma 4 E2B** — multimodal vision for face matching + conversational agent
- **KGLite** — embedded knowledge graph (people, photos, memories, events)
- **LangGraph** — agentic orchestration
- **FastAPI** — API layer
- **React + Vite + shadcn/ui** — frontend
- **Ollama** — local inference

## Quick start

```bash
uv sync
uv run uvicorn backend.api.app:app --reload
cd frontend && npm run dev
```
