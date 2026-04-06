/**
 * Kuzu-WASM database — initialisation and schema application.
 *
 * Keeps raw Kuzu setup separate from data-loading so each layer
 * has a single responsibility.
 */

import kuzu_wasm from "@kuzu/kuzu-wasm"
import { logger } from "../logger"
import { SCHEMA_DDL } from "./schema"

export interface QueryResult {
  rows: Record<string, unknown>[]
  length: number
}

export interface GraphDB {
  query: (cypher: string, params?: Record<string, unknown>) => Promise<QueryResult>
  /** Raw Kuzu FS handle — used by the loader to write CSV files. */
  fs: { writeFile: (path: string, data: string) => void }
  close: () => Promise<void>
}

/**
 * Initialise a fresh in-memory Kuzu-WASM database and apply the Zekra schema.
 *
 * @returns A GraphDB ready for data ingestion or querying.
 */
export async function createDB(): Promise<GraphDB> {
  const kuzu = await kuzu_wasm()
  const db = await kuzu.Database()
  const conn = await kuzu.Connection(db)

  for (const ddl of SCHEMA_DDL) {
    await conn.execute(ddl)
  }
  logger.info("Graph schema created")

  return {
    async query(cypher: string, params?: Record<string, unknown>): Promise<QueryResult> {
      const result = await conn.execute(cypher, params ?? {})
      const rows = await result.getAll()
      return { rows, length: rows.length }
    },
    fs: kuzu.FS,
    async close() {
      conn.close()
      db.close()
    },
  }
}
