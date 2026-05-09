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

  /// Drop intermediate tool turns from the session, replaying [replayHistory]
  /// (user + assistant prose only). Used by `ChatAgent._maybeScheduleCompact`.
  Future<void> compactHistory(List<Message> replayHistory);

  Future<void> reset();
  Future<void> dispose();
}
