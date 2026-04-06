/**
 * JSON salvage — extract JSON from malformed LLM output.
 *
 * Same as backend/llm/json_salvage.py. Handles:
 * - Clean JSON
 * - Markdown fenced blocks (```json ... ```)
 * - Unclosed fences (```json ... <EOF>)
 * - Truncated JSON (missing closing braces/brackets)
 */

import { logger } from "../logger"

const JSON_BLOCK_RE = /```(?:json)?\s*([\s\S]*?)```/
const JSON_BLOCK_OPEN_RE = /```(?:json)?\s*([\s\S]*)/

function salvageInner(raw: string): unknown {
  // Closed fence
  const closedMatch = raw.match(JSON_BLOCK_RE)
  if (closedMatch) {
    return JSON.parse(closedMatch[1].trim())
  }

  // Open fence (truncated)
  const openMatch = raw.match(JSON_BLOCK_OPEN_RE)
  let fragment = openMatch ? openMatch[1].trim() : null

  // No fence — find first {
  if (fragment === null) {
    const idx = raw.indexOf("{")
    fragment = idx !== -1 ? raw.slice(idx) : null
  }

  // Try repairing truncated JSON
  if (fragment) {
    for (const suffix of ["", "]}", "}", "]}"] as const) {
      try {
        return JSON.parse(fragment + suffix)
      } catch {
        continue
      }
    }
  }

  throw new SyntaxError("Cannot salvage JSON")
}

/**
 * Parse JSON from raw LLM output, handling fences and truncation.
 *
 * @throws SyntaxError if no valid JSON can be extracted.
 */
export function salvageJson(raw: string): unknown {
  raw = raw.trim()
  if (!raw) {
    throw new SyntaxError("Empty response")
  }

  try {
    return JSON.parse(raw)
  } catch {
    try {
      return salvageInner(raw)
    } catch {
      logger.warn(`LLM returned non-JSON: ${raw.slice(0, 200)}`)
      throw new SyntaxError("Cannot salvage JSON from LLM output")
    }
  }
}
