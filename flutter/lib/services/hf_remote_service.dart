import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:http/http.dart' as http;

import '../agent/chat_flow.dart' show parseGemma4ToolCalls;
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
    debugPrint(
      'HfRemoteService: tool $toolName result="${content.length > 200 ? "${content.substring(0, 200)}…" : content}"',
    );
    final idx = _pendingTools.indexWhere((p) => p.name == toolName);
    final pending = idx >= 0 ? _pendingTools.removeAt(idx) : null;
    final id = pending?.id ?? 'call_anon_${_messages.length}';

    // Two protocols depending on how the assistant turn was framed:
    //
    // (1) Real OpenAI `tool_calls` from the provider (novita, auto when it
    //     routes there) — feed back as `role: tool`. This is what HF docs
    //     describe, and what providers that post-process Gemma 4's wire
    //     format actually accept.
    //
    // (2) Fallback envelope parsed locally because the provider streamed
    //     `<|tool_call>...<tool_call|>` as plain text (featherless-ai
    //     verified 2026-05-13) — `role: tool` triggers HF/featherless 503
    //     because there's no matching structured `tool_calls` array in the
    //     prior assistant turn. Instead, append the tool result inline to
    //     that assistant turn using Gemma's own `<|tool_response>` token
    //     format. featherless echoes it back as continuation context the
    //     model can read, and the next API call returns a normal assistant
    //     reply that quotes the tool data.
    final isFallback = pending?.isFallback ?? false;
    if (isFallback && _messages.isNotEmpty) {
      final last = _messages.last;
      if (last['role'] == 'assistant') {
        final existing = (last['content'] as String?) ?? '';
        // Re-frame the assistant turn as plain-content (drop the synthetic
        // tool_calls array we attached for symmetry) and inline the result.
        last.remove('tool_calls');
        last['content'] = '$existing\n<|tool_response>$toolName: $content<tool_response|>';
      }
    } else {
      _messages.add({
        'role': 'tool',
        'tool_call_id': id,
        'name': toolName,
        'content': content,
      });
    }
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
  Future<ModelResponse> sendPrecalledTool({
    required String userText,
    required String toolName,
    required Map<String, dynamic> toolArgs,
    required String toolResult,
  }) async {
    final resultText = _flattenResult({'result': toolResult});
    debugPrint(
      'HfRemoteService: precalled tool $toolName result="${resultText.length > 200 ? "${resultText.substring(0, 200)}…" : resultText}"',
    );
    // Push a synthetic user turn — the patient effectively "asked", even if
    // the UI affordance was a button. Without it the LLM has no anchor for
    // what to reply to.
    _messages.add({'role': 'user', 'content': userText});
    // Synthesize a single assistant turn that already contains both the
    // Gemma 4 tool-call envelope AND the tool-response envelope inline,
    // matching the featherless fallback protocol. The next API call sees
    // a coherent "we already called the tool, here's the result, now
    // produce prose" history and replies with the warm/personalized
    // sentence — no decide-and-call round trip.
    final argBody = toolArgs.entries
        .map((e) => '${e.key}:${_gemma4Quote(e.value)}')
        .join(',');
    _messages.add({
      'role': 'assistant',
      'content': '<|tool_call>call:$toolName{$argBody}<tool_call|>\n'
          '<|tool_response>$toolName: $resultText<tool_response|>',
    });
    return _callApi();
  }

  /// Format a value for Gemma 4's tool-call envelope. Strings get the
  /// `<|"|>...<|"|>` quoting; primitives are left bare. Mirrors what the
  /// model itself emits, so the synthetic call shape is indistinguishable
  /// from a real one.
  String _gemma4Quote(dynamic value) {
    if (value is bool || value is num) return value.toString();
    return '<|"|>${value.toString()}<|"|>';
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

    // featherless-ai occasionally returns a transient 503 (HTML error page,
    // not a real API failure) on otherwise-valid requests, especially on
    // tool-result followups. One retry after a short backoff usually clears
    // it. 5xx is the only retryable class; 4xx means the body is wrong and
    // retrying won't help.
    http.Response? response;
    final encodedBody = jsonEncode(body);
    for (var attempt = 0; attempt < 2; attempt++) {
      response = await http
          .post(
            Uri.parse(endpoint),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: encodedBody,
          )
          .timeout(requestTimeout);
      if (response.statusCode == 200) break;
      if (response.statusCode < 500 || attempt == 1) break;
      debugPrint(
        'HfRemoteService: ${response.statusCode} on attempt ${attempt + 1}, '
        'retrying after 500ms',
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    if (response!.statusCode != 200) {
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

    // Some providers (featherless-ai verified 2026-05-13) don't post-process
    // Gemma 4's native `<|tool_call>...<tool_call|>` envelope into OpenAI
    // tool_calls — they return it as raw text. When the structured array is
    // empty but the envelope appears in the content, parse it locally with
    // the same regex `chat_flow` uses on the on-device path.
    final fallbackCalls = (toolCalls == null || toolCalls.isEmpty) &&
            content.contains('<|tool_call>')
        ? parseGemma4ToolCalls(content)
        : const <FunctionCallResponse>[];
    debugPrint(
      'HfRemoteService: response tool_calls='
      '${(toolCalls ?? const []).map((c) => (c['function'] as Map)['name']).toList()} '
      'fallback=${fallbackCalls.map((c) => c.name).toList()} '
      'content="${content.length > 120 ? "${content.substring(0, 120)}…" : content}"',
    );

    // Append the assistant turn.
    //   - Structured tool_calls (novita/auto) → include the array so the next
    //     `role: tool` followup can match by id.
    //   - Fallback envelope (featherless) → keep the raw `<|tool_call>...`
    //     in content; `sendToolResponse` will inline the `<|tool_response>`
    //     against this same message. Don't attach a synthesized tool_calls
    //     array — featherless 503s on `role: tool` followups even when the
    //     prior assistant turn has matching ids (verified 2026-05-13).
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

    if (fallbackCalls.isNotEmpty) {
      for (var i = 0; i < fallbackCalls.length; i++) {
        _pendingTools.add(
          _PendingToolCall(
            'call_fb_${_messages.length}_$i',
            fallbackCalls[i].name,
            isFallback: true,
          ),
        );
      }
      if (fallbackCalls.length == 1) return fallbackCalls.first;
      return ParallelFunctionCallResponse(calls: fallbackCalls);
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
  _PendingToolCall(this.id, this.name, {this.isFallback = false});

  final String id;
  final String name;
  // True when the call came from the local `<|tool_call>` envelope parser
  // because the provider didn't return structured `tool_calls`. The result
  // followup has to use Gemma's `<|tool_response>` inline format instead of
  // `role: tool`, see `sendToolResponse`.
  final bool isFallback;
}
