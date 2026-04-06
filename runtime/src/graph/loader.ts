/**
 * Graph loader — loads a country pack into Kuzu-WASM.
 *
 * Replaces backend/graph/loader.py for the browser runtime.
 * Kuzu-WASM gives us real Cypher queries in the browser —
 * multi-hop traversals, relationship filtering, the works.
 *
 * Data flow: Python build step exports CSVs → PWA fetches them →
 * Kuzu-WASM imports them into an in-memory graph.
 */

import kuzu_wasm from "@kuzu/kuzu-wasm"
import { logger } from "../logger"

export interface GraphDB {
  query: (cypher: string) => Promise<QueryResult>
  close: () => Promise<void>
}

export interface QueryResult {
  rows: Record<string, unknown>[]
  length: number
}

/** Cypher DDL for creating the graph schema in Kuzu. */
const SCHEMA_DDL = [
  // Node tables
  `CREATE NODE TABLE Country(id STRING, name STRING, code STRING, PRIMARY KEY (id))`,
  `CREATE NODE TABLE Topic(id STRING, name STRING, country_id STRING, PRIMARY KEY (id))`,
  `CREATE NODE TABLE InfoPage(id STRING, title STRING, category STRING, content STRING, url STRING, source STRING, language STRING, topic_id STRING, parent_id STRING, PRIMARY KEY (id))`,
  `CREATE NODE TABLE Organization(id STRING, name STRING, type STRING, country_id STRING, description STRING, website STRING, phone STRING, email STRING, address STRING, PRIMARY KEY (id))`,
  `CREATE NODE TABLE ContactPoint(id STRING, type STRING, value STRING, org_id STRING, PRIMARY KEY (id))`,
  `CREATE NODE TABLE Service(id STRING, name STRING, type STRING, org_id STRING, description STRING, eligibility STRING, PRIMARY KEY (id))`,
  // Relationship tables
  `CREATE REL TABLE HAS_TOPIC(FROM Country TO Topic)`,
  `CREATE REL TABLE HAS_PAGE(FROM Topic TO InfoPage)`,
  `CREATE REL TABLE CHILD_OF(FROM InfoPage TO InfoPage)`,
  `CREATE REL TABLE HAS_ORG(FROM Country TO Organization)`,
  `CREATE REL TABLE HAS_CONTACT(FROM Organization TO ContactPoint)`,
  `CREATE REL TABLE PROVIDES(FROM Organization TO Service)`,
  `CREATE REL TABLE MENTIONS_ORG(FROM InfoPage TO Organization)`,
]

/**
 * Load a country pack into an in-memory Kuzu-WASM database.
 *
 * @param packsUrl - Base URL where country pack CSVs live (e.g. "/packs/lebanon").
 * @returns GraphDB handle for running Cypher queries.
 */
export async function loadGraph(packsUrl: string): Promise<GraphDB> {
  logger.info(`Loading graph from ${packsUrl}`)

  const kuzu = await kuzu_wasm()
  const db = await kuzu.Database()
  const conn = await kuzu.Connection(db)

  // Create schema
  for (const ddl of SCHEMA_DDL) {
    await conn.execute(ddl)
  }
  logger.info("Graph schema created")

  // Import CSV data for each node/relationship type
  const csvFiles = [
    { table: "Country", file: "countries.csv" },
    { table: "Topic", file: "topics.csv" },
    { table: "InfoPage", file: "info_pages.csv" },
    { table: "Organization", file: "organizations.csv" },
    { table: "ContactPoint", file: "contact_points.csv" },
    { table: "Service", file: "services.csv" },
    { table: "HAS_TOPIC", file: "has_topic.csv" },
    { table: "HAS_PAGE", file: "has_page.csv" },
    { table: "CHILD_OF", file: "child_of.csv" },
    { table: "HAS_ORG", file: "has_org.csv" },
    { table: "HAS_CONTACT", file: "has_contact.csv" },
    { table: "PROVIDES", file: "provides.csv" },
    { table: "MENTIONS_ORG", file: "mentions_org.csv" },
  ]

  for (const { table, file } of csvFiles) {
    try {
      const url = `${packsUrl}/${file}`
      // Fetch CSV and write to Kuzu's virtual filesystem
      const response = await fetch(url)
      if (!response.ok) {
        logger.warn(`No CSV for ${table} (${response.status}), skipping`)
        continue
      }
      const csv = await response.text()
      kuzu.FS.writeFile(`/${file}`, csv)
      await conn.execute(`COPY ${table} FROM '/${file}' (header=true)`)
      logger.info(`Loaded ${table} from ${file}`)
    } catch (e) {
      logger.warn(`Failed to load ${table}: ${e}`)
    }
  }

  logger.info("Graph loaded successfully")

  // Return a simple query interface
  return {
    async query(cypher: string): Promise<QueryResult> {
      const result = await conn.execute(cypher)
      const rows = await result.getAll()
      return { rows, length: rows.length }
    },
    async close() {
      conn.close()
      db.close()
    },
  }
}
