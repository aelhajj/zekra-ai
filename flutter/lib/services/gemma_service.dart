import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../agent/chat_flow.dart';

/// Wraps flutter_gemma to provide the [GenerateFunction] expected by [ChatAgent].
///
/// Handles model installation, session management, and message conversion.
/// The same instance should be reused across the app lifetime.
class GemmaService {
  InferenceModel? _model;
  bool _initialized = false;
  bool _installing = false;

  /// Whether the model is loaded and ready for inference.
  bool get isReady => _initialized && _model != null;

  /// Initialize flutter_gemma and load the model.
  ///
  /// [modelPath] is a local file path to a `.litertlm` file on-device.
  /// Push via: `adb push model.litertlm /data/local/tmp/`
  ///
  /// If no path is given, checks for a previously installed model.
  Future<void> initialize({
    String? modelPath,
    void Function(double progress)? onProgress,
  }) async {
    if (_initialized || _installing) return;
    _installing = true;

    try {
      await FlutterGemma.initialize();

      if (modelPath != null) {
        await FlutterGemma.installModel(modelType: ModelType.gemmaIt)
            .fromFile(modelPath)
            .install();
        debugPrint('GemmaService: Installed model from $modelPath');
      } else {
        debugPrint('GemmaService: No model path, checking for existing model');
      }

      _model = await FlutterGemma.getActiveModel(
        maxTokens: 2048,
        preferredBackend: PreferredBackend.gpu,
      );

      _initialized = true;
      debugPrint('GemmaService: Model loaded successfully');
    } catch (e) {
      debugPrint('GemmaService: Init failed: $e');
      rethrow;
    } finally {
      _installing = false;
    }
  }

  /// The [GenerateFunction] that plugs into [ChatAgent].
  ///
  /// Creates a fresh chat session per call with the system prompt,
  /// replays the conversation history, and returns the model's response.
  Future<String> generate(String systemPrompt, List<ChatMessage> messages) async {
    if (_model == null) {
      throw StateError('GemmaService not initialized. Call initialize() first.');
    }

    final chat = await _model!.createChat(
      temperature: 0.2, // low temp for reliable tool selection
      topK: 40,
      systemInstruction: systemPrompt,
      modelType: ModelType.gemmaIt,
    );

    // Replay conversation history
    for (final msg in messages) {
      switch (msg.role) {
        case 'user':
          await chat.addQueryChunk(Message.text(text: msg.content, isUser: true));
        case 'assistant':
          await chat.addQueryChunk(Message.text(text: msg.content, isUser: false));
        case 'tool':
          await chat.addQueryChunk(Message.toolResponse(
            toolName: msg.toolName ?? 'tool',
            response: {'result': msg.content},
          ));
        case 'system':
          await chat.addQueryChunk(Message.systemInfo(text: msg.content));
        default:
          await chat.addQueryChunk(Message.text(text: msg.content, isUser: true));
      }
    }

    // Generate response
    final response = await chat.generateChatResponse();

    switch (response) {
      case TextResponse(:final token):
        return token;
      case FunctionCallResponse(:final name, :final args):
        return '{"action": "$name", "args": ${_encodeArgs(args)}}';
      default:
        return response.toString();
    }
  }

  String _encodeArgs(Map<String, dynamic> args) {
    final entries = args.entries.map((e) => '"${e.key}": "${e.value}"').join(', ');
    return '{$entries}';
  }

  void dispose() {
    _model = null;
    _initialized = false;
  }
}
