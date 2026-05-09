import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:http/http.dart' as http;

import 'llm_service.dart';

/// Cloud LLM via Hugging Face Inference Providers (OpenAI-compatible).
///
/// Demo-only alternative to [GemmaService] while the on-device fine-tune is
/// in flight: same `LlmService` surface, but the conversation lives in our
/// `_messages` list and gets POSTed to HF every turn.
///
/// Default `model:provider` is `google/gemma-4-31B-it:deepinfra` — per
/// memory `reference_hf_inference_providers_gemma4`, deepinfra is reliable
/// for 31B-it where together returns empty and novita rate-limits.
///
/// Server is stateless, so every turn ships the full transcript. To keep
/// prompt size bounded, [compactHistory] drops tool-call envelopes + tool
/// responses (matching what the on-device `compactHistory` does to the KV
/// cache).
///
/// Tool-call protocol: HF returns OpenAI-style structured `tool_calls` on the
/// assistant message. We synthesize `FunctionCallResponse` directly — none of
/// the on-device `<|tool_call>` regex parsing needed. For parallel calls, the
/// `ChatAgent` loop calls `sendToolResponse` once per call; we buffer them
/// until every pending id is filled, then make the single follow-up request.
class HfRemoteService implements LlmService {
  HfRemoteService({
    required this.token,
    this.model = 'google/gemma-4-31B-it',
    this.provider = 'deepinfra',
    this.endpoint = 'https://router.huggingface.co/v1/chat/completions',
    this.maxTokens = 2048,
    this.temperature = 0.2,
    this.requestTimeout = const Duration(seconds: 90),
  });

  final String token;
  final String model;
  final String provider;
  final String endpoint;
  final int maxTokens;
  final double temperature;
  final Duration requestTimeout;

  /// Conversation in OpenAI chat-completions shape. First entry is always
  /// the system message after [startSession].
  final List<Map<String, dynamic>> _messages = [];

  /// Tool calls from the most recent assistant turn that haven't been
  /// answered yet. Drained by [sendToolResponse]; when empty, the next
  /// request fires.
  final List<_PendingToolCall> _pendingTools = [];

  /// Tools converted once at session start.
  List<Map<String, dynamic>> _tools = const [];

  bool _sessionStarted = false;

  @override
  bool get isReady => token.isNotEmpty;

  @override
  bool get hasSession => _sessionStarted;

  @override
  Future<void> initialize({
    String? modelPath,
    void Function(double progress)? onProgress,
  }) async {
    // Server-side model — nothing to load. modelPath / onProgress ignored.
    debugPrint('HfRemoteService: ready (model=$model, provider=$provider)');
  }

  @override
  Future<void> startSession({
    required String systemInstruction,
    required List<Tool> tools,
  }) async {
    _messages
      ..clear()
      ..add({'role': 'system', 'content': systemInstruction});
    _pendingTools.clear();
    _tools = tools.map(_toolToOpenAi).toList(growable: false);
    _sessionStarted = true;
    debugPrint('HfRemoteService: session started (${tools.length} tools)');
  }

  @override
  Future<ModelResponse> send(String userText) async {
    _messages.add({'role': 'user', 'content': userText});
    return _callApi();
  }

  @override
  Future<ModelResponse> sendToolResponse(
    String toolName,
    Map<String, dynamic> result,
  ) async {
    final content = _flattenResult(result);
    final idx = _pendingTools.indexWhere((p) => p.name == toolName);
    final id = idx >= 0
        ? _pendingTools.removeAt(idx).id
        : 'call_anon_${_messages.length}';
    _messages.add({
      'role': 'tool',
      'tool_call_id': id,
      'name': toolName,
      'content': content,
    });
    // Wait for the rest of a parallel batch before asking for the next
    // assistant turn — HF/OpenAI rejects if some tool messages are missing.
    if (_pendingTools.isNotEmpty) return const TextResponse('');
    return _callApi();
  }

