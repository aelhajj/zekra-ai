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

  /// Initialize flutter_gemma and install the model.
  ///
  /// Call once at app startup. [modelUrl] is a network URL (e.g. HuggingFace),
  /// [modelAsset] is a bundled asset path.
  ///
  /// Pass [onProgress] to show download progress to the user.
  Future<void> initialize({
    String? modelUrl,
    String? modelAsset,
    void Function(double progress)? onProgress,
  }) async {
    if (_initialized || _installing) return;
    _installing = true;

    try {
      await FlutterGemma.initialize();

      if (modelUrl != null) {
        await FlutterGemma.installModel(modelType: ModelType.gemmaIt)
            .fromNetwork(modelUrl)
            .withProgress((progress) => onProgress?.call(progress.toDouble()))
            .install();
      } else if (modelAsset != null) {
        await FlutterGemma.installModel(modelType: ModelType.gemmaIt)
            .fromAsset(modelAsset)
            .install();
      } else {
        // No model path — check if one was previously installed
        debugPrint('GemmaService: No model path provided, checking for existing model');
      }

      _model = await FlutterGemma.getActiveModel(
        maxTokens: 2048,
        preferredBackend: PreferredBackend.cpu,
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
