/**
 * Agent loop — vanilla ReAct pattern, no LangGraph.
 *
 * Same flow as backend/agent/graph.py:
 *   user message → model (decides tool or response) → tool → model → ... → response
 *
 * Replaces LangGraph's StateGraph with a simple while loop.
 * Gemma 4's native function calling outputs tool calls that we parse and execute.
 */

import type { GraphDB } from "../graph/loader"
import type { Message, ToolDef } from "../llm/types"
import { LLMClient } from "../llm/client"
import { parseToolCallAny } from "../llm/prompt-format"
import { makeTools } from "./tools"
import { systemPrompt } from "./prompts/system"
import { COUNTRIES } from "../graph/schema"
import { config } from "../config"
import { logger } from "../logger"

/** Max tool-calling rounds before forcing a text response. */
const MAX_TOOL_ROUNDS = 5

export interface Agent {
  /** Run the agent on a user message, return the final text response. */
  run: (userMessage: string, history?: Message[]) => Promise<string>
  /** Stream the agent's final response. */
  stream: (
    userMessage: string,
    onChunk: (text: string, done: boolean) => void,
    history?: Message[],
  ) => Promise<void>
}

interface CreateAgentOptions {
  countryId?: string
  graph: GraphDB
  graphSchema: string
}

export async function createAgent(options: CreateAgentOptions): Promise<Agent> {
  const countryId = options.countryId ?? config.activeCountry
  const country = COUNTRIES[countryId]
  if (!country) throw new Error(`Unknown country: ${countryId}`)

  const tools = makeTools(options.graph)
  const client = await LLMClient.create()

  const systemMsg: Message = {
    role: "system",
    content: systemPrompt({
      countryName: country.name,
      graphSchema: options.graphSchema,
      unhcrPhone: "04726111",
      emergencyPhone: "140",
    }),
  }

  logger.info(`Agent created for ${country.name}`)

  /** Find a tool by name. */
  function findTool(name: string): ToolDef | undefined {
    return tools.find((t) => t.name === name)
  }

  /**
   * Core agent loop: send messages → check for tool call → execute → repeat.
   * Returns the final text response.
   */
  async function runLoop(messages: Message[]): Promise<string> {
    for (let round = 0; round < MAX_TOOL_ROUNDS; round++) {
      const response = await client.chat(messages, tools)

      // Try parsing a tool call from the response
      const toolCall = parseToolCallAny(response)

      if (!toolCall) {
        // No tool call — this is the final text response
        return response
      }

      // Find and execute the tool
      const tool = findTool(toolCall.name)
      if (!tool) {
        logger.warn(`Model called unknown tool: ${toolCall.name}`)
        messages.push(
          { role: "assistant", content: response },
          { role: "tool", content: `Unknown tool '${toolCall.name}'. Available tools: ${tools.map((t) => t.name).join(", ")}` },
        )
        continue
      }

      logger.info(`Tool call: ${toolCall.name}(${JSON.stringify(toolCall.args)})`)
      const result = await tool.execute(toolCall.args)

      messages.push(
        { role: "assistant", content: response },
        { role: "tool", content: result },
      )
    }

    // If we hit max rounds, ask the model to respond without tools
    logger.warn("Max tool rounds reached, forcing text response")
    const finalResponse = await client.chat([
      ...messages,
      {
        role: "user",
        content: "Please provide your final answer based on the information gathered so far.",
      },
    ])
    return finalResponse
  }

  return {
    async run(userMessage: string, history: Message[] = []): Promise<string> {
      const messages: Message[] = [
        systemMsg,
        ...history,
        { role: "user", content: userMessage },
      ]
      return runLoop(messages)
    },

    async stream(
      userMessage: string,
      onChunk: (text: string, done: boolean) => void,
      history: Message[] = [],
    ): Promise<void> {
      // For streaming, run the tool loop first (non-streaming),
      // then stream only the final response
      const messages: Message[] = [
        systemMsg,
        ...history,
        { role: "user", content: userMessage },
      ]

      // Run tool calls (non-streaming since we need full output to parse)
      for (let round = 0; round < MAX_TOOL_ROUNDS; round++) {
        const response = await client.chat(messages, tools)
        const toolCall = parseToolCallAny(response)

        if (!toolCall) {
          // Final response — stream it
          client.stream(messages, onChunk, tools)
          return
        }

        const tool = findTool(toolCall.name)
        if (!tool) {
          messages.push(
            { role: "assistant", content: response },
            { role: "tool", content: `Unknown tool '${toolCall.name}'.` },
          )
          continue
        }

        const result = await tool.execute(toolCall.args)
        messages.push(
          { role: "assistant", content: response },
          { role: "tool", content: result },
        )
      }

      // Fallback: stream forced final response
      client.stream(
        [
          ...messages,
          { role: "user", content: "Please provide your final answer based on the information gathered." },
        ],
        onChunk,
      )
    },
  }
}
