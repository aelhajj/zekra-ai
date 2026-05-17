import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../services/llm_service.dart';
import '../services/notification_service.dart';
import 'prompt_loader.dart';
import 'tools.dart';
import 'validation.dart';

// Bumped from 3→5 to give the model headroom for the 2-retry recovery loop:
// hop 0 = original tool call, hops 1-2 = stricter-nudge retries on prose-only
// false-success, hops 3-4 = the model's corrected re-call(s) of the tool.
const maxHops = 5;

/// Trim flutter_gemma's `_modelHistory` every N turns to keep the LiteRT
/// executor's working set from drifting into mis-sampled token scripts.
const compactEveryTurns = 6;

const slimHistoryCap = 60;

const _toolDispatchTimeoutDefault = Duration(seconds: 5);
const _toolDispatchTimeoutCamera = Duration(seconds: 90);

Duration _timeoutFor(String toolName) =>
    toolName == 'whos_with_me'
        ? _toolDispatchTimeoutCamera
        : _toolDispatchTimeoutDefault;

String get _emptyReplyFallback =>
    PromptLoader.instance.prompt('empty_reply_fallback');

class ChatAgent {
  final ZekraStore store;
  final LlmService gemma;
  final HelpProtocolState helpState;
  final OverdueAlertRegistry overdueAlerts;

  String caregiverPhone;
  String caregiverName;

  /// Patient's distance from home in kilometres, refreshed per-send.
  /// Null when GPS is unavailable or permission was denied.
  double? distanceFromHomeKm;

  String? currentLocation;

  Future<IdentificationOutcome> Function()? identifyFromCamera;

  /// Test-only short-circuit map: when set, dispatcher returns the literal
  /// string instead of running the real tool.
  Map<String, String>? toolOverrides;

  void Function()? showCapabilities;

  /// Rebuilds a fresh [LlmService] session; invoked on detected KV-cache
  /// crash. Without it a crash strands the chat until force-stop.
  Future<void> Function()? recreateSession;

  final List<Message> _slimHistory = [];

  final ToolAttachmentSink _attachments = ToolAttachmentSink();

  List<ToolAttachment> lastAttachments = const [];

  int _turnCount = 0;

  bool get hasHistory => _slimHistory.isNotEmpty;

  Future<void> _busy = Future.value();

  ChatAgent({
    required this.store,
    required this.gemma,
    this.caregiverPhone = '',
    this.caregiverName = '',
    this.distanceFromHomeKm,
    this.currentLocation,
    this.identifyFromCamera,
    HelpProtocolState? helpState,
    OverdueAlertRegistry? overdueAlerts,
  })  : helpState = helpState ?? HelpProtocolState(),
        overdueAlerts = overdueAlerts ?? OverdueAlertRegistry();

  void resetSession({String? caregiverPhone, String? caregiverName}) {
    helpState.reset();
    overdueAlerts.reset();
    _slimHistory.clear();
    _attachments.clear();
    lastAttachments = const [];
    _turnCount = 0;
    _busy = Future.value();
    if (caregiverPhone != null) this.caregiverPhone = caregiverPhone;
    if (caregiverName != null) this.caregiverName = caregiverName;
  }

  /// Dispatches [toolName] directly, then asks the LLM only for prose
  /// follow-up — skips the "decide which tool" round-trip for UI affordances.
  Future<String> invokeTool({
    required String userText,
    required String toolName,
    Map<String, dynamic> toolArgs = const {},
  }) async {
    final previous = _busy;
    final completer = Completer<void>();
    _busy = completer.future;
    try {
      await previous;
      _attachments.clear();
      lastAttachments = const [];
      String toolResult;
      try {
        toolResult = await dispatchTool(
          toolName,
          Map<String, dynamic>.from(toolArgs),
          store,
          helpState: helpState,
          overdueAlerts: overdueAlerts,
          caregiverPhone: caregiverPhone,
          caregiverName: caregiverName,
          distanceFromHomeKm: distanceFromHomeKm,
          currentLocation: currentLocation,
          identifyFromCamera: identifyFromCamera,
          showCapabilities: showCapabilities,
          attachments: _attachments,
          scheduler: NotificationService.instance,
        ).timeout(_timeoutFor(toolName));
      } on TimeoutException {
        toolResult = "Tool '$toolName' didn't finish in time. "
            'Reply briefly and ask the patient to try again.';
      }
      toolResult = sanitizeToolResult(toolResult);
      lastAttachments = _attachments.items;
      final response = await gemma.sendPrecalledTool(
        userText: userText,
        toolName: toolName,
        toolArgs: toolArgs,
        toolResult: toolResult,
      );
      final text = validateResponse(_textOf(response)).sanitizedText;
      _slimHistory.add(Message.text(text: userText, isUser: true));
      _slimHistory.add(Message(text: text, isUser: false));
      _turnCount++;
      completer.complete(_runCompactIfDue());
      return text;
    } catch (e) {
      completer.complete();
      rethrow;
    }
  }

