/**
 * Retry helpers for LLM calls — same as backend/llm/retry.py.
 *
 * Uses p-retry (tenacity equivalent): exponential backoff + jitter,
 * retries on transient JSON/network/validation errors.
 */

import pRetry, { AbortError } from "p-retry"
import { z } from "zod"
import { logger } from "../logger"

/** Determine if an error should trigger a retry. */
function isRetryable(error: unknown): boolean {
  // JSON parse failures (malformed LLM output)
  if (error instanceof SyntaxError) return true
  // Zod validation failures (structured output didn't match schema)
  if (error instanceof z.ZodError) return true
  // Network errors (Ollama connection lost, timeout)
  if (error instanceof TypeError && String(error.message).includes("fetch")) return true

  return false
}

/**
 * Retry wrapper — up to 3 attempts with exponential backoff + jitter.
 *
 * Same behavior as the Python @llm_retry decorator (tenacity).
 */
export async function withRetry<T>(fn: () => Promise<T>): Promise<T> {
  return pRetry(fn, {
    retries: 3,
    minTimeout: 2_000,
    maxTimeout: 30_000,
    randomize: true,
    onFailedAttempt: (error) => {
      if (!isRetryable(error)) {
        throw new AbortError(error.message)
      }
      logger.warn(
        `LLM call attempt ${error.attemptNumber}/3 failed: ${error.message}`,
      )
    },
  })
}
