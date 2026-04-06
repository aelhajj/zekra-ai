/**
 * Agent tools — search operations over the knowledge graph.
 *
 * Same tools as backend/agent/tools.py. The model provides keywords/filters,
 * tools handle the Cypher. All tools return strings — on error, a message the
 * model can reason about and retry with different parameters.
 *
 * No LangChain dependency — tools are plain objects matching our ToolDef interface.
 */

import { z } from "zod"
import type { GraphDB } from "../graph/loader"
import type { ToolDef } from "../llm/types"
import { logger } from "../logger"

/** Normalize user input for safe Cypher interpolation. */
function sanitize(text: string): string {
  return text.trim().replace(/^['"]|['"]$/g, "").replace(/"/g, '\\"')
}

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
      name: "search_content",
      description:
        "Search for information by keywords. Use when the user asks a question and you need to find relevant pages.",
      schema: z.object({
        query: z
          .string()
          .describe("Keywords to search for in page content"),
        category: z
          .string()
          .optional()
          .describe("Optional topic filter (e.g. 'healthcare', 'legal_aid')"),
      }),
      async execute(args) {
        try {
          const q = sanitize(args.query as string)
          const category = args.category
            ? sanitize(args.category as string).toLowerCase().replace(/[\s-]/g, "_")
            : null
          const cypher = category
            ? `MATCH (p:InfoPage) WHERE p.category = "${category}" AND p.content CONTAINS "${q}" RETURN p.title, p.id LIMIT 5`
            : `MATCH (p:InfoPage) WHERE p.content CONTAINS "${q}" RETURN p.title, p.id LIMIT 5`

          const result = await graph.query(cypher)
          if (result.length === 0) {
            return `No pages found matching '${args.query}'. Try different or shorter keywords, or omit the category filter.`
          }
          return formatRows(result.rows)
        } catch (e) {
          logger.warn(`search_content failed: ${e}`)
          return `Search failed: ${e}. Try different keywords or omit the category filter.`
        }
      },
    },

    {
      name: "get_page",
      description:
        "Get the full content of a specific page. Use after search_content returns results.",
      schema: z.object({
        page_id: z.string().describe("The page ID from search results"),
      }),
      async execute(args) {
        try {
          const id = sanitize(args.page_id as string)
          const result = await graph.query(
            `MATCH (p:InfoPage {id: "${id}"}) RETURN p.title, p.content, p.url`,
          )
          if (result.length === 0) {
            return `Page '${args.page_id}' not found. Use search_content to find valid page IDs first.`
          }
          const row = result.rows[0]
          const content = String(row["p.content"] ?? "").slice(0, 3000)
          return `Title: ${row["p.title"]}\nURL: ${row["p.url"]}\n\n${content}`
        } catch (e) {
          logger.warn(`get_page failed: ${e}`)
          return `Failed to retrieve page: ${e}. Use search_content to find valid page IDs.`
        }
      },
    },

    {
      name: "list_topics",
      description:
        "List all available topics. Use when the user asks what you can help with.",
      schema: z.object({}),
      async execute() {
        try {
          const result = await graph.query(
            "MATCH (t:Topic) RETURN t.id, t.name ORDER BY t.name",
          )
          return formatRows(result.rows)
        } catch (e) {
          logger.warn(`list_topics failed: ${e}`)
          return `Failed to list topics: ${e}`
        }
      },
    },

    {
      name: "get_topic_pages",
      description:
        "Get all pages for a topic. Use for broad topics like 'healthcare' or 'education'.",
      schema: z.object({
        topic_id: z
          .string()
          .describe("The topic ID (e.g. 'healthcare', 'legal_aid')"),
      }),
      async execute(args) {
        try {
          const id = sanitize(args.topic_id as string)
            .toLowerCase()
            .replace(/[\s-]/g, "_")
          const result = await graph.query(
            `MATCH (t:Topic {id: "${id}"})-[:HAS_PAGE]->(p:InfoPage) RETURN p.title, p.id`,
          )
          if (result.length === 0) {
            return `No pages found for topic '${args.topic_id}'. Use list_topics to see available topics.`
          }
          return formatRows(result.rows)
        } catch (e) {
          logger.warn(`get_topic_pages failed: ${e}`)
          return `Failed to get topic pages: ${e}. Use list_topics to see available topics.`
        }
      },
    },

    {
      name: "find_organizations",
      description:
        "Find organizations and their contact info. Use when the user needs contact numbers or asks about services.",
      schema: z.object({
        org_type: z
          .string()
          .optional()
          .describe("Optional filter (e.g. 'un_agency', 'healthcare', 'emergency')"),
      }),
      async execute(args) {
        try {
          const orgType = args.org_type
            ? sanitize(args.org_type as string).toLowerCase().replace(/[\s-]/g, "_")
            : null
          const cypher = orgType
            ? `MATCH (o:Organization) WHERE o.type = "${orgType}" OPTIONAL MATCH (o)-[:HAS_CONTACT]->(c:ContactPoint) RETURN o.name, o.type, o.description, c.type AS contact_type, c.value AS contact_value`
            : `MATCH (o:Organization) OPTIONAL MATCH (o)-[:HAS_CONTACT]->(c:ContactPoint) RETURN o.name, o.type, o.description, c.type AS contact_type, c.value AS contact_value`

          return formatRows((await graph.query(cypher)).rows)
        } catch (e) {
          logger.warn(`find_organizations failed: ${e}`)
          return `Failed to find organizations: ${e}`
        }
      },
    },
  ]
}
