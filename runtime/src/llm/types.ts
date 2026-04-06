/**
 * LLM types — message format, tool definitions, tool call parsing.
 *
 * No LangChain. Lightweight types that map to Gemma 4's native
 * function calling format.
 */

import type { z } from "zod"

// --- Messages ---

export type Role = "system" | "user" | "assistant" | "tool"

export interface Message {
  role: Role
  content: string
}

// --- Tool definitions ---

export interface ToolDef {
  /** Tool name — must match what the model outputs in function calls. */
  name: string
  /** Description shown to the model so it knows when to use this tool. */
  description: string
  /** Zod schema for parameter validation. */
  schema: z.ZodType
  /** Execute the tool and return a human-readable string result. */
  execute: (args: Record<string, unknown>) => Promise<string>
}

// --- Tool call (parsed from model output) ---

export interface ToolCall {
  name: string
  args: Record<string, unknown>
}
