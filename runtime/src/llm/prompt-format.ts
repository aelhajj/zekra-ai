/**
 * Prompt formatting for Gemma 4 function calling.
 *
 * Gemma 4 uses a specific format for tool definitions and outputs
 * function calls with special tokens: <|tool_call>, <|"|>, <tool_call|>
 *
 * Reference: https://ai.google.dev/gemma/docs/capabilities/text/function-calling-gemma4
 */

import type { z } from "zod"
import type { Message, ToolCall, ToolDef } from "./types"

// --- Tool definition formatting ---

/** Convert a Zod schema to a JSON Schema object for Gemma's tool format. */
function zodToJsonSchema(schema: z.ZodType): Record<string, unknown> {
  // Zod's .describe() metadata + shape extraction
  // For simple object schemas, we extract properties and required fields
  const jsonSchema = JSON.parse(JSON.stringify(schema))
  return jsonSchema
}

/** Format tool definitions into Gemma 4's expected JSON format. */
export function formatToolDefs(tools: ToolDef[]): object[] {
  return tools.map((t) => ({
    type: "function",
    function: {
      name: t.name,
      description: t.description,
      parameters: zodToJsonSchema(t.schema),
    },
  }))
}

// --- Prompt formatting ---

/**
 * Format messages + optional tools into a prompt string for MediaPipe's
 * generateResponse(). MediaPipe takes a single string, not a message array.
 */
export function formatPrompt(messages: Message[], tools?: ToolDef[]): string {
  const parts: string[] = []

  // Prepend tool definitions if provided
  if (tools && tools.length > 0) {
    const toolDefs = formatToolDefs(tools)
    parts.push(
      `You have access to the following tools:\n${JSON.stringify(toolDefs, null, 2)}\n\n` +
        `To call a tool, output EXACTLY this format (no other text before or after):\n` +
        `<|tool_call>call:tool_name{param:<|"|>value<|"|>}<tool_call|>\n\n` +
        `If you don't need a tool, respond normally with text.`,
    )
  }

  // Format message history
  for (const msg of messages) {
    switch (msg.role) {
      case "system":
        parts.push(msg.content)
        break
      case "user":
        parts.push(`User: ${msg.content}`)
        break
      case "assistant":
        parts.push(`Assistant: ${msg.content}`)
        break
      case "tool":
        parts.push(`Tool result: ${msg.content}`)
        break
    }
  }

  parts.push("Assistant:")
  return parts.join("\n\n")
}

// --- Tool call parsing ---

/**
 * Parse a tool call from Gemma 4's output.
 *
 * Gemma outputs: <|tool_call>call:func_name{param:<|"|>value<|"|>}<tool_call|>
 *
 * Returns null if the response is a normal text response (no tool call).
 */
export function parseToolCall(response: string): ToolCall | null {
  const match = response.match(/<\|tool_call>call:(\w+)\{(.*?)\}<tool_call\|>/)
  if (!match) return null

  const name = match[1]
  const argsStr = match[2]

  // Parse the Gemma-specific argument format: key:<|"|>value<|"|>
  const args: Record<string, unknown> = {}
  const argPattern = /(\w+):<\|"\|>(.*?)<\|"\|>/g
  let argMatch: RegExpExecArray | null

  while ((argMatch = argPattern.exec(argsStr)) !== null) {
    args[argMatch[1]] = argMatch[2]
  }

  return { name, args }
}

/**
 * Try parsing tool call as JSON fallback.
 *
 * Some Gemma outputs may use JSON format instead of special tokens,
 * especially with different prompt templates.
 */
export function parseToolCallJson(response: string): ToolCall | null {
  try {
    // Look for JSON function call format
    const jsonMatch = response.match(
      /\{[\s\S]*"name"\s*:\s*"(\w+)"[\s\S]*"arguments"\s*:\s*(\{[\s\S]*?\})[\s\S]*\}/,
    )
    if (!jsonMatch) return null

    return {
      name: jsonMatch[1],
      args: JSON.parse(jsonMatch[2]),
    }
  } catch {
    return null
  }
}

/**
 * Parse a tool call from model output, trying both formats.
 *
 * 1. Gemma special token format: <|tool_call>call:...<tool_call|>
 * 2. JSON fallback: {"name": "...", "arguments": {...}}
 */
export function parseToolCallAny(response: string): ToolCall | null {
  return parseToolCall(response) ?? parseToolCallJson(response)
}
