/**
 * Application settings — Zod-validated, loaded from environment.
 *
 * Same pattern as backend/config.py (pydantic-settings).
 * Works in both browser (import.meta.env) and Node (process.env).
 */

import { z } from "zod"

const configSchema = z.object({
  /** Path or URL to the Gemma 4 .task model file for MediaPipe. */
  modelPath: z.string().default("gemma-4-E2B-it-web.task"),

  /** Path or URL to the MediaPipe GenAI WASM files. */
  mediapipeWasmPath: z
    .string()
    .default("https://cdn.jsdelivr.net/npm/@mediapipe/tasks-genai@latest/wasm"),

  /** Max tokens for LLM generation. */
  maxTokens: z.number().default(1024),

  /** Active country pack. */
  activeCountry: z.string().default("lebanon"),

  /** Base URL where country pack CSVs are stored. */
  packsUrl: z.string().default("/packs"),
})

export type Config = z.infer<typeof configSchema>

/** Read env vars from whichever runtime we're in. */
function readEnv(key: string): string | undefined {
  // Browser (Vite) — access via globalThis to avoid TS import.meta.env errors
  try {
    const meta = (globalThis as Record<string, unknown>)["import.meta"] as
      | { env?: Record<string, string> }
      | undefined
    if (meta?.env) return meta.env[`VITE_${key}`]
  } catch {
    // not in browser
  }
  // Node
  if (typeof process !== "undefined" && process.env) {
    return process.env[key]
  }
  return undefined
}

export const config: Config = configSchema.parse({
  modelPath: readEnv("MODEL_PATH"),
  mediapipeWasmPath: readEnv("MEDIAPIPE_WASM_PATH"),
  maxTokens: readEnv("MAX_TOKENS") ? Number(readEnv("MAX_TOKENS")) : undefined,
  activeCountry: readEnv("ACTIVE_COUNTRY"),
  packsUrl: readEnv("PACKS_URL"),
})
