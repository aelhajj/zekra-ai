/**
 * LLM client — unified interface over MediaPipe LlmInference.
 *
 * Same pattern as backend/llm/client.py. Consumers only see LLMClient.
 * Handles prompt formatting, retries, structured output, and streaming.
 *
 * Usage:
 *   const client = await LLMClient.create()
 *   const response = await client.chat(messages)
 *   const data = await client.chatStructured(messages, myZodSchema)
 */

import type { LlmInference } from "@mediapipe/tasks-genai"
import type { z } from "zod"
import type { Message, ToolDef } from "./types"

import { logger } from "../logger"
import { createModel } from "./factory"
import { formatPrompt } from "./prompt-format"
import { salvageJson } from "./json-salvage"
import { withRetry } from "./retry"

export class LLMClient {
  private model: LlmInference

  private constructor(model: LlmInference) {
    this.model = model
  }

  /** Factory — async because model loading is async. */
  static async create(): Promise<LLMClient> {
    const model = await createModel()
    return new LLMClient(model)
  }

  /** Generate a response from messages. Retries on transient failures. */
  async chat(messages: Message[], tools?: ToolDef[]): Promise<string> {
    const prompt = formatPrompt(messages, tools)
    return withRetry(() => this.model.generateResponse(prompt))
  }

  /** Stream a response, calling onChunk for each partial result. */
  stream(
    messages: Message[],
    onChunk: (text: string, done: boolean) => void,
    tools?: ToolDef[],
  ): void {
    const prompt = formatPrompt(messages, tools)
    this.model.generateResponse(prompt, (partial, done) => {
      onChunk(partial, done)
    })
  }

  /**
   * Chat and parse response into a Zod-validated object.
   *
   * On parse/validation failure, feeds the error back to the LLM and retries.
   * Same pattern as backend/llm/client.py chat_structured.
   */
  async chatStructured<T>(
    messages: Message[],
    schema: z.ZodSchema<T>,
    maxRetries = 3,
  ): Promise<T> {
    const attemptMessages = [...messages]

    for (let attempt = 0; attempt < maxRetries; attempt++) {
      const response = await this.chat(attemptMessages)

      try {
        const data = salvageJson(response)
        return schema.parse(data)
      } catch (e) {
        if (attempt === maxRetries - 1) throw e

        const errorMsg = e instanceof Error ? e.message : String(e)
        logger.warn(
          `Structured output attempt ${attempt + 1}/${maxRetries} failed: ${errorMsg}`,
        )

        attemptMessages.push(
          { role: "assistant", content: response },
          {
            role: "user",
            content:
              `Your response could not be parsed. Error: ${errorMsg}\n` +
              `Please return valid JSON matching this schema:\n` +
              `${JSON.stringify(schema)}`,
          },
        )
      }
    }

    throw new Error("Unreachable")
  }
}
