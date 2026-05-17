import 'package:flutter_gemma/flutter_gemma.dart';

/// LLM surface used by [ChatAgent]. Method shapes mirror flutter_gemma's
/// `InferenceChat`: send/sendToolResponse loop until prose lands. The
/// abstraction stays so tests can stub without flutter_gemma.
abstract class LlmService {
  bool get isReady;
  bool get hasSession;

  Future<void> initialize({
    String? modelPath,
    void Function(double progress)? onProgress,
  });

  Future<void> startSession({
    required String systemInstruction,
    required List<Tool> tools,
  });

  Future<ModelResponse> send(String userText);

  Future<ModelResponse> sendToolResponse(
    String toolName,
    Map<String, dynamic> result,
  );

  /// Push a synthetic user turn + assistant tool-call + tool-response into
  /// history and ask the model for prose only — used by direct-action
  /// affordances where the intent is unambiguous and the decide hop is wasted.
  Future<ModelResponse> sendPrecalledTool({
    required String userText,
    required String toolName,
    required Map<String, dynamic> toolArgs,
    required String toolResult,
  });

  Future<void> compactHistory(List<Message> replayHistory);

  Future<void> reset();

  /// Hard reset — frees the underlying model engine state. Heavier than
  /// reset() (~2-3s to reload) but actually clears KV-cache growth that
  /// chat-level reset alone doesn't touch.
  Future<void> hardReset();

  Future<void> dispose();
}
