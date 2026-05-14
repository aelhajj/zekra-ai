import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../services/llm_service.dart';
import '../services/notification_service.dart';
import 'tools.dart';
import 'validation.dart';

/// Max consecutive function calls per patient turn.
const maxHops = 3;

/// Compact the KV cache every N completed patient turns. Each tool-using turn
/// adds 4 messages to flutter_gemma's `_modelHistory` (user + tool-call
/// envelope + tool response + assistant text), worth ~200-300 tokens of
/// plumbing. Compacting every 6 turns keeps the recent window full-fidelity
/// (tool calls visible to the model for follow-up coherence) while older
/// turns get trimmed to user + final-assistant prose only.
///
/// Lowered from 8 → 6 after seeing mid-stream script-drift corruption
/// ("KV-cache contamination producing a Thai tail on an English reply")
/// land at modest turn counts. The earlier compact lets the cache breathe
/// before the LiteRT executor's working set grows enough to mis-sample.
const compactEveryTurns = 6;

/// Cap on slim history we replay. ~30 turns of user+assistant prose at ~50
/// tokens each = ~3000 tokens, well under the 4096 cache. A patient session
/// long enough to overflow this is itself an exception; older turns drop.
const slimHistoryCap = 60;

/// Per-tool wall-clock budget. Pure-data tools (`make_note`, `lookup`,
/// `today_summary`, `check_meds`, `tell_me_about`, `where_am_i`, `get_help`,
/// `create_reminder`) are ObjectBox queries and pure dispatchers — sub-100ms
/// in practice; 5 s is generous and bounds a misbehaving query.
///
/// `whos_with_me` is the outlier: it waits on a human (camera capture) plus
/// runs the face embedder, so realistically takes 5–40 s. 90 s caps the
/// "patient walked away with the camera open" failure mode without cancelling
/// a slow-but-honest tap.
const _toolDispatchTimeoutDefault = Duration(seconds: 5);
const _toolDispatchTimeoutCamera = Duration(seconds: 90);

Duration _timeoutFor(String toolName) =>
    toolName == 'whos_with_me'
        ? _toolDispatchTimeoutCamera
        : _toolDispatchTimeoutDefault;

/// Friendly fallback when the model returns no usable prose for a turn —
/// hits the hop cap, drops only tool-call envelopes, or streams an empty
/// reply. Phrased as a gentle re-prompt so the patient just tries again
/// rather than seeing a blank assistant bubble.
const _emptyReplyFallback =
    "Let me think on that one — could you say it again?";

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
/// Concurrency: every call to [send] chains itself onto the previous turn so
/// the underlying flutter_gemma chat session, the slim history, and any
/// in-flight compact only see one in-flight turn at a time. A fast-typing
/// patient (or a synthetic "Who's with me?" send while the camera capture
/// is still resolving) cannot interleave two turns against the LiteRT
/// executor.
///
/// Owns a [HelpProtocolState] and an [OverdueAlertRegistry] so the
/// `get_help` 3-step ramp and the medication-overdue cooldown both survive
/// across turns within the session. Call [resetSession] when the chat is
/// restarted.
class ChatAgent {
  final ZekraStore store;
  final LlmService gemma;
  final HelpProtocolState helpState;
  final OverdueAlertRegistry overdueAlerts;

  /// Caregiver phone read into `get_help` step 3. Pull from
  /// `PatientProfileEntity.caregiverPhone` at session-start time.
  String caregiverPhone;

  /// Caregiver display name surfaced on the tap-to-call button when
  /// `STEP=caregiver` fires. Empty falls back to "your caregiver" in the
  /// card; the dispatcher passes both through to [getHelpStep] and the
  /// attachment carries them to the chat UI.
  String caregiverName;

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

  /// Test-only short-circuit map. When `toolOverrides[name]` exists, the
  /// dispatcher returns that literal string instead of running the real tool.
  /// Drives the macOS DDS harness in `scripts/macos_chat_harness.py` through
  /// the agent's full pipeline (compact + timeout + validation) without
  /// invoking camera/GPS/notification side effects. Always null in
  /// production — set explicitly per-scenario.
  Map<String, String>? toolOverrides;

  /// Called by the `functionalities` tool dispatcher to trigger the
  /// capabilities card in the patient chat UI. Null outside of the UI
  /// (tests, macOS harness) — the tool still returns `STEP=shown` but
  /// nothing renders, which is the correct behaviour for non-visual contexts.
  void Function()? showCapabilities;

