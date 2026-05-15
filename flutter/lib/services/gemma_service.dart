import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import 'llm_service.dart';

/// flutter_gemma expects one `InferenceChat` per conversation, reused across
/// turns — the native KV cache owns history, we feed messages via
/// `addQueryChunk`. Recreating the chat per turn triggers the
/// `_createCompleter` caching bug in flutter_gemma_mobile_inference_model.dart
/// where the second createSession returns the first session with its
/// original systemInstruction.
///
/// `maxTokens` must match the export's `cache_length` (4096 for our bundle).
/// Asking for more silently corrupts decoding when the cache wraps.
class GemmaService implements LlmService {
  InferenceModel? _model;
  InferenceChat? _chat;
  bool _initialized = false;
  bool _installing = false;

  @override
  bool get isReady => _initialized && _model != null;

  @override
  bool get hasSession => _chat != null;

  @override
  Future<void> initialize({
    String? modelPath,
    void Function(double progress)? onProgress,
  }) async {
    if (_initialized || _installing) return;
    _installing = true;

    try {
      await FlutterGemma.initialize();

      if (modelPath != null) {
        // fileType: litertlm routes systemInstruction through native LiteRT-LM.
        // Default (task) falls back to a Dart-side `[System: ...]` prepend that
        // Gemma 4 IT largely ignores — the model identifies as base Gemma.
        await FlutterGemma.installModel(
          modelType: ModelType.gemmaIt,
          fileType: ModelFileType.litertlm,
        ).fromFile(modelPath).install();
        debugPrint('GemmaService: installed model from $modelPath');
      }

      _model = await FlutterGemma.getActiveModel(
        maxTokens: 4096,
        preferredBackend: PreferredBackend.gpu,
      );

      _initialized = true;
      debugPrint('GemmaService: model loaded');
    } catch (e) {
      debugPrint('GemmaService: init failed: $e');
      rethrow;
    } finally {
      _installing = false;
    }
  }

  @override
  Future<void> startSession({
    required String systemInstruction,
    required List<Tool> tools,
  }) async {
    if (_model == null) {
      throw StateError('GemmaService not initialized. Call initialize() first.');
    }

    await _closeChat();

    _chat = await _model!.createChat(
      temperature: 0.2,
      topK: 40,
      systemInstruction: systemInstruction,
      // tools INTENTIONALLY EMPTY for on-device. Verified 2026-05-15: passing
      // OpenAI-format JSON schemas via flutter_gemma 0.15 + ModelType.gemma4
      // renders them through minja into Gemma 4's native function-calling
      // template, which conflicts with the model's SFT-trained `<|tool_call>`
      // wire format. Tool firing breaks. The wire format example in the
      // system prompt + the SFT weights carry routing; chat_flow.dart's
      // parser handles emission. HF backend keeps the JSON schemas
      // (featherless needs OpenAI format) — that's a separate path.
      modelType: ModelType.gemma4,
      isThinking: false,
      tools: const [],
      supportsFunctionCalls: false,
      toolChoice: ToolChoice.auto,
      // Default 2000 wastes context for our 30-100-token replies; 1024 frees
      // ~1000 tokens for history before internal trim fires.
      tokenBuffer: 1024,
    );
    debugPrint('GemmaService: session started (${tools.length} tools)');
  }

  /// Uses generateChatResponseAsync — the only flutter_gemma entry point
  /// that updates `_currentTokens` and recreates the session when the cache
  /// fills. The sync path silently overflows the KV cache and emits garbage
  /// tokens around turn 8 of a tool-using conversation.
  @override
  Future<ModelResponse> send(String userText) async {
    final chat = _requireChat();
    await chat.addQueryChunk(Message.text(text: userText, isUser: true));
    return _drainAsync(chat.generateChatResponseAsync());
  }

  /// flutter_gemma's parser doesn't recognize Gemma 4's `<|tool_call>...`
  /// envelope, so for our model the stream is always TextResponse — the
  /// function-call branches are kept for portability with JSON-tool models.
  Future<ModelResponse> _drainAsync(Stream<ModelResponse> stream) async {
    final text = StringBuffer();
    final calls = <FunctionCallResponse>[];
    await for (final r in stream) {
      if (r is TextResponse) {
        text.write(r.token);
      } else if (r is FunctionCallResponse) {
        calls.add(r);
      } else if (r is ParallelFunctionCallResponse) {
        calls.addAll(r.calls);
      }
    }
    if (calls.length == 1) return calls.first;
    if (calls.length > 1) return ParallelFunctionCallResponse(calls: calls);
    return TextResponse(text.toString());
  }

  @override
  Future<ModelResponse> sendPrecalledTool({
    required String userText,
    required String toolName,
    required Map<String, dynamic> toolArgs,
    required String toolResult,
  }) async {
    // On-device would need to addQueryChunk three turns into the KV cache,
    // double-counting tokens vs the HF inline-history path. Fall back to a
    // regular send — slower but correct, the model still picks the right tool.
    final chat = _requireChat();
    await chat.addQueryChunk(Message.text(text: userText, isUser: true));
    return _drainAsync(chat.generateChatResponseAsync());
  }

  @override
  Future<ModelResponse> sendToolResponse(
    String toolName,
    Map<String, dynamic> result,
  ) async {
    final chat = _requireChat();
    await chat.addQueryChunk(
      Message.toolResponse(toolName: toolName, response: result),
    );
    return _drainAsync(chat.generateChatResponseAsync());
  }

  /// flutter_gemma's `clearHistory` resets `_toolsInstructionSent`, so the
  /// tools prompt re-injects on the next real user turn — that's intended:
  /// the new session has no tool prompt yet.
  @override
  Future<void> compactHistory(List<Message> replayHistory) async {
    final chat = _requireChat();
    await chat.clearHistory(replayHistory: replayHistory);
    debugPrint('GemmaService: compacted (${replayHistory.length} replayed)');
  }

  @override
  Future<void> reset() async {
    await _closeChat();
  }

  @override
  Future<void> dispose() async {
    await _closeChat();
    _model = null;
    _initialized = false;
  }

  InferenceChat _requireChat() {
    final chat = _chat;
    if (chat == null) {
      throw StateError('No active chat. Call startSession() first.');
    }
    return chat;
  }

  Future<void> _closeChat() async {
    final chat = _chat;
    if (chat == null) return;
    _chat = null;
    try {
      await chat.close();
    } catch (e) {
      debugPrint('GemmaService: close failed (ignored): $e');
    }
  }
}
