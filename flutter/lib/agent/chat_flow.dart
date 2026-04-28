import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../services/gemma_service.dart';
import 'tools.dart';
import 'validation.dart';

/// Max consecutive function calls per patient turn.
const maxHops = 3;

/// Max retries when the final prose reply fails safety validation.
const maxValidateRetries = 2;

/// On-device chat agent. Owns the function-calling loop against `GemmaService`.
///
/// One patient turn:
///   send(userText) → response
///     while FunctionCallResponse (up to maxHops):
///       dispatch tool locally → sanitize → sendToolResponse
///     validate final TextResponse → retry with feedback if banned phrases
///     → return prose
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

  ChatAgent({
    required this.store,
    required this.gemma,
    this.caregiverPhone = '',
    this.distanceFromHomeKm,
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

    var retries = 0;
    while (true) {
      final text = _textOf(response);
      final validation = validateResponse(text);
      if (validation.isSafe) return text;

      if (retries >= maxValidateRetries) return validation.sanitizedText;

      response = await gemma.send(
        'Your last reply included banned phrases '
        '(${validation.flaggedPhrases.join(", ")}). '
        'Please rephrase warmly without them.',
      );
      response = await _resolveToolCalls(response);
      retries++;
    }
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
        );
        final sanitized = sanitizeToolResult(raw);
        next = await gemma.sendToolResponse(call.name, {'result': sanitized});
      }
      response = next ?? response;
    }
    return response;
  }

  List<FunctionCallResponse> _extractCalls(ModelResponse response) {
    if (response is FunctionCallResponse) return [response];
    if (response is ParallelFunctionCallResponse) return response.calls;
    return const [];
  }

  String _textOf(ModelResponse response) {
    if (response is TextResponse) return response.token.trim();
    return '';
  }
}
