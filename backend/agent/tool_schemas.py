"""Tool schemas for Gemma 4 function-calling fine-tuning.

Single source of truth for the patient-facing chat tool surface. Consumed by:

- Fine-tuning data generation: passed to `tokenizer.apply_chat_template(tools=...)`.
- Future native-flow runtime (server-side `apply_chat_template` + `processor.parse_response`).
- Mobile (Phase 11): same JSON, loaded by `flutter_gemma.createChat(tools: ...)`.

`identify_person` is intentionally absent — image-bearing messages bypass the
router (see `backend/CLAUDE.md` § Agent invariants), so the LLM never emits it.

Patient flow only. Caregiver actions (manage people, schedule reminders, edit
relationships) go through forms in the caregiver UI, not the chat agent.
"""

MAKE_NOTE: dict = {
    "type": "function",
    "function": {
        "name": "make_note",
        "description": (
            "Save an observation the patient just stated so it can be recalled "
            "in future conversations. Call whenever the patient mentions an "
            "object location, a daily routine, a preference, or a standing fact."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "topic": {
                    "type": "string",
                    "description": (
                        "Short slug for the subject of the note, e.g. 'keys', "
                        "'coffee_preference', 'morning_routine'."
                    ),
                },
                "content": {
                    "type": "string",
                    "description": (
                        "The specific observation in the patient's own words, "
                        "e.g. 'on the kitchen counter'."
                    ),
                },
            },
            "required": ["topic", "content"],
        },
    },
}

LOOKUP: dict = {
    "type": "function",
    "function": {
        "name": "lookup",
        "description": (
            "Search stored observations for a topic. Use when the patient asks "
            "where something is, what they usually do, or any question about "
            "their daily life and habits."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "topic": {
                    "type": "string",
                    "description": (
                        "Subject to look up, e.g. 'keys', 'wallet', "
                        "'morning routine'."
                    ),
                },
            },
            "required": ["topic"],
        },
    },
}

CHECK_MEDS: dict = {
    "type": "function",
    "function": {
        "name": "check_meds",
        "description": (
            "Check today's medication status: what is due and what has been "
            "taken. Use when the patient asks about their pills, medication, "
            "or whether they have already taken a dose today."
        ),
        "parameters": {
            "type": "object",
            "properties": {},
        },
    },
}

TODAY_SUMMARY: dict = {
    "type": "function",
    "function": {
        "name": "today_summary",
        "description": (
            "Get today's agenda: due reminders, scheduled events, and any "
            "overdue medication doses. Use when the patient asks what is "
            "happening today, what they need to do, or as the opening when "
            "they greet the assistant."
        ),
        "parameters": {
            "type": "object",
            "properties": {},
        },
    },
}

GET_MEMORIES: dict = {
    "type": "function",
    "function": {
        "name": "get_memories",
        "description": (
            "Retrieve shared memories about a person the patient named. Use "
            "when the patient says 'tell me about X' or wants to remember "
            "someone by name. Photo-driven recognition uses a separate flow."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "person_name": {
                    "type": "string",
                    "description": (
                        "The person's name as the patient said it. The "
                        "dispatcher will fuzzy-match this against the "
                        "knowledge graph."
                    ),
                },
            },
            "required": ["person_name"],
        },
    },
}

GET_HELP: dict = {
    "type": "function",
    "function": {
        "name": "get_help",
        "description": (
            "Surface the patient's primary caregiver contact information "
            "when they express distress, disorientation, feeling lost, "
            "fear, or explicitly ask for help. Use when the patient says "
            "they don't feel safe, want to reach someone, sound anxious, "
            "or signal they need human support — not for vague or calm "
            "uncertainty (use a plain reply for those)."
        ),
        "parameters": {
            "type": "object",
            "properties": {},
        },
    },
}

CREATE_REMINDER: dict = {
    "type": "function",
    "function": {
        "name": "create_reminder",
        "description": (
            "Schedule a reminder that will surface to the patient at a "
            "specific time. Use when the patient asks to be reminded of a "
            "task with a trigger time, e.g. 'remind me to water the plant at "
            "5pm', 'tell me to call my daughter tomorrow morning'. For "
            "descriptive observations without a trigger time, use make_note "
            "instead."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "title": {
                    "type": "string",
                    "description": (
                        "Short label for the reminder, e.g. 'water the plant', "
                        "'call Sarah'."
                    ),
                },
                "trigger_at": {
                    "type": "string",
                    "description": (
                        "When the reminder should fire, as the patient's "
                        "natural-language phrasing — e.g. '5pm', 'tomorrow "
                        "morning', 'in 2 hours', 'tonight', 'next Monday at "
                        "9'. Pass the patient's words through verbatim; the "
                        "dispatcher parses it deterministically. Do NOT "
                        "convert to ISO 8601."
                    ),
                },
            },
            "required": ["title", "trigger_at"],
        },
    },
}


TOOLS: list[dict] = [
    MAKE_NOTE,
    LOOKUP,
    CHECK_MEDS,
    TODAY_SUMMARY,
    GET_MEMORIES,
    GET_HELP,
    CREATE_REMINDER,
]