  /// Drop every tool-related message (assistant tool-call envelopes + role:
  /// tool responses) and replay user/assistant prose only. Mirrors the
  /// on-device compact behavior — older turns lose their tool plumbing,
  /// recent turns are still in `_pendingTools` if any.
  @override
  Future<void> compactHistory(List<Message> replayHistory) async {
    if (_messages.isEmpty) return;
    final system = _messages.first;
    _messages
      ..clear()
      ..add(system);
    for (final m in replayHistory) {
      _messages.add({
        'role': m.isUser ? 'user' : 'assistant',
        'content': m.text,
      });
    }
    _pendingTools.clear();
    debugPrint('HfRemoteService: compacted (${replayHistory.length} replayed)');
  }

  @override
  Future<void> reset() async {
    _messages.clear();
    _pendingTools.clear();
    _sessionStarted = false;
  }

  @override
  Future<void> dispose() async {
    await reset();
  }

  Future<ModelResponse> _callApi() async {
    final body = <String, dynamic>{
      // `model:provider` syntax pins the provider per HF Inference Providers
      // routing — without it, the router auto-picks and may land on a
      // backend that returns empty for this model (see together for 31B).
      'model': '$model:$provider',
      'messages': _messages,
      'max_tokens': maxTokens,
      'temperature': temperature,
    };
    if (_tools.isNotEmpty) {
      body['tools'] = _tools;
      body['tool_choice'] = 'auto';
    }

    final response = await http
        .post(
          Uri.parse(endpoint),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(requestTimeout);

    if (response.statusCode != 200) {
      throw Exception(
        'HF Inference ${response.statusCode}: ${response.body}',
      );
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = json['choices'] as List<dynamic>?;
    if (choices == null || choices.isEmpty) {
      throw Exception('HF Inference: empty choices in response');
    }
    final msg = (choices.first as Map<String, dynamic>)['message']
        as Map<String, dynamic>;
    final toolCalls = msg['tool_calls'] as List<dynamic>?;
    final content = (msg['content'] as String?) ?? '';

    // Append the assistant turn verbatim — including tool_calls, since the
    // next user turn (with role:tool replies) needs those ids to match.
    final assistantMsg = <String, dynamic>{
      'role': 'assistant',
      'content': content,
    };
    if (toolCalls != null && toolCalls.isNotEmpty) {
      assistantMsg['tool_calls'] = toolCalls;
    }
    _messages.add(assistantMsg);

    if (toolCalls != null && toolCalls.isNotEmpty) {
      final calls = <FunctionCallResponse>[];
      for (final raw in toolCalls) {
        final tc = raw as Map<String, dynamic>;
        final id = tc['id'] as String;
        final fn = tc['function'] as Map<String, dynamic>;
        final name = fn['name'] as String;
        final argsRaw = fn['arguments'];
        final args = _parseArgs(argsRaw);
        _pendingTools.add(_PendingToolCall(id, name));
        calls.add(FunctionCallResponse(name: name, args: args));
      }
      if (calls.length == 1) return calls.first;
      return ParallelFunctionCallResponse(calls: calls);
    }

    return TextResponse(content);
  }

  Map<String, dynamic> _toolToOpenAi(Tool t) => {
        'type': 'function',
        'function': {
          'name': t.name,
          'description': t.description,
          // `t.parameters` is already JSON Schema (object/properties/required)
          // matching what flutter_gemma uses internally — pass through.
          'parameters': t.parameters,
        },
      };

  /// `dispatchTool` results arrive as `{'result': '<string>'}`. Some models
  /// emit tool replies expecting a string body; others tolerate JSON. Pass
  /// the inner string through when shaped that way, otherwise re-encode.
  String _flattenResult(Map<String, dynamic> result) {
    final value = result['result'];
    if (value is String) return value;
    return jsonEncode(result);
  }

  /// HF returns `arguments` as a stringified JSON blob. Some providers send
  /// it pre-parsed as a Map. Handle both.
  Map<String, dynamic> _parseArgs(Object? raw) {
    if (raw == null) return const {};
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String) {
      if (raw.trim().isEmpty) return const {};
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (e) {
        debugPrint('HfRemoteService: bad tool args JSON: $e');
      }
    }
    return const {};
  }
}

class _PendingToolCall {
  _PendingToolCall(this.id, this.name);

  final String id;
  final String name;
}