  Future<String> send(String userText) async {
    final previous = _busy;
    final completer = Completer<void>();
    _busy = completer.future;
    try {
      await previous;
      final text = await _sendWithRecovery(userText);
      completer.complete(_runCompactIfDue());
      return text;
    } catch (e) {
      completer.complete();
      rethrow;
    }
  }

  Future<String> _sendWithRecovery(String userText) async {
    try {
      return await _sendOnce(userText);
    } catch (e) {
      if (!_isKvCacheCrash(e) || recreateSession == null) rethrow;
      debugPrint(
        'ChatAgent: KV cache crash detected, resetting session and retrying. '
        'Cause: $e',
      );
      await gemma.reset();
      await recreateSession!();
      _slimHistory.clear();
      _turnCount = 0;
      return await _sendOnce(userText);
    }
  }

  Future<String> _sendOnce(String userText) async {
    // Day-roll: stops yesterday's mentions from suppressing this morning's
    // dose alerts after a session that crossed midnight.
    overdueAlerts.dropEntriesOlderThanDay(DateTime.now());

    _attachments.clear();
    lastAttachments = const [];

    var response = await gemma.send(userText);
    response = await _resolveToolCalls(response);
    final text = validateResponse(_textOf(response)).sanitizedText;

    // Silent KV-cache corruption: mixed-script reply (e.g. English head,
    // Thai tail) means cache is poisoned but flutter_gemma returned success.
    // Reset so the NEXT turn isn't generated against the bad cache.
    if (looksLikeCorruptedResponse(text) && recreateSession != null) {
      debugPrint(
        'ChatAgent: detected KV-cache corruption (script drift) — '
        'resetting session and surfacing fallback. Raw reply: '
        '"${text.length > 200 ? "${text.substring(0, 200)}…" : text}"',
      );
      await gemma.reset();
      await recreateSession!();
      _slimHistory.clear();
      _turnCount = 0;
      lastAttachments = const [];
      return _emptyReplyFallback;
    }

    lastAttachments = _attachments.items;
    _recordTurn(userText, text);
    return text.isEmpty ? _emptyReplyFallback : text;
  }

  /// flutter_gemma wraps native LiteRT errors in plain `Exception`, so we
  /// substring-match the messages we know leave the session unusable.
  bool _isKvCacheCrash(Object error) {
    final message = error.toString();
    return message.contains('Failed to invoke the compiled model') ||
        message.contains('Stream error: INTERNAL') ||
        message.contains('llm_litert_compiled_model_executor');
  }

  void _recordTurn(String userText, String assistantText) {
    // Skip half-turns: recording only the user message would replay two
    // user messages in a row and break the gemma chat template.
    if (assistantText.isEmpty) return;
    _slimHistory.add(Message.text(text: userText, isUser: true));
    _slimHistory.add(Message(text: assistantText, isUser: false));
    if (_slimHistory.length > slimHistoryCap) {
      _slimHistory.removeRange(0, _slimHistory.length - slimHistoryCap);
    }
    _turnCount++;
  }

  Future<void> _runCompactIfDue() async {
    if (_turnCount == 0 || _turnCount % compactEveryTurns != 0) return;
    final replay = List<Message>.from(_slimHistory);
    try {
      await gemma.compactHistory(replay);
    } catch (e) {
      debugPrint('chat_flow: compact failed (continuing): $e');
    }
  }

