/**
 * Agent tools — search operations over the Zekra knowledge graph.
 *
 * Same tools as backend/agent/tools.py. All queries use $params — no string
 * interpolation. All tools return strings; on error, a message the model can
 * reason about and retry with different parameters.
 *
 * No LangChain — tools are plain objects matching our ToolDef interface.
 */

import { z } from "zod"
import type { GraphDB } from "../graph/loader"
import type { ToolDef } from "../llm/types"
import { logger } from "../logger"
import { sanitizeToolResult } from "./validation"

/** Format query result rows into a readable string. */
function formatRows(rows: Record<string, unknown>[]): string {
  return rows
    .map((row) =>
      Object.entries(row)
        .map(([k, v]) => `${k}: ${v}`)
        .join(", "),
    )
    .join("\n")
}

export function makeTools(graph: GraphDB): ToolDef[] {
  return [
    {
      name: "find_person",
      description:
        "Find a person by name. Use when the patient asks about a specific person or you need to look up someone's profile.",
      schema: z.object({
        name: z.string().describe("Name or partial name to search for (e.g. 'Ahmad', 'Dr. Sarah')."),
      }),
      async execute(args) {
        try {
          const result = await graph.query(
            "MATCH (p:Person) WHERE p.name CONTAINS $name " +
            "RETURN p.id, p.name, p.relationship, p.description LIMIT 5",
            { name: String(args.name).trim() },
          )
          if (result.length === 0) {
            return `No person found matching '${args.name}'. Try a different name or spelling.`
          }
          return sanitizeToolResult(formatRows(result.rows))
        } catch (e) {
          logger.warn(`find_person failed: ${e}`)
          return `Search failed: ${e}. Try a different name.`
        }
      },
    },

    {
      name: "get_person_profile",
      description:
        "Get the full profile of a person including their photos and relationships. Use after find_person.",
      schema: z.object({
        person_id: z.string().describe("The person's ID from search results."),
      }),
      async execute(args) {
        try {
          const id = String(args.person_id)
          const person = await graph.query(
            "MATCH (p:Person {id: $id}) RETURN p.name, p.relationship, p.description, p.date_of_birth, p.notes",
            { id },
          )
          if (person.length === 0) {
            return `Person '${id}' not found. Use find_person to search first.`
          }

          const photos = await graph.query(
            "MATCH (p:Person {id: $id})-[:HAS_PHOTO]->(ph:Photo) " +
            "RETURN ph.label, ph.age_era, ph.date_taken ORDER BY ph.date_taken",
            { id },
          )

          const relations = await graph.query(
            "MATCH (p:Person {id: $id})-[r:RELATED_TO]->(other:Person) " +
            "RETURN other.name, other.relationship",
            { id },
          )

          let output = `Person: ${formatRows(person.rows)}`
          if (photos.length > 0) output += `\n\nPhotos:\n${formatRows(photos.rows)}`
          if (relations.length > 0) output += `\n\nRelated people:\n${formatRows(relations.rows)}`
          return sanitizeToolResult(output)
        } catch (e) {
          logger.warn(`get_person_profile failed: ${e}`)
          return `Failed to get profile: ${e}`
        }
      },
    },

    {
      name: "get_memories",
      description:
        "Get shared memories, optionally filtered by a person. Use when the patient asks about shared experiences.",
      schema: z.object({
        person_id: z.string().optional().describe("Optional person ID to filter memories. Omit for all memories."),
      }),
      async execute(args) {
        try {
          const result = args.person_id
            ? await graph.query(
                "MATCH (p:Person {id: $id})-[:HAS_MEMORY]->(m:Memory) " +
                "RETURN m.title, m.description, m.date ORDER BY m.date DESC LIMIT 10",
                { id: String(args.person_id) },
              )
            : await graph.query(
                "MATCH (m:Memory) RETURN m.title, m.description, m.date " +
                "ORDER BY m.date DESC LIMIT 10",
              )

          if (result.length === 0) {
            return "No memories found." + (args.person_id ? " Try searching without a person filter." : "")
          }
          return sanitizeToolResult(formatRows(result.rows))
        } catch (e) {
          logger.warn(`get_memories failed: ${e}`)
          return `Failed to get memories: ${e}`
        }
      },
    },

    {
      name: "get_events",
      description:
        "Get scheduled events (appointments, birthdays, etc.). Use when the patient asks about upcoming plans.",
      schema: z.object({
        upcoming_only: z.boolean().default(true).describe("If true, return only future events."),
      }),
      async execute(args) {
        try {
          const result = args.upcoming_only
            ? await graph.query(
                "MATCH (e:Event) RETURN e.title, e.description, e.event_date, e.event_type " +
                "ORDER BY e.event_date LIMIT 10",
              )
            : await graph.query(
                "MATCH (e:Event) RETURN e.title, e.description, e.event_date, e.event_type " +
                "ORDER BY e.event_date DESC LIMIT 10",
              )

          if (result.length === 0) return "No events found."
          return sanitizeToolResult(formatRows(result.rows))
        } catch (e) {
          logger.warn(`get_events failed: ${e}`)
          return `Failed to get events: ${e}`
        }
      },
    },

    {
      name: "get_reminders",
      description:
        "Get daily reminders and notes. Use when the patient asks where something is, what medication they take, or daily life questions.",
      schema: z.object({
        category: z
          .string()
          .optional()
          .describe("Optional filter: 'keys', 'medication', 'routine', 'important', 'other'."),
      }),
      async execute(args) {
        try {
          const result = args.category
            ? await graph.query(
                "MATCH (r:Reminder) WHERE r.category = $category " +
                "RETURN r.title, r.content, r.category ORDER BY r.updated_at DESC",
                { category: String(args.category).trim().toLowerCase() },
              )
            : await graph.query(
                "MATCH (r:Reminder) RETURN r.title, r.content, r.category ORDER BY r.updated_at DESC",
              )

          if (result.length === 0) {
            return `No reminders found${args.category ? ` for category '${args.category}'. Try without a category filter` : ""}.`
          }
          return sanitizeToolResult(formatRows(result.rows))
        } catch (e) {
          logger.warn(`get_reminders failed: ${e}`)
          return `Failed to get reminders: ${e}`
        }
      },
    },

    {
      name: "list_people",
      description:
        "List all people in the knowledge graph. Use when the patient asks who they know or you need an overview.",
      schema: z.object({}),
      async execute() {
        try {
          const result = await graph.query(
            "MATCH (p:Person) RETURN p.id, p.name, p.relationship ORDER BY p.name",
          )
          if (result.length === 0) return "No people found in the knowledge graph."
          return sanitizeToolResult(formatRows(result.rows))
        } catch (e) {
          logger.warn(`list_people failed: ${e}`)
          return `Failed to list people: ${e}`
        }
      },
    },
  ]
}
