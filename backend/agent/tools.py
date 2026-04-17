"""Agent tools for searching the Zekra knowledge graph.

Tools for finding people, retrieving memories, checking reminders/events,
storing observations, and tracking medication.
All tools return human-readable strings for the model to reason about.
"""

import datetime as dt
import json

from langchain_core.tools import BaseTool, tool

from backend.errors import GraphError
from backend.graph.store import GraphStore
from backend.logging import logger
from backend.memory import create_note, recall_topic
from backend.memory.reminders import list_due_reminders
from backend.models.graph import DecayCategory, FreshnessTier, NoteCreate
from backend.vision import FaceEmbedder
from backend.vision.search import get_candidate_context, search_by_vector


def _format_rows(rows: list[dict]) -> str:
    """Render Kuzu query rows as a numbered list for LLM consumption.

    Strips the `node.` prefix from column names so the model sees
    `name=Ahmad` instead of `p.name=Ahmad`.
    """
    if not rows:
        return ""
    lines: list[str] = []
    for index, row in enumerate(rows, 1):
        fields = ", ".join(
            f"{key.rsplit('.', 1)[-1]}={value}"
            for key, value in row.items()
            if value is not None and value != ""
        )
        lines.append(f"{index}. {fields}" if fields else f"{index}. (empty row)")
    return "\n".join(lines)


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


def _parse_times(raw: object) -> list[str]:
    """Decode a MedSchedule.times value (Kuzu stores list[str] as a JSON string)."""
    if isinstance(raw, list):
        return [str(t) for t in raw]
    if isinstance(raw, str) and raw:
        try:
            parsed = json.loads(raw)
        except (json.JSONDecodeError, TypeError):
            return [raw]
        return [str(t) for t in parsed] if isinstance(parsed, list) else [str(parsed)]
    return []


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


