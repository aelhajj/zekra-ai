/**
 * Agent state — simple type, no LangGraph dependency.
 *
 * Same concept as backend/agent/state.py but plain TypeScript.
 */

import type { Message } from "../llm/types"

export interface AgentState {
  messages: Message[]
  country: string
}
