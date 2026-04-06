/**
 * Graph loader — fetches pack CSVs and loads them into a Kuzu-WASM database.
 *
 * Replaces backend/graph/loader.py for the browser runtime.
 *
 * Data flow: Python build step exports CSVs from the KGLite pack →
 * PWA fetches them → Kuzu-WASM imports them into an in-memory graph.
 */

import { logger } from "../logger"
import { CSV_FILES } from "./schema"
import { createDB } from "./db"
import type { GraphDB } from "./db"

export type { GraphDB }

/**
 * Load a Zekra family pack into an in-memory Kuzu-WASM database.
 *
 * @param packsUrl - Base URL where pack CSVs live (e.g. "/packs/family").
 * @returns GraphDB handle for running parameterized Cypher queries.
 */
export async function loadGraph(packsUrl: string): Promise<GraphDB> {
  logger.info(`Loading graph from ${packsUrl}`)

  const graph = await createDB()

  for (const { table, file } of CSV_FILES) {
    try {
      const response = await fetch(`${packsUrl}/${file}`)
      if (!response.ok) {
        logger.warn(`No CSV for ${table} (${response.status}), skipping`)
        continue
      }
      const csv = await response.text()
      graph.fs.writeFile(`/${file}`, csv)
      await graph.query(`COPY ${table} FROM '/${file}' (header=true)`)
      logger.info(`Loaded ${table}`)
    } catch (e) {
      logger.warn(`Failed to load ${table}: ${e}`)
    }
  }

  logger.info("Graph loaded")
  return graph
}
