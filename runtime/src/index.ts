/**
 * @gemma4good/runtime — offline-first agent runtime.
 *
 * Google stack: MediaPipe (Gemma 4 via WebGPU) + Kuzu-WASM (Cypher in browser).
 * No LangChain, no LangGraph. Vanilla agent loop with Gemma 4's native function calling.
 *
 * Runs in any browser with WebGPU: Chrome (Android 12+), Safari (iOS 26+).
 */

export { createAgent } from "./agent"
export type { Agent } from "./agent"
export { LLMClient } from "./llm"
export { loadGraph } from "./graph"
export { config } from "./config"
