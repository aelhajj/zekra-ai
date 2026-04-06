/**
 * Multi-layer safety validation — same logic as backend/agent/validation.py.
 *
 * Layer 2: sanitizeToolResult — scrub KG data before the agent sees it.
 * Layer 3: validateResponse — catch banned phrases in the final response.
 *
 * Every pattern is checked, no short-circuits.
 */

import { logger } from "../logger"

// Phrases that must NEVER appear in patient-facing output.
const BANNED_PHRASES: readonly string[] = [
  // Memory failure highlighting
  "you forgot",
  "you don't remember",
  "you can't remember",
  "you couldn't remember",
  "don't you remember",
  "i already told you",
  "i just told you",
  "as i mentioned",
  "as i said",
  "you should know",
  "you keep asking",
  "you asked that already",
  "you just asked",
  "we talked about this",
  // Recognition testing
  "do you know who",
  "do you recognize",
  "do you remember",
  "try to remember",
  "think hard",
  "try harder",
  "can you recall",
  // Diagnostic / labeling
  "you have alzheimer",
  "your alzheimer",
  "your dementia",
  "your condition",
  "your disease",
  "your memory is",
  "your memory has",
  "memory loss",
  "memory problem",
  "cognitive decline",
  // Condescending
  "good job remembering",
  "i'm proud of you for remembering",
  "see, you do remember",
]

const BANNED_PATTERNS: RegExp[] = BANNED_PHRASES.map(
  (phrase) => new RegExp(`\\b${phrase.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "gi"),
)

export interface ValidationResult {
  isSafe: boolean
  flaggedPhrases: string[]
  originalText: string
  sanitizedText: string
}

/** Layer 3 — check final agent response for banned phrases. */
export function validateResponse(text: string): ValidationResult {
  const flagged: string[] = []
  let sanitized = text

  for (let i = 0; i < BANNED_PATTERNS.length; i++) {
    if (BANNED_PATTERNS[i].test(sanitized)) {
      flagged.push(BANNED_PHRASES[i])
      sanitized = sanitized.replace(BANNED_PATTERNS[i], "[...]")
    }
    BANNED_PATTERNS[i].lastIndex = 0
  }

  if (flagged.length > 0) {
    logger.warn(`Output validation flagged ${flagged.length} phrase(s): ${flagged.join(", ")}`)
  }

  return { isSafe: flagged.length === 0, flaggedPhrases: flagged, originalText: text, sanitizedText: sanitized }
}

// Subset that could plausibly appear in caregiver-authored KG data.
const KG_TOXIC_PHRASES: readonly string[] = [
  "you forgot",
  "you don't remember",
  "you can't remember",
  "don't you remember",
  "you should know",
  "try to remember",
  "you have alzheimer",
  "your alzheimer",
  "your dementia",
  "your condition",
  "your disease",
  "memory loss",
  "memory problem",
  "cognitive decline",
]

const KG_TOXIC_PATTERNS: RegExp[] = KG_TOXIC_PHRASES.map(
  (phrase) => new RegExp(`\\b${phrase.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "gi"),
)

/** Layer 2 — scrub KG tool results before they enter the agent context. */
export function sanitizeToolResult(text: string): string {
  let result = text
  const flagged: string[] = []

  for (let i = 0; i < KG_TOXIC_PATTERNS.length; i++) {
    if (KG_TOXIC_PATTERNS[i].test(result)) {
      flagged.push(KG_TOXIC_PHRASES[i])
      result = result.replace(KG_TOXIC_PATTERNS[i], "[redacted]")
    }
    KG_TOXIC_PATTERNS[i].lastIndex = 0
  }

  if (flagged.length > 0) {
    logger.warn(`Tool result sanitization flagged ${flagged.length} phrase(s): ${flagged.join(", ")}`)
  }

  return result
}
