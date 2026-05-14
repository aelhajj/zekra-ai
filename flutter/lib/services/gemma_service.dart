import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import 'llm_service.dart';

/// Owns the on-device Gemma model and the current `InferenceChat`.
///
/// flutter_gemma expects one `InferenceChat` per conversation, reused across
/// turns: the native KV cache owns history, we just feed one message at a
/// time via `addQueryChunk`. Recreating the chat per turn — as the old
/// implementation did — fights the library and triggered the
/// `_createCompleter` caching bug in flutter_gemma_mobile_inference_model.dart
/// where the second createSession returns the first session with its original
/// systemInstruction.
///
/// Cache management is handled by flutter_gemma itself: when its internal
/// token counter crosses `maxTokens - tokenBuffer`, it drops oldest history
/// messages, recreates the native session (preserving systemInstruction), and
/// replays the trimmed history. Don't reinvent it here.
///
/// `maxTokens` must match the export's `cache_length`. Our fine-tuned bundle
/// was exported at 4096 (the litert-torch default), so 4096 is the right
/// runtime cap. Asking for more silently corrupts decoding when the cache
/// wraps; asking for less just leaves headroom on the floor.
class GemmaService implements LlmService {
  InferenceModel? _model;
  InferenceChat? _chat;
  bool _initialized = false;
  bool _installing = false;

  @override
  bool get isReady => _initialized && _model != null;

  @override
  bool get hasSession => _chat != null;

  /// Load the Gemma model from disk. Idempotent.
  ///
  /// [modelPath] is a local file path to a `.litertlm` file. If omitted,
  /// uses the previously installed model (if any).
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
        // fileType: litertlm routes systemInstruction through the native
        // LiteRT-LM engine. With the default (task), flutter_gemma falls
        // back to a Dart-side `[System: ...]` prepend that Gemma 4 IT
        // largely ignores — the model identifies as base Gemma, not Zekra.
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

  /// Start a fresh chat session. Closes any prior session first to release
  /// native resources and clear flutter_gemma's cached `_createCompleter`.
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
      // flutter_gemma 0.15 routes ModelType.gemma4 through the native SDK
      // path: tools are serialized as JSON, handed to the conversation at
      // create-time, and rendered as `<|tool>declaration:...<tool|>` via
      // minja templating. The gemmaIt path instead Dart-side-prepends a
      // `createToolsPrompt()` block to the first user message, which on a
      // Gemma 4 model double-wraps tools and overwrites the systemInstruction
      // — manifests as the model dropping its persona ("I am Gemma 4...")
      // and never emitting tool calls. Match the model we actually ship.
      modelType: ModelType.gemma4,
      isThinking: false,
      tools: tools,
      supportsFunctionCalls: tools.isNotEmpty,
      toolChoice: ToolChoice.auto,
      // tokenBuffer reserves headroom for the response. Default 2000 is
      // wasteful — Zekra replies are typically 30-100 tokens, never close
      // to 2000. Lowering frees ~1000 tokens for conversation history
      // before flutter_gemma's internal trim fires (`_currentTokens >=
      // maxTokens - tokenBuffer`).
      tokenBuffer: 1024,
    );
    debugPrint('GemmaService: session started (${tools.length} tools)');
  }

  /// Feed one user turn and generate the next model response.
  ///
  /// Returns a `TextResponse` for prose, or `FunctionCallResponse` /
  /// `ParallelFunctionCallResponse` when the model wants to invoke a tool.
  ///
  /// **Uses the async path** — `chat.generateChatResponseAsync` is the only
  /// flutter_gemma entry point that updates `_currentTokens` and fires
  /// `_recreateSessionWithReducedChunks` when the cache fills. The sync
  /// `generateChatResponse` skips both, which silently overflows the native
  /// KV cache around turn 8 of a tool-using conversation and produces
  /// garbage tokens (`**`, `Catal`, `RAFT`, etc — see v7 LL2 collapse in
  /// docs/macos-agent-behavior-2026-05-08.md).
  @override
  Future<ModelResponse> send(String userText) async {
    final chat = _requireChat();
    await chat.addQueryChunk(Message.text(text: userText, isUser: true));
    return _drainAsync(chat.generateChatResponseAsync());
  }

  /// Collapse flutter_gemma's async stream into a single ModelResponse
  /// matching what the sync API used to return. Text tokens concatenate;
  /// FunctionCallResponses are surfaced as-is (single) or wrapped in
  /// `ParallelFunctionCallResponse` (multiple).
  ///
  /// flutter_gemma's parser doesn't recognize Gemma 4's
  /// `<|tool_call>...<tool_call|>` wire format, so for our model the stream
  /// is always pure TextResponse tokens — `chat_flow.dart`'s
  /// `_parseGemma4ToolCalls` then catches the envelope in the assembled
  /// text. The function-call branches here are kept for portability if we
  /// ever switch to a JSON-tool-call model.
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
    // On the on-device path the user-message + assistant tool-call +
    // tool-response would have to be addQueryChunk'd into the KV cache as
    // separate turns, which double-counts tokens vs the HF inline-history
    // path. For now (HF is the active demo backend) fall back to a regular
    // send so the on-device path stays correct — slower, but it does call
    // the right tool because the model already knows from systemInstruction.
    final chat = _requireChat();
    await chat.addQueryChunk(Message.text(text: userText, isUser: true));
    return _drainAsync(chat.generateChatResponseAsync());
  }

  /// Send a tool result back to the model and generate its follow-up.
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

  /// Replace the chat's history with [replayHistory] and recreate the
  /// underlying native session. Used by `ChatAgent` for periodic compaction:
  /// drop tool-call envelopes + tool responses from older turns to keep the
  /// KV cache narrow and prevent stale-tool-result contamination across
  /// non-adjacent turns (LL2_t13 "Layla was your first baby" class).
  ///
  /// flutter_gemma's `clearHistory` resets `_toolsInstructionSent`, so the
  /// tools prompt re-injects on the next real user turn. That's correct: the
  /// new session has no tool prompt yet, and we want the slim catalog there.
  @override
  Future<void> compactHistory(List<Message> replayHistory) async {
    final chat = _requireChat();
    await chat.clearHistory(replayHistory: replayHistory);
    debugPrint('GemmaService: compacted (${replayHistory.length} replayed)');
  }

  /// Close the current chat. Callers can then `startSession()` again.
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
