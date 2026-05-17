/// Public tool surface for the on-device agent. Mirrors
/// `backend/agent/tool_schemas.py` (source of truth shared with the fine-tune
/// data generator). Callers import this file only — it re-exports everything
/// tests and ChatAgent need.
library;

import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import '../objectbox.g.dart';
import '../services/notification_service.dart';
import 'prompt_loader.dart';
import 'tool_attachments.dart';
import 'tool_state.dart';
import 'tools/medications.dart' as med;
import 'tools/notes.dart' as note;
import 'tools/orientation.dart' as orient;
import 'tools/people.dart' as ppl;
import 'tools/reminders.dart' as rem;

export 'tool_attachments.dart';
export 'tool_state.dart';
export 'tools/orientation.dart' show
    getHelpStep,
    whereAmIStep,
    whosWithMeStep;

/// Tool schemas for flutter_gemma's native function calling.
///
/// `verbose: false` (default) = lean runtime descriptions; when/why-to-call
/// rules live in the SFT weights. `verbose: true` = teacher descriptions
/// with DO-NOT-CALL guards, used only by the cold teacher run to generate
/// training data (~440 KV-cache tokens too costly at runtime).
List<Tool> buildZekraTools({bool verbose = false}) {
  return PromptLoader.instance
      .projectedToolSchemas(verbose: verbose)
      .map((schema) => Tool(
            name: schema['name'] as String,
            description: schema['description'] as String,
            parameters: Map<String, dynamic>.from(
              schema['parameters'] as Map,
            ),
          ))
      .toList(growable: false);
}


/// Unknown tools return an error string (not thrown) so the model can
/// recover gracefully via the next turn.
Future<String> dispatchTool(
  String name,
  Map<String, dynamic> args,
  ZekraStore store, {
  HelpProtocolState? helpState,
  OverdueAlertRegistry? overdueAlerts,
  String? caregiverPhone,
  String? caregiverName,
  double? distanceFromHomeKm,
  String? currentLocation,
  DateTime? now,
  Future<IdentificationOutcome> Function()? identifyFromCamera,
  void Function()? showCapabilities,
  ToolAttachmentSink? attachments,
  NotificationScheduler? scheduler,
}) async {
  // One-shot dispatch (tests, macOS harness) gets a fresh per-call ledger so
  // the cooldown tag is well-defined; ChatAgent passes a session-scoped one.
  final alerts = overdueAlerts ?? OverdueAlertRegistry();
  final stamp = now ?? DateTime.now();
  switch (name) {
    case 'make_note':
      return note.makeNote(
        store,
        _str(args, 'topic'),
        _str(args, 'content'),
        stamp,
        kind: _str(args, 'kind').isEmpty ? 'object' : _str(args, 'kind'),
      );
    case 'lookup':
      return note.lookup(store, _str(args, 'topic'));
    case 'tell_me_about':
      return ppl.tellMeAbout(
        store,
        _str(args, 'query'),
        attachments: attachments,
      );
    case 'check_meds':
      return med.checkMeds(store, alerts, stamp);
    case 'log_dose_taken':
      return med.logDoseTaken(
        store,
        _str(args, 'medication'),
        alerts,
        stamp,
        scheduler: scheduler,
      );
    case 'mark_reminder_done':
      return rem.markReminderDone(
        store,
        _str(args, 'title'),
        stamp,
        scheduler: scheduler,
      );
    case 'today_summary':
      return med.todaySummary(store, alerts, stamp);
    case 'where_am_i':
      return orient.whereAmIStep(
        currentLocation,
        distanceFromHomeKm: distanceFromHomeKm,
        homeAddress: _homeAddressFromStore(store),
        nearbyEvents: _eventsNear(store, stamp),
        attachments: attachments,
      );
    case 'whos_with_me':
      // Skip camera when only SELF is in the graph — avoids a useless
      // capture + STEP=no_match dance on fresh / post-reset devices.
      final hasFamily = store.listPeople().any((p) => !p.isSelf);
      if (!hasFamily) {
        return 'STEP=empty_profile\n'
            "hint: There is no one in the family yet, so there's nothing to "
            "recognise. Do NOT say 'I don't see anyone with you' — that's "
            "confusing because the camera never even opened. Phrase it as a "
            "setup thing: 'Your family hasn't been added yet — ask your "
            "caregiver to add some people, then I can help recognise them.'";
      }
      final outcome = identifyFromCamera == null
          ? const IdentificationOutcome.unavailable()
          : await identifyFromCamera();
      return orient.whosWithMeStep(outcome);
    case 'get_help':
      return orient.getHelpStep(
        helpState ?? HelpProtocolState(),
        caregiverPhone,
        requestedStep: _str(args, 'step').toLowerCase(),
        caregiverName: caregiverName,
        attachments: attachments,
      );
    case 'create_reminder':
      return rem.createReminder(
        store,
        _str(args, 'title'),
        _str(args, 'trigger_at'),
        stamp,
        confirm: _bool(args, 'confirm'),
      );
    case 'functionalities':
      showCapabilities?.call();
      return 'STEP=shown\n'
          "hint: A capability card is now on screen — do NOT re-list the "
          "tools in prose. Say something short and warm like 'Here are some "
          "things I can help with.' / 'I'm here to help you with whatever "
          "you need.' Let the card carry the detail.";
    default:
      // Recoverable failure: model emitted a tool name we don't know about.
      // Returning a STEP= so the chat_flow recovery loop can detect it and
      // force a stricter-nudge retry (validation.dart `_recoverableFailureSteps`).
      return "STEP=unknown_tool\n"
          "hint: '$name' is not a tool I can call. Either ask the patient a "
          "clarifying question, or re-emit a tool call using one of: "
          "get_help, where_am_i, today_summary, check_meds, log_dose_taken, "
          "lookup, make_note, tell_me_about, create_reminder, "
          "mark_reminder_done, whos_with_me, functionalities.";
  }
}

// Re-read per call so a caregiver edit lands without restarting the chat.
// Empty-box fallback survives wipeAll() → tool dispatch → reonboard race.
String _homeAddressFromStore(ZekraStore store) {
  final profiles = store.patientProfileBox.getAll();
  if (profiles.isEmpty) return '';
  return profiles.first.homeAddress.trim();
}

List<EventEntity> _eventsNear(ZekraStore store, DateTime stamp) {
  final window = const Duration(hours: 1);
  final lo = stamp.subtract(window).toIso8601String();
  final hi = stamp.add(window).toIso8601String();
  return store.eventBox
      .query(EventEntity_.eventDate.greaterOrEqual(lo) &
          EventEntity_.eventDate.lessOrEqual(hi))
      .build()
      .find()
    ..sort((a, b) {
      final da = (DateTime.tryParse(a.eventDate) ?? stamp)
          .difference(stamp)
          .abs();
      final db = (DateTime.tryParse(b.eventDate) ?? stamp)
          .difference(stamp)
          .abs();
      return da.compareTo(db);
    });
}

String _str(Map<String, dynamic> args, String key) {
  // chat_flow.dart salvage path can emit raw numerics when Gemma 4 forgets
  // to quote a value (`trigger_at: 17`). `toString()` accepts any shape; a
  // hard cast would throw before the tool could reply with STEP=needs_*.
  final value = args[key];
  if (value == null) return '';
  return value.toString().trim();
}

bool _bool(Map<String, dynamic> args, String key) {
  final value = args[key];
  if (value is bool) return value;
  if (value is String) return value.toLowerCase() == 'true';
  return false;
}