def make_tool_map(
    store: GraphStore, embedder: FaceEmbedder | None = None
) -> dict[str, BaseTool]:
    """Create tools bound to a specific GraphStore and optional FaceEmbedder.

    Returns a dict keyed by tool name for O(1) dispatch lookup from the router.
    """

    @tool
    def find_person(name: str) -> str:
        """Find a person by name.

        Use this when the user asks about a specific person, or when you need
        to look up someone's profile and relationship.

        Args:
            name: Name or partial name to search for (e.g. 'Ahmad', 'Dr. Sarah').
        """
        try:
            rows = store.query(
                "MATCH (p:Person) "
                "WHERE p.name CONTAINS $name "
                "RETURN p.id, p.name, p.relationship, p.description "
                "LIMIT 5",
                params={"name": name.strip()},
            )
            if not rows:
                return f"No person found matching '{name}'. Try a different name or spelling."
            return _format_rows(rows)
        except GraphError as e:
            logger.warning("find_person failed: %s", e)
            return f"Search failed: {e}. Try a different name."

    @tool
    def get_person_profile(person_id: str) -> str:
        """Get the full profile of a person including their photos and relationship.

        Use this after find_person to get detailed info about someone.

        Args:
            person_id: The person's ID from search results.
        """
        try:
            person = store.query(
                "MATCH (p:Person {id: $id}) "
                "RETURN p.name, p.relationship, p.description, p.date_of_birth, p.notes",
                params={"id": person_id},
            )
            if not person:
                return f"Person '{person_id}' not found. Use find_person to search first."

            photos = store.query(
                "MATCH (fd:FaceDetection)-[:OF_PERSON]->(p:Person {id: $id}), "
                "(ph:Photo)-[:HAS_FACE]->(fd) "
                "RETURN DISTINCT ph.label, ph.date_taken "
                "ORDER BY ph.date_taken",
                params={"id": person_id},
            )

            relations = store.query(
                "MATCH (p:Person {id: $id})-[:RELATED_TO]->(other:Person) "
                "RETURN other.name, other.relationship",
                params={"id": person_id},
            )

            output = f"Person: {_format_rows(person)}"
            if photos:
                output += f"\n\nPhotos:\n{_format_rows(photos)}"
            if relations:
                output += f"\n\nRelated people:\n{_format_rows(relations)}"
            return output
        except GraphError as e:
            logger.warning("get_person_profile failed: %s", e)
            return f"Failed to get profile: {e}"

    @tool
    def get_memories(person_id: str | None = None) -> str:
        """Get shared memories, optionally filtered by a person.

        Use this when the user asks about shared experiences or past activities.

        Args:
            person_id: Optional person ID to filter memories by. Omit for all memories.
        """
        try:
            if person_id:
                rows = store.query(
                    "MATCH (p:Person {id: $id})-[:HAS_MEMORY]->(m:Memory) "
                    "RETURN m.title, m.description, m.date "
                    "ORDER BY m.date DESC "
                    "LIMIT 10",
                    params={"id": person_id},
                )
            else:
                rows = store.query(
                    "MATCH (m:Memory) "
                    "RETURN m.title, m.description, m.date "
                    "ORDER BY m.date DESC "
                    "LIMIT 10",
                )
            if not rows:
                return "No memories found." + (
                    " Try searching without a person filter." if person_id else ""
                )
            return _format_rows(rows)
        except GraphError as e:
            logger.warning("get_memories failed: %s", e)
            return f"Failed to get memories: {e}"

    @tool
    def get_events(upcoming_only: bool = True) -> str:
        """Get scheduled events (appointments, birthdays, etc.).

        Use this when the user asks about upcoming events, appointments,
        or what's happening today/this week.

        Args:
            upcoming_only: If true, only return future events. If false, return all.
        """
        try:
            rows = store.query(
                "MATCH (e:Event) "
                "RETURN e.title, e.description, e.event_date, e.event_type "
                "ORDER BY e.event_date "
                "LIMIT 10",
            )
            if not rows:
                return "No events found."
            return _format_rows(rows)
        except GraphError as e:
            logger.warning("get_events failed: %s", e)
            return f"Failed to get events: {e}"

    @tool
    def get_reminders(category: str | None = None) -> str:
        """Get reminders that are due within the next 24 hours.

        Use this when the patient asks what they need to do, or when you want to
        proactively surface tasks. Surfaces freeform todos as well as reminders
        linked to events or medications.

        Args:
            category: Optional free-form label filter (e.g. 'todo', 'routine', 'important').
        """
        try:
            cutoff = dt.datetime.now() + dt.timedelta(hours=24)
            due = list_due_reminders(store, before=cutoff, category=category)
            if not due:
                msg = "No reminders due"
                if category:
                    msg += f" for category '{category}'. Try without a category filter."
                return msg + "."
            lines = [_format_reminder(r) for r in due]
            return "Reminders due soon:\n" + "\n".join(lines)
        except GraphError as e:
            logger.warning("get_reminders failed: %s", e)
            return f"Failed to get reminders: {e}"

    @tool
    def list_people() -> str:
        """List all people in the knowledge graph.

        Use this when the user asks who they know, or when you need
        an overview of all people in their life.
        """
        try:
            rows = store.query(
                "MATCH (p:Person) RETURN p.id, p.name, p.relationship ORDER BY p.name",
            )
            if not rows:
                return "No people found in the knowledge graph."
            return _format_rows(rows)
        except GraphError as e:
            logger.warning("list_people failed: %s", e)
            return f"Failed to list people: {e}"

    @tool
    def identify_person(image_path: str) -> str:
        """Identify a person from a photo using face matching.

        Use this when the patient uploads or takes a photo of someone they don't
        recognize. Returns the top candidates with confidence scores and their
        shared memories with the patient.

        Args:
            image_path: Path to the uploaded photo file.
        """
        try:
            _embedder = embedder or FaceEmbedder()
            vec = _embedder.embed(image_path)
            if vec is None:
                return "I couldn't detect a face in the photo. Could you try taking another photo with the person's face clearly visible?"

            candidates = search_by_vector(store, vec)
            if not candidates:
                return "I don't recognize this person yet. Would you like to take a photo so your family can help me learn who they are?"

            contexts = get_candidate_context(store, candidates)
            return "\n---\n".join(ctx.to_prompt_str() for ctx in contexts)
        except (OSError, ValueError, RuntimeError) as e:
            logger.warning("identify_person failed: %s", e)
            return f"Face matching failed: {e}. Try uploading the photo again."

    @tool
    def make_note(topic: str, content: str, category: str = "volatile") -> str:
        """Save an observation the patient has just stated so it can be
        recalled in future conversations.

        This is the ONLY way to persist information the patient shares.
        Anything not saved via make_note is forgotten when the conversation
        ends. Call it whenever the patient says any of:

        - Where they put an object ("I left my keys on the counter")
        - A daily routine or habit ("I always take my pills with breakfast")
        - A preference ("I like my coffee black")
        - A fact worth remembering ("my daughter's number is 555-1234")

        Call this tool *in addition to* your normal conversational reply —
        the tool call and the reply are independent. The patient never sees
        the tool call; they only see your reply.

        Args:
            topic: Normalized slug, e.g. 'keys_location', 'coffee_preference', 'pills_routine'.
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
            logger.warning("note failed: %s", e)
            return f"Failed to store note: {e}"

    @tool
    def lookup(topic: str) -> str:
        """Search stored observations for a topic.

        Use this when the patient asks where something is, what they usually do,
        or any question about their daily life and habits.

        Returns the most recent observation plus frequency-ranked alternatives
        (e.g. "keys: counter (12x, last 2hr ago), table (8x, last 3 days ago)").

        Args:
            topic: What to search for, e.g. 'keys', 'wallet', 'glasses', 'routine'.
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
        """Check today's medication status: what's due and what's been taken.

        Use this when the patient asks "did I take my meds?", "what medication
        do I need to take?", or anything about their medication today.
        """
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
        """Get today's agenda from the unified Reminder surface.

        Use this at the start of a conversation to greet the patient with
        a helpful overview, or when they ask "what do I need to do today?"
        Also flags any pending medication doses missing from today's MedLog.
        """
        parts: list[str] = []

        try:
            end_of_day = dt.datetime.now().replace(hour=23, minute=59, second=59, microsecond=0)
            due = list_due_reminders(store, before=end_of_day)
            if due:
                parts.append("Due today:\n" + "\n".join(f"  - {_format_reminder(r)}" for r in due))

            # MedLog adherence cross-check — a dose can be "scheduled" without a
            # Reminder pointing at it, or a Reminder marked done without the pill
            # actually taken. MedLog is the ground truth for adherence. Surface
            # only doses whose scheduled time has already passed today but have
            # no matching MedLog yet; a 20:00 dose isn't overdue at 10:00.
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
                    # Doses are taken in order; flag the earliest still-missing time.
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

    return {
        "find_person": find_person,
        "get_person_profile": get_person_profile,
        "get_memories": get_memories,
        "get_events": get_events,
        "get_reminders": get_reminders,
        "list_people": list_people,
        "identify_person": identify_person,
        "make_note": make_note,
        "lookup": lookup,
        "check_meds": check_meds,
        "today_summary": today_summary,
    }
