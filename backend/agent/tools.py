"""Agent tools for the Zekra patient-facing chat surface.

Mirrors the seven-tool schema in `backend/agent/tool_schemas.py`. The Python
backend is reference-only (the demo path is Flutter — see TODO.md), but the
tool_schemas module is the source of truth shared with fine-tune data
generation, so this module follows it.

`identify_person` is intentionally absent — image-bearing turns bypass the
router (see backend/CLAUDE.md § Agent invariants).
"""

import datetime as dt

import dateparser
from langchain_core.tools import BaseTool, tool

from backend.errors import GraphError
from backend.graph.store import GraphStore
from backend.logging import logger
from backend.memory import create_note, recall_topic
from backend.memory.reminders import list_due_reminders
from backend.models.graph import DecayCategory, FreshnessTier, NoteCreate


def _format_reminder(reminder) -> str:  # type: ignore[no-untyped-def]
    """Render a ReminderRead into a single human-readable line."""
    when = reminder.trigger_at.strftime("%H:%M") if reminder.trigger_at else "anytime"
    if reminder.med_schedule_id:
        suffix = f" (medication: {reminder.med_schedule_id})"
    elif reminder.event_id:
        suffix = f" (event: {reminder.event_id})"
    else:
        suffix = ""
    body = f" — {reminder.content}" if reminder.content else ""
    return f"{when}: {reminder.title}{body}{suffix}"


def _past_due_times(times: list[str], now: dt.datetime) -> list[str]:
    """Return the scheduled times today whose clock time is at or before `now`."""
    past: list[str] = []
    for t_str in times:
        try:
            hour_str, minute_str = t_str.split(":", 1)
            scheduled = now.replace(
                hour=int(hour_str), minute=int(minute_str), second=0, microsecond=0
            )
        except (ValueError, AttributeError):
            continue
        if scheduled <= now:
            past.append(t_str)
    return past


def _parse_times(raw: object) -> list[str]:
    """Decode a MedSchedule.times value (Kuzu stores list[str] as a JSON string)."""
    import json

    if isinstance(raw, list):
        return [str(t) for t in raw]
    if isinstance(raw, str) and raw:
        try:
            parsed = json.loads(raw)
        except (json.JSONDecodeError, TypeError):
            return [raw]
        return [str(t) for t in parsed] if isinstance(parsed, list) else [str(parsed)]
    return []


class HelpProtocolState:
    """Per-conversation cursor for the `get_help` 3-step protocol.

    Step 0 — *presence* — acknowledge the feeling, no solution.
    Step 1 — *reflect* — mirror what's happening, ask one open question.
    Step 2 — *caregiver* — surface the caregiver phone verbatim.

    Reset between conversations so a returning patient gets the gentle ramp
    again rather than landing on step 2 cold. The Flutter agent owns its own
    `HelpProtocolState`; this class exists for parity with fine-tune data
    generation and reference-backend dispatch.
    """

    def __init__(self) -> None:
        self._step = 0

    @property
    def next_step(self) -> int:
        return self._step

    def advance(self) -> int:
        current = self._step
        if self._step < 2:
            self._step += 1
        return current

    def reset(self) -> None:
        self._step = 0