  /// Two-layer false-success guard: on recoverable-failure STEPs, the tool
  /// result is augmented (Layer 1); if the model's prose still lacks a `?`
  /// it gets up to two stricter retries (Layer 2), bounded by [maxHops].
  static const _maxRecoveryRetries = 2;

  Future<ModelResponse> _resolveToolCalls(ModelResponse initial) async {
    var response = initial;
    String? pendingRecoveryTool;
    int retriesUsed = 0;

    for (var hop = 0; hop < maxHops; hop++) {
      final calls = _extractCalls(response);

      if (calls.isEmpty) {
        if (pendingRecoveryTool != null && retriesUsed < _maxRecoveryRetries) {
          final text = response is TextResponse ? response.token : '';
          if (!_looksLikeClarification(text)) {
            retriesUsed += 1;
            debugPrint(
              'chat_flow: model stated prose without clarification after '
              'recoverable failure on $pendingRecoveryTool — forcing retry '
              '$retriesUsed/$_maxRecoveryRetries with stricter nudge',
            );
            final nudge = sanitizeToolResult(_strictRecoveryNudge);
            response = await gemma.sendToolResponse(
              pendingRecoveryTool,
              {'result': nudge},
            );
            continue;
          }
        }
        return response;
      }

      pendingRecoveryTool = null;
      ModelResponse? next;
      for (final call in calls) {
        String raw;
        final override = toolOverrides?[call.name];
        if (override != null) {
          raw = override;
        } else {
          try {
            raw = await dispatchTool(
              call.name,
              Map<String, dynamic>.from(call.args),
              store,
              helpState: helpState,
              overdueAlerts: overdueAlerts,
              caregiverPhone: caregiverPhone,
              caregiverName: caregiverName,
              distanceFromHomeKm: distanceFromHomeKm,
              currentLocation: currentLocation,
              identifyFromCamera: identifyFromCamera,
              showCapabilities: showCapabilities,
              attachments: _attachments,
              scheduler: NotificationService.instance,
            ).timeout(_timeoutFor(call.name));
          } on TimeoutException {
            debugPrint(
              'chat_flow: tool ${call.name} timed out after '
              '${_timeoutFor(call.name).inSeconds}s',
            );
            raw =
                "Tool '${call.name}' didn't finish in time. "
                'Reply briefly and ask the patient to try again.';
          }
        }
        final sanitized = sanitizeToolResult(raw);
        if (recoverableFailureStep(sanitized) != null) {
          pendingRecoveryTool = call.name;
        }
        final augmented = augmentIfRecoverableFailure(sanitized);
        next = await gemma.sendToolResponse(call.name, {'result': augmented});
      }
      response = next ?? response;
    }
    return response;
  }

  /// Stronger than `text.contains('?')` — a reply like "I set the reminder,
  /// ok?" contains a `?` but is still false-success. Real clarification asks
  /// for missing info (a question fragment matters more than a polite tag).
  bool _looksLikeClarification(String text) {
    if (!text.contains('?')) return false;
    final lower = text.toLowerCase();
    // False-success signatures override the question mark
    const falseSuccessMarkers = [
      'set the reminder', 'set a reminder',
      'logged', 'noted', 'recorded', 'marked', 'saved',
      'i\'ve added', 'i have added', 'i\'ve set', 'i have set',
      'i\'ve put', 'i have put', 'i\'ve noted', 'i have noted',
      'done.', 'all set',
    ];
    for (final m in falseSuccessMarkers) {
      if (lower.contains(m)) return false;
    }
    // Real clarification words near the question mark
    const clarifyWords = [
      'what time', 'which one', 'do you mean', 'what was',
      'who is', 'who are', 'when', 'how much', 'how many',
      'could you', 'can you tell', 'did you mean', 'were you',
    ];
    for (final w in clarifyWords) {
      if (lower.contains(w)) return true;
    }
    // Lone "?" at the end with no false-success marker — accept conservatively
    return true;
  }

  static String get _strictRecoveryNudge =>
      PromptLoader.instance.prompt('strict_recovery_nudge');

