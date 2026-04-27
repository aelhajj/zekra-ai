# Zekra Domain Model — Naming Guide

This doc is the canonical reference for the five user-facing concepts Zekra stores about a patient's life. If you're ever unsure whether something is a `Memory`, a `Note`, or a `Reminder`, start here.

> For the architectural rationale behind these names, see [decisions.md](decisions.md) (entry: *Naming: Memory vs Note vs Reminder vs Event vs MedSchedule*).

## The five concepts at a glance

| Model | Question it answers | Lifecycle | Origin | Proactive? |
|---|---|---|---|---|
| **Memory** | *"Who is this person, and what did we share?"* | Long-term, rarely changes | Caregiver authored | No — retrieved when identifying people |
| **Note** | *"Where did I put my keys?"* (in case the patient asks) | Decays (volatile → slow → permanent) | Agent-observed (`note` tool) or patient/caregiver-authored | **No — reactive only** |
| **Reminder** | *"What should I do, and when?"* | Trigger-based, has a "done" state | Patient or caregiver | **Yes — surfaces at trigger time** |
| **Event** | *"What's on my calendar?"* | Dated, attended | Caregiver authored | Yes — surfaces before it happens |
| **MedSchedule / MedLog** | *"What medications do I take, and did I take them?"* | Recurring prescription + per-dose log | Caregiver authored | Yes — surfaces at each dose time |

## The two axes

Every operational concept falls on two axes:

1. **Reactive vs proactive**
   - *Reactive*: stored in case it's asked for later. The patient or agent queries it.
   - *Proactive*: the system surfaces it at the right moment without being asked.

2. **Nostalgic vs operational**
   - *Nostalgic*: about the past, tied to people, emotionally meaningful. (Memory)
   - *Operational*: about daily life, tasks, health. (Note, Reminder, Event, MedSchedule)

## Disambiguation by example

| The user says... | It's a... | Why |
|---|---|---|
| "Our wedding day in 1985" | **Memory** | Past, tied to a person, nostalgic |
| "Ahmad's graduation, he was so proud" | **Memory** | Past, tied to a person, nostalgic |
| "My keys are on the kitchen counter" | **Note** | Current-state info, stored *in case* the patient asks later |
| "I usually keep my wallet in the bedside drawer" | **Note** | Standing fact, stored for reactive lookup |
| "Pay rent by the 1st" | **Reminder** | A todo with a deadline; needs proactive surfacing |
| "Call Sarah back tomorrow" | **Reminder** | A todo with a trigger |
| "Doctor's appointment Tuesday at 3pm" | **Event** | A dated thing to attend |
| "Ahmad's birthday is May 20" | **Event** | A dated thing |
| "Donepezil 10mg twice daily" | **MedSchedule** | Medication prescription (structured dose/time data) |
| "I took my morning Donepezil at 8:05" | **MedLog** | Confirmation that a scheduled dose was completed |

### Edge cases

- **"I put my keys on the counter — remind me before I leave at 5pm."**
  Two entities: a **Note** (`keys_location: on the counter`) for lookup, and a **Reminder** (`content: check keys before leaving, trigger: today 17:00`) for the proactive surface. Same content, two purposes.
- **"Pay the electric bill on the 15th."**
  A **Reminder** with `trigger_at: 15th`, not an Event. You're *doing* something, not *attending* something.
- **"My daughter Sara visits every Friday."**
  Depends on intent. If the caregiver wants the agent to surface "Sara is visiting today" on Fridays, it's a recurring **Reminder** or **Event**. If it's contextual info ("Sara is my Friday visitor"), it's a **Note** attached to Sara.

## Proactive surfacing is unified via `Reminder`

Reminder is not just a "generic todo" type — it is also the **surfacing abstraction** that unifies the proactive layer. Events and MedSchedules are *structured domain entities* that hang off a Reminder via a relationship edge:

```
(Reminder)-[:FOR_EVENT]->(Event)         # "Remind me about my Tuesday 3pm appt"
(Reminder)-[:FOR_MEDICATION]->(MedSchedule)  # "Take Donepezil at 8am"
(Reminder with no outgoing edge)              # Freeform todo like "pay rent"
```

### Why this pattern?

- **One query answers "what's due today?"** — iterate over `Reminder` nodes with `trigger_at` in range, optionally joining to the linked domain entity for structured display (medication name, appointment location).
- **Domain entities keep their structure** — `MedSchedule` still has `medication` / `dosage` / `times` / `active`, `Event` still has `event_date` / `event_type`. Reminder doesn't absorb their fields.
- **Logs stay where they belong** — `MedLog` tracks *dose adherence* on `MedSchedule`, not reminder acknowledgment. A patient may tap "done" on a reminder but miss the actual dose, or take a dose without tapping. Adherence and acknowledgment are different signals.
- **New proactive entities are free** — future additions (e.g., hydration cues, exercise prompts) just add a new `(Reminder)-[:FOR_X]->(X)` edge pattern.

### Mental model

Think iOS:
- **Calendar** = Event
- **Reminders** = Reminder (proactive todos)
- **Notes** = Note (reactive lookup)
- **Health** = MedSchedule / MedLog
- **Photos + shared albums** = Memory
- **Notifications** = Reminder (the surfacing layer, tying it all together)

## What this replaces

This model supersedes two confusing names from Phase 3:

- **`MemoryEntry` → `Note`.** The old name collided with `Memory` (souvenir). `MemoryEntry` always meant "ephemeral observation stored for reactive lookup" — `Note` says that directly.
- **`Reminder` (old, caregiver-set categorical)** → `Reminder` (new, trigger-based with optional edge to Event/MedSchedule). Same name, clearer role: it's the proactive surfacing layer, not a parallel short-term notes bucket.

## Patient identity vs people in the patient's life

Zekra distinguishes the **patient themselves** from **people in the patient's life**:

- **`PatientProfileEntity`** ([flutter/lib/models/entities.dart](../flutter/lib/models/entities.dart)) — singleton row holding the patient's own identity: `name`, `preferredName`, `dateOfBirth`, `description`, `homeAddress`, `emergencyContactName/Phone/Relationship`. Captured by the caregiver during first-launch onboarding. Read by patient-mode greeting ("Hello, Mom"), home-orientation ("you're at home, 12 Oak Lane"), the emergency-call surface (Phase 7), and the caregiver-mode "Hand back to {preferredName}" exit.
- **`PersonEntity`** — one row per *other* person (family, doctors, neighbours). Linked to `MemoryEntity`, `EventEntity`, `ReminderEntity`, `FaceDetectionEntity`. This is the knowledge graph of who's in the patient's life.

Don't conflate them. The patient is not a `PersonEntity`. Their face isn't enrolled for recognition (they don't need to recognize themselves). Their relationships, photos, and memories live on `PersonEntity` rows that point *to* the people the patient might forget.

## Implementation notes

- All five node types live in `backend/models/graph.py` as Pydantic models.
- Kuzu schema: one node table per concrete type; two new edge types (`FOR_EVENT`, `FOR_MEDICATION`).
- Agent tools:
  - `note` writes a `Note` (`origin="agent"`, decays).
  - `lookup` retrieves `Note` and (optionally) `Memory`.
  - `today_summary` queries `Reminder` + optional joins — single source of truth for "what's due."
  - `check_meds` queries `Reminder -[:FOR_MEDICATION]-> MedSchedule` + cross-references `MedLog` for adherence.
- REST API (Phase 7): separate CRUD for `Memory`, `Note`, `Reminder`, `Event` — MedSchedule/MedLog endpoints already exist.
