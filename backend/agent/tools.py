"""Agent tools for searching the Zekra knowledge graph.

Tools for finding people, retrieving memories, checking reminders/events.
All tools return human-readable strings for the model to reason about.
"""

from kglite import KnowledgeGraph
from langchain_core.tools import tool

from backend.logging import logger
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

    return [
        find_person,
        get_person_profile,
        get_memories,
        get_events,
        get_reminders,
        list_people,
        identify_person,
    ]
