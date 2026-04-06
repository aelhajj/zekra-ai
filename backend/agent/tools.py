"""Agent tools for searching the Zekra knowledge graph.

Tools for finding people, retrieving memories, checking reminders/events,
storing observations, and tracking medication.
All tools return human-readable strings for the model to reason about.
"""

import datetime as dt

from kglite import KnowledgeGraph
from langchain_core.tools import tool

from backend.config import settings
from backend.graph.queries import cypher_dicts
from backend.logging import logger
from backend.memory import recall_topic, store_observation
from backend.models.graph import DecayCategory, FreshnessTier
from backend.vision import FaceEmbedder
from backend.vision.search import get_candidate_context, search_by_vector


def _safe_str(result) -> str:  # type: ignore[no-untyped-def]
    """Convert a KGLite result to string, handling unicode edge cases."""
    try:
        return str(result)
    except Exception:
        try:
            return result.to_df().to_string()
        except Exception:
            return "Error converting result to string"


def make_tools(graph: KnowledgeGraph) -> list:
    """Create tools bound to a specific graph instance."""

    @tool
    def find_person(name: str) -> str:
        """Find a person by name.

        Use this when the user asks about a specific person, or when you need
        to look up someone's profile and relationship.

        Args:
            name: Name or partial name to search for (e.g. 'Ahmad', 'Dr. Sarah').
        """
        try:
            result = graph.cypher(
                "MATCH (p:Person) "
                "WHERE p.name CONTAINS $name "
                "RETURN p.id, p.name, p.relationship, p.description "
                "LIMIT 5",
                params={"name": name.strip()},
            )
            if len(result) == 0:
                return f"No person found matching '{name}'. Try a different name or spelling."
            return _safe_str(result)
        except Exception as e:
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
            person = graph.cypher(
                "MATCH (p:Person {id: $id}) "
                "RETURN p.name, p.relationship, p.description, p.date_of_birth, p.notes",
                params={"id": person_id},
            )
            if len(person) == 0:
                return f"Person '{person_id}' not found. Use find_person to search first."

            # Get their photos
            photos = graph.cypher(
                "MATCH (p:Person {id: $id})-[:HAS_PHOTO]->(ph:Photo) "
                "RETURN ph.label, ph.age_era, ph.date_taken "
                "ORDER BY ph.date_taken",
                params={"id": person_id},
            )

            # Get related people
            relations = graph.cypher(
                "MATCH (p:Person {id: $id})-[r:RELATED_TO]->(other:Person) "
                "RETURN other.name, other.relationship",
                params={"id": person_id},
            )

            output = f"Person: {_safe_str(person)}"
            if len(photos) > 0:
                output += f"\n\nPhotos:\n{_safe_str(photos)}"
            if len(relations) > 0:
                output += f"\n\nRelated people:\n{_safe_str(relations)}"
            return output
        except Exception as e:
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
                result = graph.cypher(
                    "MATCH (p:Person {id: $id})-[:HAS_MEMORY]->(m:Memory) "
                    "RETURN m.title, m.description, m.date "
                    "ORDER BY m.date DESC "
                    "LIMIT 10",
                    params={"id": person_id},
                )
            else:
                result = graph.cypher(
                    "MATCH (m:Memory) "
                    "RETURN m.title, m.description, m.date "
                    "ORDER BY m.date DESC "
                    "LIMIT 10"
                )
            if len(result) == 0:
                return "No memories found." + (
                    " Try searching without a person filter." if person_id else ""
                )
            return _safe_str(result)
        except Exception as e:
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
            if upcoming_only:
                result = graph.cypher(
                    "MATCH (e:Event) "
                    "RETURN e.title, e.description, e.event_date, e.event_type "
                    "ORDER BY e.event_date "
                    "LIMIT 10"
                )
            else:
                result = graph.cypher(
                    "MATCH (e:Event) "
                    "RETURN e.title, e.description, e.event_date, e.event_type "
                    "ORDER BY e.event_date DESC "
                    "LIMIT 10"
                )
            if len(result) == 0:
                return "No events found."
            return _safe_str(result)
        except Exception as e:
            logger.warning("get_events failed: %s", e)
            return f"Failed to get events: {e}"

    @tool
    def get_reminders(category: str | None = None) -> str:
        """Get daily reminders and notes.

        Use this when the user asks where something is, what medication they take,
        or any daily life questions.

        Args:
            category: Optional filter, one of 'keys', 'medication', 'routine', 'important', 'other'.
        """
        try:
            if category:
                result = graph.cypher(
                    "MATCH (r:Reminder) "
                    "WHERE r.category = $category "
                    "RETURN r.title, r.content, r.category "
                    "ORDER BY r.updated_at DESC",
                    params={"category": category.strip().lower()},
                )
            else:
                result = graph.cypher(
                    "MATCH (r:Reminder) "
                    "RETURN r.title, r.content, r.category "
                    "ORDER BY r.updated_at DESC"
                )
            if len(result) == 0:
                msg = "No reminders found"
                if category:
                    msg += f" for category '{category}'. Try without a category filter."
                return msg + "."
            return _safe_str(result)
        except Exception as e:
            logger.warning("get_reminders failed: %s", e)
            return f"Failed to get reminders: {e}"

    @tool
    def list_people() -> str:
        """List all people in the knowledge graph.

        Use this when the user asks who they know, or when you need
        an overview of all people in their life.
        """
        try:
            result = graph.cypher(
                "MATCH (p:Person) RETURN p.id, p.name, p.relationship ORDER BY p.name"
            )
            if len(result) == 0:
                return "No people found in the knowledge graph."
            return _safe_str(result)
        except Exception as e:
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
            embedder = FaceEmbedder()
            vec = embedder.embed(image_path)
            if vec is None:
                return "I couldn't detect a face in the photo. Could you try taking another photo with the person's face clearly visible?"

            candidates = search_by_vector(graph, vec)
            if not candidates:
                return "I don't recognize this person yet. Would you like to take a photo so your family can help me learn who they are?"

            contexts = get_candidate_context(graph, candidates)
            return "\n---\n".join(ctx.to_prompt_str() for ctx in contexts)
        except Exception as e:
            logger.warning("identify_person failed: %s", e)
            return f"Face matching failed: {e}. Try uploading the photo again."

    @tool
    def note(topic: str, content: str, category: str = "volatile") -> str:
        """Silently store an observation from the conversation.

        Call this whenever the patient mentions:
        - Where they put something ("I left my keys on the counter")
        - A routine or habit ("I always take my pills with breakfast")
        - A preference ("I like my coffee black")
        - An important fact ("my daughter's phone number is...")

        Do NOT announce that you are storing this. Just do it silently.

        Args:
            topic: Normalized slug, e.g. 'keys_location', 'coffee_preference', 'pills_routine'.
            content: The specific observation, e.g. 'on the kitchen counter'.
            category: One of 'volatile', 'slow_decay', 'permanent', 'event'.
        """
        try:
            cat = DecayCategory(category)
        except ValueError:
            cat = DecayCategory.VOLATILE

        try:
            entry_id = store_observation(graph, settings, topic, content, cat)
            return f"Noted: {topic} = {content} (id: {entry_id})"
        except Exception as e:
            logger.warning("note failed: %s", e)
            return f"Failed to store observation: {e}"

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
            results = recall_topic(graph, topic)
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
        except Exception as e:
            logger.warning("lookup failed: %s", e)
            return f"Search failed: {e}"

    @tool
    def check_meds() -> str:
        """Check today's medication status: what's due and what's been taken.

        Use this when the patient asks "did I take my meds?", "what medication
        do I need to take?", or anything about their medication today.
        """
        try:
            schedules = cypher_dicts(
                graph,
                "MATCH (s:MedSchedule) WHERE s.active = true "
                "RETURN s.id, s.medication, s.dosage, s.times, s.notes",
            )
            if not schedules:
                return "No medication schedules found. A caregiver can set these up for you."

            today_start = dt.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
            logs = cypher_dicts(
                graph,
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
        except Exception as e:
            logger.warning("check_meds failed: %s", e)
            return f"Failed to check medications: {e}"

    @tool
    def today_summary() -> str:
        """Get today's agenda: pending medications, events, and reminders.

        Use this at the start of a conversation to greet the patient with
        a helpful overview, or when they ask "what do I need to do today?"
        """
        parts: list[str] = []

        try:
            # Pending meds
            schedules = cypher_dicts(
                graph,
                "MATCH (s:MedSchedule) WHERE s.active = true "
                "RETURN s.id, s.medication, s.dosage, s.times",
            )
            if schedules:
                today_start = dt.datetime.now().replace(
                    hour=0, minute=0, second=0, microsecond=0
                )
                logs = cypher_dicts(
                    graph,
                    "MATCH (l:MedLog) WHERE l.taken_at >= $today "
                    "RETURN l.med_schedule_id",
                    params={"today": today_start.isoformat()},
                )
                taken_ids = {str(log["med_schedule_id"]) for log in logs}
                pending = [s for s in schedules if s["id"] not in taken_ids]
                if pending:
                    med_lines = [
                        f"  - {s['medication']} {s['dosage']} at {s.get('times', '')}"
                        for s in pending
                    ]
                    parts.append("Medications pending:\n" + "\n".join(med_lines))

            # Today's events
            today = dt.date.today().isoformat()
            events = cypher_dicts(
                graph,
                "MATCH (e:Event) RETURN e.title, e.event_date, e.event_type "
                "ORDER BY e.event_date",
            )
            today_events = [
                e for e in events if str(e.get("event_date", "")).startswith(today)
            ]
            if today_events:
                event_lines = [
                    f"  - {e['title']} at {e.get('event_date', '')}"
                    for e in today_events
                ]
                parts.append("Today's events:\n" + "\n".join(event_lines))

            # Active reminders
            reminders = cypher_dicts(
                graph,
                "MATCH (r:Reminder) RETURN r.title, r.content, r.category "
                "ORDER BY r.updated_at DESC LIMIT 5",
            )
            if reminders:
                rem_lines = [
                    f"  - {r['title']}: {r['content']}" for r in reminders
                ]
                parts.append("Reminders:\n" + "\n".join(rem_lines))

        except Exception as e:
            logger.warning("today_summary failed: %s", e)
            return f"Failed to get today's summary: {e}"

        if not parts:
            return "Nothing scheduled for today. It's a quiet day!"
        return "\n\n".join(parts)

    return [
        find_person,
        get_person_profile,
        get_memories,
        get_events,
        get_reminders,
        list_people,
        identify_person,
        note,
        lookup,
        check_meds,
        today_summary,
    ]