  /// UI-supplied callback that rebuilds a fresh [LlmService] session with
  /// the current systemInstruction + tools. The agent calls this when it
  /// detects a fatal LiteRT failure (`Failed to invoke the compiled model`)
  /// and then retries the user's turn once. Without this hook a KV-cache
  /// crash strands the chat until the patient force-stops the app.
  Future<void> Function()? recreateSession;

  /// User messages + final assistant prose, in order — the slim history
  /// replayed on compact. Tool-call envelopes and tool responses are
  /// deliberately omitted (recent ones live in `gemma._chat._modelHistory`
  /// for the next few turns; on compact, they're trimmed entirely).
  final List<Message> _slimHistory = [];

  /// UI-only attachment sink. Tool dispatchers (today: only `tell_me_about`
  /// on single-match branches) push entries here during a turn; the chat
  /// UI reads [lastAttachments] after [send] settles. The model never sees
  /// these — they ride a parallel rail purely so the bubble can render a
  /// gallery without bloating the KV cache.
  final ToolAttachmentSink _attachments = ToolAttachmentSink();

  /// Attachments produced during the most recent completed [send]. Cleared
  /// at the start of every turn so a stale gallery never re-attaches.
  List<ToolAttachment> lastAttachments = const [];

  /// Completed patient turns since session start. Drives the compact trigger.
  int _turnCount = 0;

  /// True when this agent has *replayable* history beyond the warm-up — i.e.
  /// the patient has had an actual exchange in this session. ChatTab uses
  /// this to decide whether to force a fresh session on open: a fresh
  /// `ChatTab` showing an empty UI while Gemma still holds prior turns in
  /// its KV cache is the bug ("where are my keys" gets a confident answer
  /// from cached context even when no `lookup` tool fired).
  bool get hasHistory => _slimHistory.isNotEmpty;

  /// Single-flight chain for [send]. Each new turn awaits this future before
  /// running, then publishes its own future (which itself completes only
  /// after the turn's compact, if any) onto the chain. Two overlapping
  /// `send()` calls thus run strictly back-to-back — the second never sees
  /// half-mutated `_slimHistory`/`_turnCount` and never races a compact's
  /// `clearHistory` against an in-flight `addQueryChunk`.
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

  /// Reset per-conversation state. Call when starting a fresh Gemma session
  /// so a returning patient gets the gentle help ramp again.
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

