/// Public tool surface for the on-device agent. Callers import this file
/// only — it re-exports everything tests and ChatAgent need.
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


/// Tool names recognised by [dispatchTool]. Kept in sync with the switch
/// arms via an `assert` so adding a `case` without registering here trips
/// in debug builds.
const _knownTools = <String>{
  'make_note',
  'lookup',
  'tell_me_about',
  'check_meds',
  'log_dose_taken',
  'mark_reminder_done',
  'today_summary',
  'where_am_i',
  'whos_with_me',
  'get_help',
  'create_reminder',
  'functionalities',
};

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
  // The SFT model invents arg keys ('text' instead of 'title', 'time'
  // instead of 'trigger_at') and step values ('emergency_medical' instead
  // of 'caregiver'). Normalize before the switch so a near-miss doesn't
  // collapse to STEP=needs_title or default-to-presence.
  args = _normalizeArgs(name, args);
  // Debug-only invariant: every switch arm below must be registered in
  // [_knownTools]. Add to both when introducing a new tool.
  assert(
    _knownTools.length == 12,
    'Update _knownTools when adding/removing a dispatchTool case',
  );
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
      if (!hasFamily) return orient.whosWithMeEmptyProfileStep();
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
      // Recoverable failure: chat_flow's recovery loop detects STEP=unknown_tool.
      final known = _knownTools.toList()..sort();
      return "STEP=unknown_tool\n"
          "hint: '$name' is not a tool I can call. Either ask the patient a "
          "clarifying question, or re-emit a tool call using one of: "
          "${known.join(', ')}.";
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
  const window = Duration(hours: 1);
  // Wide superset (one full day) on each side, then DateTime.parse-filter —
  // lexicographic ISO comparison breaks on non-Z timezone offsets.
  final lo = stamp.subtract(const Duration(days: 1)).toIso8601String();
  final hi = stamp.add(const Duration(days: 1)).toIso8601String();
  final lowerBound = stamp.subtract(window);
  final upperBound = stamp.add(window);
  final candidates = store.eventBox
      .query(EventEntity_.eventDate.greaterOrEqual(lo) &
          EventEntity_.eventDate.lessOrEqual(hi))
      .build()
      .find();
  final matches = <EventEntity>[];
  for (final event in candidates) {
    final when = DateTime.tryParse(event.eventDate);
    if (when == null) continue;
    if (when.isBefore(lowerBound) || when.isAfter(upperBound)) continue;
    matches.add(event);
  }
  matches.sort((a, b) {
    final da = DateTime.parse(a.eventDate).difference(stamp).abs();
    final db = DateTime.parse(b.eventDate).difference(stamp).abs();
    return da.compareTo(db);
  });
  return matches;
}

/// Per-tool arg-key aliases. If the canonical key is absent and a known
/// alias is present, copy the alias's value into the canonical key. Doesn't
/// override real keys.
const _toolArgAliases = <String, Map<String, String>>{
  'create_reminder': {
    'text': 'title', 'content': 'title', 'body': 'title', 'message': 'title',
    'action': 'title', 'name': 'title', 'about': 'title',
    'time': 'trigger_at', 'when': 'trigger_at', 'at': 'trigger_at',
    'datetime': 'trigger_at', 'date': 'trigger_at', 'schedule': 'trigger_at',
  },
  'make_note': {
    'text': 'content', 'body': 'content', 'message': 'content',
    'info': 'content', 'note': 'content',
    'subject': 'topic', 'name': 'topic', 'about': 'topic',
  },
  'lookup': {
    'query': 'topic', 'item': 'topic', 'thing': 'topic',
    'search': 'topic', 'about': 'topic', 'name': 'topic',
  },
  'tell_me_about': {
    'name': 'query', 'person': 'query', 'who': 'query',
    'topic': 'query', 'about': 'query', 'subject': 'query',
  },
  'log_dose_taken': {
    'med': 'medication', 'drug': 'medication', 'dose': 'medication',
    'name': 'medication', 'pill': 'medication', 'tablet': 'medication',
  },
  'mark_reminder_done': {
    'text': 'title', 'action': 'title', 'name': 'title',
    'task': 'title', 'about': 'title',
  },
  'get_help': {
    'level': 'step', 'mode': 'step', 'type': 'step',
    'severity': 'step', 'tier': 'step',
  },
};

/// `get_help{step}` schema: presence | reflect | caregiver. Model invents
/// alternatives like `emergency_medical`. Map them back.
const _getHelpStepAliases = <String, String>{
  'emergency': 'caregiver',
  'emergency_medical': 'caregiver',
  'medical': 'caregiver',
  'medical_emergency': 'caregiver',
  'urgent': 'caregiver',
  'critical': 'caregiver',
  'severe': 'caregiver',
  'crisis': 'caregiver',
  'help': 'caregiver',
  'call': 'caregiver',
  'scared': 'presence',
  'worried': 'presence',
  'distress': 'presence',
  'distressed': 'presence',
  'anxious': 'presence',
  'panic': 'presence',
  'panicked': 'presence',
  'comfort': 'presence',
  'calm': 'presence',
  'companion': 'presence',
  'listen': 'reflect',
  'mirror': 'reflect',
  'validate': 'reflect',
};

Map<String, dynamic> _normalizeArgs(String tool, Map<String, dynamic> args) {
  final aliases = _toolArgAliases[tool];
  final normalized = Map<String, dynamic>.from(args);
  if (aliases != null) {
    aliases.forEach((alias, canonical) {
      if (normalized.containsKey(alias) && !normalized.containsKey(canonical)) {
        normalized[canonical] = normalized[alias];
      }
    });
  }
  if (tool == 'get_help') {
    final raw = normalized['step']?.toString().toLowerCase().trim();
    if (raw != null && raw.isNotEmpty) {
      final mapped = _getHelpStepAliases[raw];
      if (mapped != null) normalized['step'] = mapped;
    }
  }
  return normalized;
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
