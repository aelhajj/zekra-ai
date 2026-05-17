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
      // Restored 2026-05-15: the canonical SDK contract (tools=schemas +
      // supportsFunctionCalls=true) was re-tested with isThinking both true
      // and false against base Gemma 4 E2B and consistently regressed graph
      // reads (time disclaimer, no persona, no meds visible). The minja
      // declarations crowd the system prompt's Now/Patient channels. Until
      // SFT is trained on canonical-shaped data, run with tools-empty and
      // rich textual descriptions in system.md. Custom parser stays on.
      // Full evidence: docs/tool-calling-decision-2026-05-15.md.
      temperature: 0.5,
      topK: 40,
      systemInstruction: systemInstruction,
      modelType: ModelType.gemma4,
      isThinking: false,
      tools: const [],
      supportsFunctionCalls: false,
      toolChoice: ToolChoice.auto,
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
    // Inject user → synthetic assistant tool_call → tool_response, then ask
    // the model for prose only. Without the synthetic tool_call message the
    // model sees an orphan tool_response in cache and acts like the data is
    // unrelated to the prior user turn (verified on base E2B 2026-05-16:
    // "I don't have X" after a clean force-fired where_am_i).
    final chat = _requireChat();
    final argsParts = toolArgs.entries
        .map((e) => '${e.key}:<|"|>${e.value}<|"|>')
        .join(',');
    final synthEnvelope =
        '<|tool_call>call:$toolName{$argsParts}<tool_call|>';
    await chat.addQueryChunk(Message.text(text: userText, isUser: true));
    await chat.addQueryChunk(Message.toolCall(text: synthEnvelope));
    await chat.addQueryChunk(
      Message.toolResponse(toolName: toolName, response: {'result': toolResult}),
    );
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
