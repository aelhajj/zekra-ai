/**
 * LLM factory — creates a MediaPipe LlmInference instance.
 *
 * Same pattern as backend/llm/factory.py but for MediaPipe only.
 * No LangChain — we wrap the MediaPipe API directly.
 */

import { FilesetResolver, LlmInference } from "@mediapipe/tasks-genai"
import { config } from "../config"
import { logger } from "../logger"

/** Create and initialize the MediaPipe LLM inference engine. */
export async function createModel(): Promise<LlmInference> {
  logger.info(`Loading model from ${config.modelPath}...`)

  const genai = await FilesetResolver.forGenAiTasks(config.mediapipeWasmPath)

  const model = await LlmInference.createFromOptions(genai, {
    baseOptions: { modelAssetPath: config.modelPath },
    maxTokens: config.maxTokens,
    topK: 40,
    temperature: 0.7,
    randomSeed: 42,
  })

  logger.info("Model loaded successfully")
  return model
}