def make_tool_map(
    store: GraphStore,
    *,
    help_state: HelpProtocolState | None = None,
    caregiver_phone: str = "",
) -> dict[str, BaseTool]:
    """Create tools bound to a GraphStore plus optional help-protocol state.

    Returns a dict keyed by tool name for O(1) dispatch lookup from the router.
    """
    _help_state = help_state or HelpProtocolState()

    @tool
    def make_note(topic: str, content: str, category: str = "volatile") -> str:
        """Save an observation the patient just stated.

        Args:
            topic: Normalized slug, e.g. 'keys_location', 'coffee_preference'.
            content: The specific observation, e.g. 'on the kitchen counter'.
            category: Optional decay hint. Usually leave as default 'volatile'.
        """
        try:
            cat = DecayCategory(category)
        except ValueError:
            cat = DecayCategory.VOLATILE

        try:
            note = create_note(
                store,
                NoteCreate(topic=topic, content=content, category=cat),
            )
            return f"Noted: {note.topic} = {note.content} (id: {note.id})"
        except GraphError as e:
            logger.warning("make_note failed: %s", e)
            return f"Failed to store note: {e}"

    @tool
    def lookup(topic: str) -> str:
        """Search stored observations for a topic.

        Returns the most recent observation plus frequency-ranked alternatives
        (e.g. "keys: counter (12x, last 2hr ago), table (8x, last 3 days ago)").

        Args:
            topic: What to search for, e.g. 'keys', 'wallet', 'glasses'.
        """
        try:
            results = recall_topic(store, topic)
            if not results:
                return f"No observations found for '{topic}'. I don't have that information yet."

            lines = []
            for r in results:
                freshness_label = {
                    FreshnessTier.FRESH: "",
                    FreshnessTier.HEDGE: " [not recent — hedge]",
                    FreshnessTier.STALE: " [stale — low confidence]",
                }[r.freshness]

                tag = "CURRENT" if r.is_current else f"alternative ({r.count}x)"
                lines.append(
                    f"- {r.content} [{tag}, last: {r.last_observed:%Y-%m-%d %H:%M}]{freshness_label}"
                )

            return f"Observations for '{topic}':\n" + "\n".join(lines)
        except GraphError as e:
            logger.warning("lookup failed: %s", e)
            return f"Search failed: {e}"

    @tool
    def check_meds() -> str:
        """Check today's medication status: what's due and what's been taken."""
        try:
            schedules = store.query(
                "MATCH (s:MedSchedule) WHERE s.active = true "
                "RETURN s.id, s.medication, s.dosage, s.times, s.notes",
            )
            if not schedules:
                return "No medication schedules found. A caregiver can set these up for you."

            today_start = dt.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
            logs = store.query(
                "MATCH (l:MedLog) WHERE l.taken_at >= $today "
                "RETURN l.med_schedule_id, l.taken_at, l.confirmed_by",
                params={"today": today_start.isoformat()},
            )
            taken_ids = {str(log["med_schedule_id"]) for log in logs}

            lines = []
            for sched in schedules:
                med = f"{sched['medication']} {sched['dosage']}"
                times = sched.get("times", "")
                status = "TAKEN" if sched["id"] in taken_ids else "PENDING"
                lines.append(f"- {med} at {times} — {status}")

            return "Today's medications:\n" + "\n".join(lines)
        except GraphError as e:
            logger.warning("check_meds failed: %s", e)
            return f"Failed to check medications: {e}"

    @tool
    def today_summary() -> str:
        """Get today's agenda: due reminders + overdue medication doses.

        Use at the start of a conversation to greet the patient with a helpful
        overview, or when they ask "what do I need to do today?"
        """
        parts: list[str] = []

        try:
            end_of_day = dt.datetime.now().replace(hour=23, minute=59, second=59, microsecond=0)
            due = list_due_reminders(store, before=end_of_day)
            if due:
                parts.append("Due today:\n" + "\n".join(f"  - {_format_reminder(r)}" for r in due))

            now = dt.datetime.now()
            today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
            schedules = store.query(
                "MATCH (s:MedSchedule) WHERE s.active = true "
                "RETURN s.id, s.medication, s.dosage, s.times",
            )
            if schedules:
                logs = store.query(
                    "MATCH (l:MedLog) WHERE l.taken_at >= $today RETURN l.med_schedule_id",
                    params={"today": today_start.isoformat()},
                )
                logged_count: dict[str, int] = {}
                for log in logs:
                    sid = str(log["med_schedule_id"])
                    logged_count[sid] = logged_count.get(sid, 0) + 1

                overdue_lines: list[str] = []
                for sched in schedules:
                    times = _parse_times(sched.get("times"))
                    past_due = _past_due_times(times, now)
                    outstanding = len(past_due) - logged_count.get(str(sched["id"]), 0)
                    if outstanding <= 0:
                        continue
                    missing_from = past_due[-outstanding]
                    overdue_lines.append(
                        f"  - {sched['medication']} {sched['dosage']} "
                        f"(scheduled {missing_from})"
                    )
                if overdue_lines:
                    parts.append("Overdue medication doses:\n" + "\n".join(overdue_lines))

        except GraphError as e:
            logger.warning("today_summary failed: %s", e)
            return f"Failed to get today's summary: {e}"

        if not parts:
            return "Nothing scheduled for today. It's a quiet day!"
        return "\n\n".join(parts)

    @tool
    def get_memories(person_name: str) -> str:
        """Retrieve shared memories about a person the patient named.

        The dispatcher fuzzy-matches `person_name` against the knowledge graph;
        on miss it falls back to per-token CONTAINS so nicknames echoed by the
        model still surface a candidate the reply layer can hedge on.

        Args:
            person_name: The person's name as the patient said it.
        """
        if not person_name.strip():
            return "I need a name to look up memories for. Tell me who you mean."

        try:
            candidates = _resolve_person(store, person_name)
            if not candidates:
                return f"I don't have anyone named '{person_name}' in your circle yet."
            if len(candidates) > 1:
                names = ", ".join(p["name"] for p in candidates[:3])
                return f"Multiple people match '{person_name}': {names}. Ask which one."

            person = candidates[0]
            memories = store.query(
                "MATCH (p:Person {id: $id})-[:HAS_MEMORY]->(m:Memory) "
                "RETURN m.title, m.description, m.date "
                "ORDER BY m.date DESC LIMIT 10",
                params={"id": person["id"]},
            )
            if not memories:
                return f"No shared memories saved for {person['name']} yet."
            lines = []
            for i, m in enumerate(memories, 1):
                parts_ = [f"title={m['title']}", f"description={m['description']}"]
                if m.get("date"):
                    parts_.append(f"date={m['date']}")
                lines.append(f"{i}. " + ", ".join(parts_))
            return (
                f"Memories with {person['name']} ({person['relationship']}):\n"
                + "\n".join(lines)
            )
        except GraphError as e:
            logger.warning("get_memories failed: %s", e)
            return f"Failed to get memories: {e}"

    @tool
    def get_help() -> str:
        """Surface the caregiver contact when the patient signals distress.

        Walks the 3-step protocol (presence → reflect → caregiver). The reply
        layer reads the STEP marker and shapes its prose accordingly.
        """
        step = _help_state.advance()
        if step == 0:
            return (
                "STEP=presence\nGuidance: stay with the patient. Acknowledge the "
                "feeling in one warm sentence — no solution, no caregiver mention yet."
            )
        if step == 1:
            return (
                "STEP=reflect\nGuidance: reflect back what you sense ('you sound "
                "worried'). Ask one gentle, open question to keep them talking — "
                "still no caregiver yet."
            )
        phone = caregiver_phone or "no caregiver phone saved yet"
        return (
            f"STEP=caregiver\nCaregiver phone: {phone}\nGuidance: surface the "
            "phone verbatim — read it slowly, offer to call together."
        )

    @tool
    def create_reminder(title: str, trigger_at: str) -> str:
        """Schedule a reminder at a natural-language time.

        `trigger_at` is the patient's own phrasing ('5pm', 'tomorrow morning',
        'in 2 hours'). The dispatcher parses it via dateparser; the LLM should
        not convert to ISO 8601.

        Args:
            title: Short label, e.g. 'water the plant'.
            trigger_at: Natural-language time phrase.
        """
        if not title.strip():
            return "I need a short title to set a reminder. What should it be about?"
        if not trigger_at.strip():
            return "I need a time too — say when, like 'at 5pm' or 'tomorrow morning'."

        parsed = dateparser.parse(
            trigger_at,
            settings={"PREFER_DATES_FROM": "future", "RELATIVE_BASE": dt.datetime.now()},
        )
        if parsed is None:
            return (
                f"I couldn't read '{trigger_at}' as a time. Try 'at 5pm' or 'tomorrow morning'."
            )

        try:
            store.create_node(
                "Reminder",
                {
                    "id": f"r_{int(dt.datetime.now().timestamp() * 1000)}",
                    "title": title,
                    "content": "",
                    "trigger_at": parsed.isoformat(),
                    "category": "todo",
                    "done": False,
                },
            )
            return (
                f"Reminder set: {title} at {parsed.isoformat(timespec='minutes')}"
            )
        except GraphError as e:
            logger.warning("create_reminder failed: %s", e)
            return f"Failed to create reminder: {e}"

    return {
        "make_note": make_note,
        "lookup": lookup,
        "check_meds": check_meds,
        "today_summary": today_summary,
        "get_memories": get_memories,
        "get_help": get_help,
        "create_reminder": create_reminder,
    }


def _resolve_person(store: GraphStore, person_name: str) -> list[dict]:
    """Fuzzy person lookup: CONTAINS pass, then per-token fallback."""
    rows = store.query(
        "MATCH (p:Person) WHERE p.name CONTAINS $name "
        "RETURN p.id, p.name, p.relationship LIMIT 5",
        params={"name": person_name.strip()},
    )
    if rows:
        return [_clean_person_row(r) for r in rows]

    tokens = {t for t in person_name.lower().split() if len(t) >= 3}
    if not tokens:
        return []
    hits: dict[str, dict] = {}
    for tok in tokens:
        for r in store.query(
            "MATCH (p:Person) WHERE p.name CONTAINS $name "
            "RETURN p.id, p.name, p.relationship LIMIT 5",
            params={"name": tok},
        ):
            cleaned = _clean_person_row(r)
            hits[cleaned["id"]] = cleaned
    return list(hits.values())


def _clean_person_row(row: dict) -> dict:
    """Strip the `p.` prefix from Kuzu column names."""
    return {k.rsplit(".", 1)[-1]: v for k, v in row.items()}
