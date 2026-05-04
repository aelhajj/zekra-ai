import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../services/gemma_service.dart';
import 'tools.dart';
import 'validation.dart';

/// Max consecutive function calls per patient turn.
const maxHops = 3;

/// On-device chat agent. Owns the function-calling loop against `GemmaService`.
///
/// One patient turn:
///   send(userText) → response
///     while FunctionCallResponse (up to maxHops):
///       dispatch tool locally → sanitize → sendToolResponse
///     validate final TextResponse → return sanitized prose
///
/// Validation just redacts banned phrases via regex and returns the cleaned
/// text. We don't ask the model to retry — that doubles cache pressure and
/// re-injects the banned phrases into the KV history, which primes the model
/// to repeat them.
///
/// Owns a [HelpProtocolState] so the `get_help` 3-step ramp survives across
/// turns within the session. Call [resetSession] when the chat is restarted.
class ChatAgent {
  final ZekraStore store;
  final GemmaService gemma;
  final HelpProtocolState helpState;

  /// Caregiver phone read into `get_help` step 3. Pull from
  /// `PatientProfileEntity.caregiverPhone` at session-start time.
  String caregiverPhone;

  /// Patient's distance from home in kilometres, refreshed from the GPS
  /// service just before each `send`. Drives the `STEP=map_home` branch in
  /// the `get_help` dispatcher when the patient is close-but-disoriented.
  /// Null when GPS is unavailable or permission was denied — dispatcher
  /// falls back to the verbal ramp.
  double? distanceFromHomeKm;

  /// Patient's current location label (e.g. `Home`, `Doctor's Office`), or
  /// `'unknown'` / null when no Place matched. Refreshed per-send from
  /// `LocationService.inferLocation()`. Drives the `where_am_i` dispatcher.
  String? currentLocation;

  /// Camera + face-search hook the `whos_with_me` tool dispatches. The chat
  /// tab supplies this — it owns the ImagePicker and the embed/search call.
  /// Null in non-UI contexts (warm-up turn, tests) — dispatcher returns
  /// `STEP=unavailable` rather than crashing.
  Future<IdentificationOutcome> Function()? identifyFromCamera;

  ChatAgent({
    required this.store,
    required this.gemma,
    this.caregiverPhone = '',
    this.distanceFromHomeKm,
    this.currentLocation,
    this.identifyFromCamera,
    HelpProtocolState? helpState,
  }) : helpState = helpState ?? HelpProtocolState();

  /// Reset per-conversation state. Call when starting a fresh Gemma session
  /// so a returning patient gets the gentle help ramp again.
  void resetSession({String? caregiverPhone}) {
    helpState.reset();
    if (caregiverPhone != null) this.caregiverPhone = caregiverPhone;
  }

  Future<String> send(String userText) async {
    var response = await gemma.send(userText);
    response = await _resolveToolCalls(response);
    return validateResponse(_textOf(response)).sanitizedText;
  }

  /// Drain any FunctionCallResponse / ParallelFunctionCallResponse by
  /// dispatching tools locally and feeding results back to the model.
  ///
  /// Returns a response guaranteed to be a TextResponse (or an empty one if
  /// we hit the hop cap without the model converging on prose).
  Future<ModelResponse> _resolveToolCalls(ModelResponse initial) async {
    var response = initial;
    for (var hop = 0; hop < maxHops; hop++) {
      final calls = _extractCalls(response);
      if (calls.isEmpty) return response;

      ModelResponse? next;
      for (final call in calls) {
        final raw = await dispatchTool(
          call.name,
          Map<String, dynamic>.from(call.args),
          store,
          helpState: helpState,
          caregiverPhone: caregiverPhone,
          distanceFromHomeKm: distanceFromHomeKm,
          currentLocation: currentLocation,
          identifyFromCamera: identifyFromCamera,
        );
        final sanitized = sanitizeToolResult(raw);
        next = await gemma.sendToolResponse(call.name, {'result': sanitized});
      }
      response = next ?? response;
    }
    return response;
  }