  /// Model emits `<|tool_call>...<tool_call|>` envelope strings as plain
  /// text (SFT-trained format). Parse them out ourselves; the SDK's
  /// FunctionCallResponse branch is kept for portability with canonical
  /// models if we ever ship one.
  List<FunctionCallResponse> _extractCalls(ModelResponse response) {
    if (response is FunctionCallResponse) return [response];
    if (response is ParallelFunctionCallResponse) return response.calls;
    if (response is TextResponse) {
      final cleaned =
          response.token.replaceAll(_gemma4ThoughtChannelPattern, '');
      return parseGemma4ToolCalls(cleaned);
    }
    return const [];
  }

  String _textOf(ModelResponse response) {
    if (response is TextResponse) {
      var stripped = response.token.replaceAll(_gemma4ToolCallPattern, '');
      stripped = stripped.replaceAll(_gemma4LenientToolCallPattern, '');
      stripped = stripped.replaceAll(_gemma4ThoughtChannelPattern, '');
      return stripped.trim();
    }
    return '';
  }
}

/// `<|tool_call>call:NAME{KEY:<|"|>VALUE<|"|>,...}<tool_call|>` —
/// note asymmetric open/close brackets.
final _gemma4ToolCallPattern = RegExp(
  r'<\|tool_call>\s*call:(\w+)\s*\{(.*?)\}\s*<tool_call\|>',
  dotAll: true,
);

/// Fallback for truncated calls: model emits the open marker then runs out
/// of tokens before the close. Better partial dispatch than envelope leak.
final _gemma4LenientToolCallPattern = RegExp(
  r'<\|tool_call>\s*call:(\w+)\s*(?:\{(.*?)(?:\}\s*<tool_call\|>|$))?',
  dotAll: true,
);

/// Gemma 4's string-quote token — opens AND closes (analogue of `"`).
const _gemma4StringQuote = '<|"|>';

/// Mirror of flutter_gemma's `ModelThinkingFilter.removeThinkingFromText` —
/// duplicated because `core/extensions.dart` isn't exported.
final _gemma4ThoughtChannelPattern = RegExp(
  r'<\|channel>thought\n.*?<channel\|>',
  dotAll: true,
);

@visibleForTesting
Map<String, dynamic> gemma4ArgsToMapForTesting(String raw) =>
    _gemma4ArgsToMap(raw);

List<FunctionCallResponse> parseGemma4ToolCalls(String text) {
  var matches = _gemma4ToolCallPattern.allMatches(text).toList();
  if (matches.isEmpty && text.contains('<|tool_call>')) {
    matches = _gemma4LenientToolCallPattern.allMatches(text).toList();
    if (matches.isNotEmpty) {
      debugPrint(
        'chat_flow: strict tool-call regex missed; lenient fallback recovered '
        '${matches.length} call(s) from truncated envelope',
      );
    }
  }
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
      final salvaged = _salvageGemma4Args(argsRaw);
      debugPrint(
        'chat_flow: strict args parse failed for "$name" ($e); '
        'salvaged ${salvaged.length} key(s): $salvaged',
      );
      calls.add(FunctionCallResponse(name: name, args: salvaged));
    }
  }
  return calls;
}

/// Wrapper keys the model echoes around the real args (JSON-Schema /
/// other-ecosystem convention leakage); peel until flat key:value remains.
const _argWrapperKeys = {
  'properties',
  'arguments',
  'args',
  'parameters',
  'params',
};

const _schemaNoiseKeys = {
  'type',
  'kind',
  'required',
  'additionalProperties',
  r'$schema',
  'description',
};

