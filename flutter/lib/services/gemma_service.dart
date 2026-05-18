import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import 'llm_service.dart';

/// flutter_gemma expects one `InferenceChat` per conversation, reused across
/// turns — the native KV cache owns history and we feed messages via
/// `addQueryChunk`. Recreating the chat per turn re-serves the prior session
/// with its original systemInstruction.
///
/// `maxTokens` must match the export's `cache_length`.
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
    final model = _model;
    if (model == null) {
      throw StateError('GemmaService not initialized. Call initialize() first.');
    }

    await _closeChat();

    // Canonical Gemma 4 contract: pass tool schemas + enable native function
    // calling. flutter_gemma 0.15 routes tools= through LiteRT-LM's minja
    // chat-template, which renders `<|tool>declaration:NAME{...}<tool|>` blocks
    // in the system context — the same shape the SFT corpus must train on
    // (notebook passes `tools=LEAN_TOOLS` to `apply_chat_template`). Train
    // and inference now see identical token shape; SDK emits
    // `FunctionCallResponse` when the model produces a `<|tool_call>` envelope.
    _chat = await model.createChat(
      temperature: 0.5,
      topK: 40,
      systemInstruction: systemInstruction,
      modelType: ModelType.gemma4,
      isThinking: false,
      tools: tools,
      supportsFunctionCalls: true,
      toolChoice: ToolChoice.auto,
      tokenBuffer: 1024,
    );
    debugPrint('GemmaService: session started (effectiveTools=${tools.length})');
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

  /// With `supportsFunctionCalls: true` + `tools=`, flutter_gemma 0.15 parses
  /// `<|tool_call>...` envelopes and emits `FunctionCallResponse`. We keep the
  /// text-collection branch as a safety net for prose-only turns.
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
    // model sees an orphan tool_response in cache and acts as if the data is
    // unrelated to the prior user turn.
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
    await _closeChat(surfaceErrors: true);
  }

  /// True hard reset — tears down the InferenceModel itself so the underlying
  /// LiteRT-LM engine state (KV-cache scratch, decoder buffers, sampler state)
  /// is freed at the platform layer. Then re-loads via FlutterGemma.getActiveModel.
  /// startSession() must follow to recreate the chat.
  ///
  /// `_closeChat()` alone only ends the chat session; the model object still
  /// holds engine state that accumulates across chats — that's why patients
  /// see the model "freeze" or talk garbage after a few sessions despite
  /// startFreshSession being called per turn. Memory:
  /// [project_chat_session_no_reset].
  Future<void> hardReset() async {
    await _closeChat();
    final model = _model;
    _model = null;
    _initialized = false;
    if (model != null) {
      try {
        await model.close();
      } catch (e) {
        debugPrint('GemmaService: model.close failed (ignored): $e');
      }
    }
    _model = await FlutterGemma.getActiveModel(
      maxTokens: 4096,
      preferredBackend: PreferredBackend.gpu,
    );
    _initialized = true;
    debugPrint('GemmaService: hard reset complete (model reloaded)');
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

  Future<void> _closeChat({bool surfaceErrors = false}) async {
    final chat = _chat;
    if (chat == null) return;
    _chat = null;
    try {
      await chat.close();
    } catch (e) {
      if (surfaceErrors) rethrow;
      debugPrint('GemmaService: close failed (ignored): $e');
    }
  }
}