  /// Pull tool calls out of any response shape we know about.
  ///
  /// flutter_gemma 0.14.0's `JsonFunctionCallFormat` only matches Gemma 3-style
  /// `<tool_code>JSON</tool_code>` blocks, so when Gemma 4 IT emits its native
  /// `<|tool_call>call:NAME{...}<tool_call|>` format the framework wraps it in
  /// a plain `TextResponse` and our agent never sees a structured call. We
  /// reach into the raw text here and synthesize `FunctionCallResponse`s so
  /// the existing tool dispatcher loop just works.
  ///
  /// TODO(post-hackathon): contribute this upstream as the FFI-side structured
  /// receive path on flutter_gemma — the C++ runtime already parses tool calls
  /// using the bundle's embedded jinja, the Dart side just doesn't read them.
  List<FunctionCallResponse> _extractCalls(ModelResponse response) {
    if (response is FunctionCallResponse) return [response];
    if (response is ParallelFunctionCallResponse) return response.calls;
    if (response is TextResponse) return _parseGemma4ToolCalls(response.token);
    return const [];
  }

  String _textOf(ModelResponse response) {
    if (response is TextResponse) {
      // Strip any tool-call markers so they don't leak into the user-visible
      // reply if the loop bottoms out without all of them being dispatched.
      final stripped = response.token.replaceAll(_gemma4ToolCallPattern, '').trim();
      return stripped;
    }
    return '';
  }
}

/// Matches Gemma 4 IT's native function-call wire format:
///
///   <|tool_call>call:NAME{KEY:<|"|>VALUE<|"|>,...}<tool_call|>
///
/// Asymmetric brackets — open is `<|tool_call>`, close is `<tool_call|>`.
/// Empty-arg calls render as `<|tool_call>call:NAME{}<tool_call|>`.
final _gemma4ToolCallPattern = RegExp(
  r'<\|tool_call>\s*call:(\w+)\s*\{(.*?)\}\s*<tool_call\|>',
  dotAll: true,
);

/// Gemma 4's string-quote token. Both opens and closes a string literal —
/// `<|"|>foo<|"|>` is the analogue of `"foo"`.
const _gemma4StringQuote = '<|"|>';

/// Parse every `<|tool_call>...<tool_call|>` occurrence in `text` into
/// `FunctionCallResponse`s. Returns an empty list when no matches.
List<FunctionCallResponse> _parseGemma4ToolCalls(String text) {
  final matches = _gemma4ToolCallPattern.allMatches(text).toList();
  if (matches.isEmpty) return const [];

  final calls = <FunctionCallResponse>[];
  for (final match in matches) {
    final name = match.group(1);
    final argsRaw = match.group(2) ?? '';
    if (name == null || name.isEmpty) continue;
    try {
      final args = _gemma4ArgsToMap(argsRaw);
      calls.add(FunctionCallResponse(name: name, args: args));
    } catch (e) {
      debugPrint('chat_flow: Gemma4 tool-call parse failed for "$name": $e');
    }
  }
  return calls;
}

/// Convert a Gemma 4 arg body to a `Map<String, dynamic>`.
///
/// Body shape: `key:<|"|>val<|"|>,key:42,key:true`.
/// Strategy: replace `<|"|>` with `"`, wrap bare keys in quotes, then JSON
/// decode. Cheap and tolerant — handles strings, numbers, and booleans
/// without writing a hand-rolled tokenizer.
Map<String, dynamic> _gemma4ArgsToMap(String raw) {
  if (raw.trim().isEmpty) return const {};
  // 1. Replace Gemma 4's string-quote token with a regular ASCII quote.
  var jsonish = raw.replaceAll(_gemma4StringQuote, '"');
  // 2. Wrap bare identifier keys in quotes: `key:` → `"key":`.
  jsonish = jsonish.replaceAllMapped(
    RegExp(r'(?<![\w"])([a-zA-Z_]\w*)\s*:'),
    (m) => '"${m.group(1)}":',
  );
  final decoded = jsonDecode('{$jsonish}');
  return Map<String, dynamic>.from(decoded as Map);
}