Map<String, dynamic> _gemma4ArgsToMap(String raw) {
  if (raw.trim().isEmpty) return const {};
  // Walk segments split by `<|"|>` so key-quoting only runs OUTSIDE string
  // literals. Naively swapping `<|"|>` for `"` first lets the key-quoting
  // regex match inner colons (e.g. `Grocery list: milk` → quotes `list:` as
  // a key and breaks the JSON). Verified on-device 2026-05-15.
  final segments = raw.split(_gemma4StringQuote);
  final buffer = StringBuffer();
  for (var i = 0; i < segments.length; i++) {
    if (i.isOdd) {
      final escaped =
          segments[i].replaceAll(r'\', r'\\').replaceAll('"', r'\"');
      buffer
        ..write('"')
        ..write(escaped)
        ..write('"');
    } else {
      buffer.write(
        segments[i].replaceAllMapped(
          RegExp(r'(?<![\w"])([a-zA-Z_]\w*)\s*:'),
          (m) => '"${m.group(1)}":',
        ),
      );
    }
  }
  var jsonish = buffer.toString();
  // Defensive: wrap unquoted non-scalar values that slip through without the
  // `<|"|>` envelope (rare on-device wire glitches). The negative-lookahead
  // consumes whitespace then rejects already-quoted / array / object /
  // keyword starts — `\s*["\[{]` inside the lookahead closes the loophole
  // where the engine backtracked `\s*` to zero and then re-quoted an
  // already-quoted value (regression introduced when the segment-walk
  // rewrite landed).
  jsonish = jsonish.replaceAllMapped(
    RegExp(
      r'":\s*(?!\s*(?:["\[{]|true\b|false\b|null\b|-?\d))([^,}\]]+?)(?=\s*(?:[,}\]]|$))',
    ),
    (m) {
      final value = m.group(1)!.trim();
      final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
      return '":"$escaped"';
    },
  );
  jsonish = jsonish.replaceAll(RegExp(r',(\s*[}\]])'), r'$1');
  final decoded = jsonDecode('{$jsonish}');
  final map = Map<String, dynamic>.from(decoded as Map);
  return _normalizeArgsShape(map);
}

Map<String, dynamic> _normalizeArgsShape(Map<String, dynamic> input) {
  var current = input;
  for (var depth = 0; depth < 8; depth++) {
    Map<String, dynamic>? next;
    for (final key in _argWrapperKeys) {
      final value = current[key];
      if (value is Map) {
        next = Map<String, dynamic>.from(value);
        break;
      }
    }
    if (next == null) break;
    current = next;
  }
  current.removeWhere((k, _) => _schemaNoiseKeys.contains(k));
  return current;
}

@visibleForTesting
Map<String, dynamic> normalizeArgsShapeForTesting(Map<String, dynamic> input) =>
    _normalizeArgsShape(input);

/// Best-effort salvage when [_gemma4ArgsToMap] throws. Pulls each
/// `key:<|"|>value<|"|>` pair (or `key:value` for bool/number) out of [raw]
/// independently so a single truncated value doesn't sink the whole call.
/// Returns whatever it could recover; an empty map is fine — most tools
/// accept all-optional args.
///
/// Drops [_schemaNoiseKeys] (`type`, `kind`, `required`, …) so a string
/// like `kind:<|"|>object<|"|>` doesn't end up posing as a real arg. Drops
/// [_argWrapperKeys] too — the regex walks the *whole* raw body so a key
/// that happens to be `properties` is the JSON-Schema metadata noise, not
/// a real arg the model meant to pass through.
Map<String, dynamic> _salvageGemma4Args(String raw) {
  final out = <String, dynamic>{};

  bool isBogusKey(String key) =>
      _schemaNoiseKeys.contains(key) || _argWrapperKeys.contains(key);

  // Quoted strings. `<|"|>` opens AND closes; the closing token may be
  // missing in a truncated emission, so accept either an explicit close or
  // an `,` / `}` / end-of-string boundary.
  final stringPattern = RegExp(
    r'([a-zA-Z_]\w*)\s*:\s*<\|"\|>(.*?)(?:<\|"\|>|,|\}|$)',
    dotAll: true,
  );
  for (final m in stringPattern.allMatches(raw)) {
    final key = m.group(1);
    final value = m.group(2);
    if (key == null || key.isEmpty || value == null) continue;
    if (isBogusKey(key)) continue;
    out[key] = value;
  }

  // Bare scalars (booleans + numbers). Skip keys we already captured as
  // strings to avoid overwriting with a stray prefix.
  final scalarPattern = RegExp(
    r'([a-zA-Z_]\w*)\s*:\s*(true|false|-?\d+(?:\.\d+)?)\b',
  );
  for (final m in scalarPattern.allMatches(raw)) {
    final key = m.group(1);
    final value = m.group(2);
    if (key == null || value == null || out.containsKey(key)) continue;
    if (isBogusKey(key)) continue;
    if (value == 'true') {
      out[key] = true;
    } else if (value == 'false') {
      out[key] = false;
    } else {
      out[key] = num.tryParse(value) ?? value;
    }
  }

  return out;
}
