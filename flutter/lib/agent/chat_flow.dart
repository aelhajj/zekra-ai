import '../data/zekra_store.dart';
import '../vision/face_embedder.dart';
import 'decisions.dart';
import 'json_salvage.dart';
import 'prompts.dart';
import 'tools.dart' as tools;
import 'validation.dart';

/// Maximum tool dispatch hops per turn (prevents runaway loops on small models).
const maxHops = 3;

/// Maximum validation retries per turn before using sanitized floor.
const maxValidateRetries = 2;

/// A chat message in the conversation history.
class ChatMessage {
  final String role; // 'user', 'assistant', 'system', 'tool'
  final String content;
  final String? toolName;
  final String? toolCallId;

  const ChatMessage({
    required this.role,
    required this.content,
    this.toolName,
    this.toolCallId,
  });
}

/// Function signature for LLM generation — abstracted so we can swap implementations.
///
/// Takes a system prompt and conversation messages, returns the model's text output.
typedef GenerateFunction = Future<String> Function(
  String systemPrompt,
  List<ChatMessage> messages,
);

/// The Zekra chat agent — router-dispatch-reply-validate loop.
///
/// Replaces the LangGraph StateGraph with an imperative Dart implementation.
/// The control flow matches exactly:
///   router → dispatch → sanitize → router (loop, max 3 hops)
///   → reply → validate (retry with feedback, max 2 retries)
///   → final response
class ChatAgent {
  final ZekraStore store;
  final GenerateFunction generate;
  final FaceEmbedder? embedder;

  ChatAgent({
    required this.store,
    required this.generate,
    this.embedder,
  });

  /// Process a patient message and return the agent's response.
  ///
  /// The conversation history is maintained by the caller (UI layer).
  Future<String> chat(List<ChatMessage> conversationHistory) async {
    final messages = List<ChatMessage>.from(conversationHistory);
    var hopCount = 0;

    // ─── Router-dispatch loop ──────────────────────────────────────────
    while (hopCount < maxHops) {
      // Router call: classify the patient's message into an action
      final routerResponse = await generate(routerPrompt, messages);
      final decision = _parseRouterDecision(routerResponse);

      if (decision.decision is Answer || hopCount >= maxHops) break;

      // Dispatch the tool
      final toolResult = await tools.dispatchTool(
        decision.decision,
        store,
        embedder: embedder,
      );

      // Sanitize tool result (Layer 2 safety)
      final sanitized = sanitizeToolResult(toolResult);

      // Add tool call + result to conversation for the next router iteration
      messages.add(ChatMessage(
        role: 'assistant',
        content: 'Tool call: ${decision.decision.action}',
        toolName: decision.decision.action,
      ));
      messages.add(ChatMessage(
        role: 'tool',
        content: sanitized,
        toolName: decision.decision.action,
      ));

      hopCount++;

      // Run router again to see if another tool is needed or we can answer
      final followUp = await generate(routerPrompt, messages);
      final followUpDecision = _parseRouterDecision(followUp);

      if (followUpDecision.decision is Answer) break;
      // If another tool is needed, the loop continues with the new decision
    }

    // ─── Reply + validate loop ─────────────────────────────────────────
    // Strip router JSON from history — the reply model only sees user/assistant
    // messages and tool results, not the routing decisions.
    final replyMessages = messages
        .where((m) => !(m.role == 'assistant' && m.content.startsWith('Tool call:')))
        .toList();

    var validateRetries = 0;
    while (true) {
      final reply = await generate(replyPrompt, replyMessages);
      final validation = validateResponse(reply);

      if (validation.isSafe) return reply;

      if (validateRetries >= maxValidateRetries) {
        // Use sanitized text as floor — patient never sees banned phrases
        return validation.sanitizedText;
      }

      // Feedback retry: tell the model what was wrong
      messages.add(ChatMessage(
        role: 'user',
        content: 'Your response contained banned phrases: '
            '${validation.flaggedPhrases.join(", ")}. '
            'Please rephrase without these phrases.',
      ));
      validateRetries++;
    }
  }

  /// Parse router JSON output into a RouterDecision, with fallback.
  RouterDecision _parseRouterDecision(String raw) {
    try {
      final json = salvageJson(raw);
      return RouterDecision.fromJson(json);
    } catch (e) {
      // On any parse failure, default to Answer (safe fallback).
      // This is intentional — small models often emit malformed JSON.
      return RouterDecision(decision: const Answer(), reasoning: 'router_fallback');
    }
  }
}