  /// Direct-action shortcut for unambiguous UI affordances (camera tile,
  /// "I need help" button, etc.). Dispatches [toolName] against the real
  /// store, then asks the LLM only for the prose follow-up — saves the
  /// usual "decide which tool to call" round-trip (~1-3s). The tool
  /// dispatch goes through the same `dispatchTool` path the agent uses
  /// for model-emitted calls, so guarded outcomes (STEP=empty_profile,
  /// STEP=unavailable, etc.) flow back to the model identically.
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
      // Wait for the previous turn (and its compact) to finish before
      // touching the session — overlapping `addQueryChunk` calls against
      // flutter_gemma's native chat are what we're trying to prevent.
      await previous;
      final text = await _sendWithRecovery(userText);
      // Hand the lock to the compact; the next `send()` will await the
      // compact's completion (or its no-op return) before starting.
      completer.complete(_runCompactIfDue());
      return text;
    } catch (e) {
      // On any failure (caller-visible or otherwise), release the lock
      // immediately so the chat doesn't deadlock the next turn.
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
      // Local agent state is now stale (slimHistory references a session
      // that no longer exists). Clear it so the post-recovery turn doesn't
      // try to compact against a fresh session that has no matching turns.
      _slimHistory.clear();
      _turnCount = 0;
      return await _sendOnce(userText);
    }
  }

  Future<String> _sendOnce(String userText) async {
    // Day-roll cleanup: a long-running session that crossed midnight
    // would otherwise tag this morning's missed dose as "ALREADY MENTIONED
    // 9 hours ago" because yesterday's mention is still in the registry.
    // Cheap (typically a no-op).
    overdueAlerts.dropEntriesOlderThanDay(DateTime.now());

    _attachments.clear();
    lastAttachments = const [];

    var response = await gemma.send(userText);
    response = await _resolveToolCalls(response);
    final text = validateResponse(_textOf(response)).sanitizedText;

    // Silent-corruption recovery: if the reply mixes scripts in a way no
    // patient turn ever does (e.g. an English head with a Thai tail), the
    // KV cache is poisoned. flutter_gemma still returned "success" so the
    // exception-based recovery path (_isKvCacheCrash) didn't fire. Reset
    // the session here so the NEXT turn isn't generated against the same
    // bad cache, and hand back the gentle fallback so the patient just
    // re-asks rather than seeing the gibberish.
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

  /// Recognizable KV-cache / runtime failure modes from flutter_gemma's
  /// LiteRT executor that leave the session unusable. Matched on
  /// substrings rather than exception types because flutter_gemma re-wraps
  /// native errors in plain `Exception`.
  bool _isKvCacheCrash(Object error) {
    final message = error.toString();
    return message.contains('Failed to invoke the compiled model') ||
        message.contains('Stream error: INTERNAL') ||
        message.contains('llm_litert_compiled_model_executor');
  }

  void _recordTurn(String userText, String assistantText) {
    // Skip half-turns: if the model didn't converge on prose (empty text),
    // recording just the user message would put two user messages in a row
    // on replay, breaking the gemma chat template. Skipping also means the
    // failed turn doesn't count toward the compact interval — fine, we'd
    // rather skew toward fewer compacts than malformed replays.
    if (assistantText.isEmpty) return;
    _slimHistory.add(Message.text(text: userText, isUser: true));
    _slimHistory.add(Message(text: assistantText, isUser: false));
    if (_slimHistory.length > slimHistoryCap) {
      _slimHistory.removeRange(0, _slimHistory.length - slimHistoryCap);
    }
    _turnCount++;
  }

  /// Run a compact if we just hit the interval, else no-op.
  ///
  /// Patched into the [_busy] chain after the patient receives their reply,
  /// so the user sees no extra latency, but the *next* [send] awaits this
  /// finishing before issuing any further `addQueryChunk` calls. A failed
  /// compact leaves the previous session intact (clearHistory either
  /// succeeds or throws before mutating shared state) — log + move on; the
  /// next interval will try again.
  Future<void> _runCompactIfDue() async {
    if (_turnCount == 0 || _turnCount % compactEveryTurns != 0) return;
    final replay = List<Message>.from(_slimHistory);
    try {
      await gemma.compactHistory(replay);
    } catch (e) {
      debugPrint('chat_flow: compact failed (continuing): $e');
    }
  }

  /// Drain any FunctionCallResponse / ParallelFunctionCallResponse by
  /// dispatching tools locally and feeding results back to the model.
  ///
  /// Returns a response guaranteed to be a TextResponse (or an empty one if
  /// we hit the hop cap without the model converging on prose).
  ///
  /// Failure-step guard: when a tool returns a recoverable-failure STEP
  /// (`unknown_med`, `unknown_reminder`, `duplicate_check`, …), the result
  /// fed back to the model is augmented with strict don't-claim-success
  /// instructions (Layer 1). If the model still responds with prose that
  /// has no question mark — i.e. a statement-shaped reply, which after a
  /// failed action is almost always a false success — we discard that
  /// response and force one extra hop with a stricter nudge (Layer 2).
  /// One retry per turn, bounded by the existing [maxHops] cap.
  Future<ModelResponse> _resolveToolCalls(ModelResponse initial) async {
    var response = initial;
    String? pendingRecoveryTool;
    bool retryConsumed = false;

    for (var hop = 0; hop < maxHops; hop++) {
      final calls = _extractCalls(response);

      // No tool call from the model. If the last tool returned a recoverable
      // failure and the prose doesn't include a clarifying question, force
      // one retry with a stricter nudge before accepting it as the answer.
      if (calls.isEmpty) {
        if (pendingRecoveryTool != null && !retryConsumed) {
          final text = response is TextResponse ? response.token : '';
          if (!_looksLikeClarification(text)) {
            retryConsumed = true;
            debugPrint(
              'chat_flow: model stated prose without clarification after '
              'recoverable failure on $pendingRecoveryTool — forcing one '
              'retry with stricter nudge',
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
            raw = "Tool '${call.name}' didn't finish in time. "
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

  /// A clarification reply must end-user-acceptably loop control back to the
  /// patient. A `?` is a coarse but reliable proxy — every other response
  /// shape (statement, false success, "OK I did it") fails this check, which
  /// is what we want after a recoverable failure.
  bool _looksLikeClarification(String text) => text.contains('?');

  /// Strict-mode tool result fed back to the model on a Layer-2 retry. Reads
  /// like a tool response so the chat template stays coherent, but the body
  /// is pure directive — no data — because the data was in the previous
  /// (already-augmented) tool result. Phrased to push the model toward
  /// either a clarifying question or a corrected tool call.
  static const String _strictRecoveryNudge =
      'RETRY — your previous reply assumed success when the action FAILED. '
      'Do NOT say "noted", "logged", "recorded", "marked", "done", or "got it". '
      'You must either ask the patient a clarifying question (end with a '
      'question mark), or re-call the tool with corrected arguments.';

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
    if (response is TextResponse) {
      // Strip thought blocks before parsing tool calls — Gemma 4 may emit
      // a `<|tool_call>...<tool_call|>` envelope inside a thought channel
      // boundary, and the strict regex won't match across the wrappers.
      final cleaned =
          response.token.replaceAll(_gemma4ThoughtChannelPattern, '');
      return parseGemma4ToolCalls(cleaned);
    }
    return const [];
  }

  String _textOf(ModelResponse response) {
    if (response is TextResponse) {
      // Strip any tool-call markers so they don't leak into the user-visible
      // reply if the loop bottoms out without all of them being dispatched.
      // First strict, then lenient — covers truncated `<|tool_call>...` that
      // never reached the close marker.
      var stripped = response.token.replaceAll(_gemma4ToolCallPattern, '');
      stripped = stripped.replaceAll(_gemma4LenientToolCallPattern, '');
      // Gemma 4 E4B on the ModelType.gemma4 SDK path emits its chain-of-
      // thought as `<|channel>thought\n…<channel|>` blocks interleaved
      // with the visible answer. flutter_gemma 0.15's `ModelThinkingFilter
      // .removeThinkingFromText` uses the same regex — copied here so we
      // don't depend on a non-exported helper. Strip *before* tool-call
      // parsing only happens in `_extractCalls`, so wrap with mirroring
      // logic there too if tool calls ever appear inside thought channels.
      stripped = stripped.replaceAll(_gemma4ThoughtChannelPattern, '');
      return stripped.trim();
    }
    return '';
  }
}

/// Matches Gemma 4 IT's native function-call wire format:
///
///     <|tool_call>call:NAME{KEY:<|"|>VALUE<|"|>,...}<tool_call|>
///
/// Asymmetric brackets — open is `<|tool_call>`, close is `<tool_call|>`.
/// Empty-arg calls render as `<|tool_call>call:NAME{}<tool_call|>`.
final _gemma4ToolCallPattern = RegExp(
  r'<\|tool_call>\s*call:(\w+)\s*\{(.*?)\}\s*<tool_call\|>',
  dotAll: true,
);

/// Lenient fallback for truncated tool calls — when the model emits
/// `<|tool_call>call:NAME{...` but stops before the `}<tool_call|>` close
/// (we've seen this happen when generation hits a token limit mid-args, or
/// the model loses the close marker after emitting `<|"|>` literals).
/// Matches up to end-of-string instead of requiring the close, and accepts
/// either an open `{` or no args block at all. Used only when the strict
/// pattern returns no matches but the open marker is present.
final _gemma4LenientToolCallPattern = RegExp(
  r'<\|tool_call>\s*call:(\w+)\s*(?:\{(.*?)(?:\}\s*<tool_call\|>|$))?',
  dotAll: true,
);

/// Gemma 4's string-quote token. Both opens and closes a string literal —
/// `<|"|>foo<|"|>` is the analogue of `"foo"`.
const _gemma4StringQuote = '<|"|>';

/// Gemma 4 E2B/E4B's chain-of-thought channel. With `ModelType.gemma4` +
/// `isThinking: false`, the FFI session still emits the model's reasoning
/// trace as `<|channel>thought\n…<channel|>` blocks interleaved with the
/// visible answer. Strip them out of the user-facing text. (flutter_gemma's
/// `ModelThinkingFilter.removeThinkingFromText` uses the identical regex —
/// duplicated here because `core/extensions.dart` isn't exported.)
final _gemma4ThoughtChannelPattern = RegExp(
  r'<\|channel>thought\n.*?<channel\|>',
  dotAll: true,
);

@visibleForTesting
Map<String, dynamic> gemma4ArgsToMapForTesting(String raw) =>
    _gemma4ArgsToMap(raw);

/// Parse every `<|tool_call>...<tool_call|>` occurrence in `text` into
/// `FunctionCallResponse`s. Returns an empty list when no matches.
///
/// Falls back to a lenient pattern when the strict pattern misses but the
/// `<|tool_call>` open marker is present — Gemma 4 sometimes truncates the
/// envelope and emits a partial call. Better to dispatch with whatever args
/// we can recover than leak the raw envelope into the patient's chat bubble.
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
      // Strict JSON-decode failed (truncated value, missing close brace,
      // stray characters). Try to salvage what we can — losing the args
      // entirely is worse than dispatching the call with a best-effort
      // arg map: tools take all args optional anyway, and the dispatcher
      // already handles missing keys gracefully.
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

/// Convert a Gemma 4 arg body to a `Map<String, dynamic>`.
///
/// Body shape: `key:<|"|>val<|"|>,key:42,key:true`.
/// Strategy: replace `<|"|>` with `"`, wrap bare keys in quotes, then JSON
/// decode. Cheap and tolerant — handles strings, numbers, and booleans
/// without writing a hand-rolled tokenizer.
/// Wrapper keys the model sometimes echoes around the actual args. Each
/// looks like a JSON-Schema field name or an LLM tool-call convention from
/// other ecosystems leaking into Gemma 4's output. We peel them off until
/// we hit the flat key:value layer the dispatcher expects.
const _argWrapperKeys = {
  'properties',
  'arguments',
  'args',
  'parameters',
  'params',
};

/// Top-level JSON-Schema metadata keys we silently drop after parse. They're
/// noise — the dispatcher never reads them — but stripping them keeps the
/// debug logs and salvage path tidy.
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
  // 1. Replace Gemma 4's string-quote token with a regular ASCII quote.
  var jsonish = raw.replaceAll(_gemma4StringQuote, '"');
  // 2. Wrap bare identifier keys in quotes: `key:` → `"key":`.
  jsonish = jsonish.replaceAllMapped(
    RegExp(r'(?<![\w"])([a-zA-Z_]\w*)\s*:'),
    (m) => '"${m.group(1)}":',
  );
  // 2b. Some providers (featherless-ai, verified 2026-05-13) strip the
  //     `<|"|>` string-quote tokens before they reach us, leaving values
  //     like `"title":call my daughter,"trigger_at":noon`. Wrap any
  //     unquoted, non-numeric, non-boolean value in JSON quotes so the
  //     decode step works. Match runs from `":` up to the next top-level
  //     `,` or `}`.
  jsonish = jsonish.replaceAllMapped(
    RegExp(
      r'":\s*(?!["\[{]|true\b|false\b|null\b)([^,}\]]+?)(?=\s*(?:[,}\]]|$))',
    ),
    (m) {
      final value = m.group(1)!.trim();
      // Escape embedded double quotes so jsonDecode survives.
      final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
      return '":"$escaped"';
    },
  );
  // 3. Strip trailing commas before `]` or `}` — `jsonDecode` rejects them
  //    but Gemma 4 emits them often.
  jsonish = jsonish.replaceAll(RegExp(r',(\s*[}\]])'), r'$1');
  final decoded = jsonDecode('{$jsonish}');
  final map = Map<String, dynamic>.from(decoded as Map);
  return _normalizeArgsShape(map);
}

/// Peel wrapper layers (`properties:{...}`, `arguments:{...}`, etc.) and
/// drop JSON-Schema noise keys until we hit a flat arg map. Loops in case
/// the model double-nests (e.g. `{properties:{properties:{...}}}`).
///
/// Pure shape normalization — never invents keys, only unwraps and trims.
/// Made package-public-ish via [normalizeArgsShapeForTesting] for unit
/// coverage of the wrapper combinations Gemma 4 has been observed to emit.
Map<String, dynamic> _normalizeArgsShape(Map<String, dynamic> input) {
  var current = input;
  // Peel until no wrapper key resolves to a Map. Cap iterations defensively
  // so a self-referential payload (shouldn't happen, but JSON is JSON)
  // can't pin a turn forever.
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
  // Drop JSON-Schema noise keys from the final layer.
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
