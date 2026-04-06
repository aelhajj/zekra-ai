# TODO — Zekra

## Phase 1: Core Infrastructure (current)
- [x] Project setup — pyproject.toml, directory structure, deps
- [ ] Rewrite graph schema for Zekra domain (Person, Photo, Memory, Event, Reminder)
- [ ] Rewrite domain models
- [ ] Rewrite agent tools (find person, get memories, manage reminders)
- [ ] Create system prompt for Zekra agent
- [ ] Build graph builder for person profiles
- [ ] Create vision module (Gemma 4 multimodal face matching)
- [ ] Update API routes (photo upload, person CRUD, memory CRUD)
- [ ] Update frontend for Zekra UI

## Phase 2: Face Matching & Memory Retrieval
- [ ] Implement photo upload + storage pipeline
- [ ] Implement Gemma 4 vision face comparison
- [ ] Build person profile retrieval flow (photo → person → memories)
- [ ] Implement memory timeline (shared activities, events across time)

## Phase 3: Memory Layer & Reminders
- [ ] Implement daily notes (keys, medication, etc.)
- [ ] Implement appointment reminders tied to person profiles
- [ ] Implement caregiver portal (add people, upload photos, manage memories)

## Phase 4: Polish & Submission
- [ ] Fine-tune Gemma 4 on Alzheimer's care data (Unsloth)
- [ ] Record 3-min demo video
- [ ] Write Kaggle writeup (max 1,500 words)
- [ ] Deploy live demo
- [ ] Submit before May 18, 2026
