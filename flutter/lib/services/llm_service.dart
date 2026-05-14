import 'package:flutter_gemma/flutter_gemma.dart';

/// Backend-agnostic LLM surface used by [ChatAgent].
///
/// Two implementations: [GemmaService] (on-device flutter_gemma + LiteRT-LM)
/// and [HfRemoteService] (HF Inference Providers, OpenAI-compatible REST).
/// `ChatAgent` and the global `gemmaService` both type against this so the
/// backend can be swapped at boot via `--dart-define ZEKRA_LLM`.
///
/// Method shapes mirror flutter_gemma's `InferenceChat`:
///   send(userText) → ModelResponse
///     while FunctionCallResponse / Parallel:
///       sendToolResponse(name, result) → ModelResponse
///
/// Implementations may be stateful (server-stateless backends keep the full
/// transcript locally). [reset] returns the service to the pre-startSession
/// state.
abstract class LlmService {
  bool get isReady;
  bool get hasSession;

  /// Backend-specific warm-up. On-device loads the .litertlm; remote is a
  /// no-op (modelPath ignored).
  Future<void> initialize({
    String? modelPath,
    void Function(double progress)? onProgress,
  });

  /// Begin a fresh conversation. Discards any prior session state.
  Future<void> startSession({
    required String systemInstruction,
    required List<Tool> tools,
  });

  /// Feed one user turn, return the model's next response.
  Future<ModelResponse> send(String userText);

  /// Feed one tool result back, return the model's follow-up.
  Future<ModelResponse> sendToolResponse(
    String toolName,
    Map<String, dynamic> result,
  );

  /// "We already know which tool to call." Push a synthetic user turn +
  /// assistant tool-call + tool-response into the session history and ask
  /// the model for prose only — skipping the model's usual "is whos_with_me
  /// the right tool?" decide hop. Used by direct-action affordances (the
  /// "Who's with me?" home tile) where the intent is unambiguous and the
  /// extra LLM round-trip is wasted latency.
  Future<ModelResponse> sendPrecalledTool({
    required String userText,
    required String toolName,
    required Map<String, dynamic> toolArgs,
    required String toolResult,
  });

  /// Drop intermediate tool turns from the session, replaying [replayHistory]
  /// (user + assistant prose only). Used by `ChatAgent._maybeScheduleCompact`.
  Future<void> compactHistory(List<Message> replayHistory);

  Future<void> reset();
  Future<void> dispose();
}
