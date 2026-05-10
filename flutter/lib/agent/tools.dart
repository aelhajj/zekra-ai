/// Public tool surface for the on-device agent.
///
/// The dispatcher + schemas + the pure step functions exported here mirror
/// the tool surface in `backend/agent/tool_schemas.py` (the source of truth
/// shared with the fine-tune data generator).
///
/// File layout:
///   - [tool_state.dart](tool_state.dart) — session-scoped state types
///     (HelpProtocolState, OverdueAlertRegistry, IdentificationOutcome).
///   - [tools/medications.dart](tools/medications.dart),
///     [tools/notes.dart](tools/notes.dart),
///     [tools/people.dart](tools/people.dart),
///     [tools/reminders.dart](tools/reminders.dart),
///     [tools/orientation.dart](tools/orientation.dart) — per-domain
///     implementations.
///
/// Callers should import this file only. It re-exports everything tests
/// and ChatAgent need.
library;

import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import 'tool_state.dart';
import 'tools/medications.dart' as med;
import 'tools/notes.dart' as note;
import 'tools/orientation.dart' as orient;
import 'tools/people.dart' as ppl;
import 'tools/reminders.dart' as rem;

export 'tool_state.dart';
export 'tools/orientation.dart' show
    getHelpStep,
    mapHomeMinKm,
    mapHomeMaxKm,
    whereAmIStep,
    whosWithMeStep;

/// Tool schemas for flutter_gemma's native function calling.
///
/// `whos_with_me` opens the camera mid-loop via the dispatcher's
/// [identifyFromCamera] callback — awaiting a UI interaction is the one
/// departure from the otherwise pure-data tool pattern.
///
/// `verbose: false` (default) returns the lean runtime descriptions: just
/// enough for the fine-tuned student to identify each tool by name and
/// know its return shape. The when/why-to-call rules live in the SFT
/// weights, not in the prompt.
///
/// `verbose: true` returns the defensive teacher descriptions with example
/// phrases and DO-NOT-CALL guards. The probe (cold Gemma 31B-it teacher)
/// uses these to produce clean training conversations. After fine-tune the
/// student doesn't need them — burning ~440 KV-cache tokens on every
/// inference for behavior that's already in weights is wasteful.
List<Tool> buildZekraTools({bool verbose = false}) => [
  Tool(
    name: 'make_note',
    description: verbose
        // ── teacher (verbose) ──
        ? "Save something the patient just stated for later recall. Pick `kind` "
            "based on what the fact IS: `object` for placement of a thing "
            "('keys on counter'), `routine` for a recurring pattern ('walk "
            "Saturday mornings', 'tea at 4pm', 'book club Sundays at Helen's'), "
            "`preference` for a like/dislike ('coffee black, two sugars'), "
            "`fact` for standing relationship/identity info ('Lucas is six', "
            "'Helen lives in Vermont'). "
            "DO NOT CALL for medication confirmations — use `log_dose_taken` "
            "for any 'I took my pills/meds/medication' message. "
            "DO NOT CALL for reminder completions — use `mark_reminder_done` "
            "for 'I called Sarah / drank water / went on my walk'. "
            "DO NOT CALL for greetings, small talk, or one-off acknowledgements."
        // ── runtime (lean) ──
        : "Save a stated fact for later recall. `kind` picks "
            "object|routine|preference|fact.",
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description': verbose
              ? "Short slug for the subject of the note, e.g. 'keys', "
                  "'coffee_preference', 'book_club', 'morning_walk'."
              : "Short slug, e.g. 'keys', 'morning_walk'.",
        },
        'content': {
          'type': 'string',
          'description': verbose
              ? "Pass the patient's exact phrasing through, verbatim. Don't "
                  "rephrase, summarize, or substitute. The phrase is whatever "
                  "the patient just said — could be a placement, a routine, a "
                  "preference, a time. The dispatcher does not interpret it."
              : "The patient's exact phrasing, verbatim.",
        },
        'kind': {
          'type': 'string',
          'enum': ['object', 'routine', 'preference', 'fact'],
          'description': verbose
              ? "What the note IS. `object` (placement of a thing — "
                  "default). `routine` (recurring pattern). `preference` "
                  "(like/dislike). `fact` (standing relationship/identity)."
              : "object | routine | preference | fact.",
        },
      },
      'required': ['topic', 'content'],
    },
  ),
  Tool(
    name: 'lookup',
    description: verbose
        ? 'Search stored observations for a topic. Use when the patient asks '
            'where something is, what they usually do, or any question about '
            'their daily life and habits.'
        : 'Search saved notes by topic. Returns content + kind + freshness.',
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description': verbose
              ? "Subject to look up, e.g. 'keys', 'wallet', 'morning routine'."
              : "Topic slug.",
        },
      },
      'required': ['topic'],
    },
  ),
  Tool(
    name: 'check_meds',
    description: verbose
        ? "Check today's medication status: what is due and what has been "
            'taken. Use when the patient asks about their pills, medication, or '
            'whether they have already taken a dose today.'
        : "Today's medication status: due, taken, overdue.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'log_dose_taken',
    description: verbose
        ? "ALWAYS call this when the patient says they took, had, or "
            "swallowed their medication, meds, pills, tablet, dose, or names "
            "a specific drug in past tense. This is the ONLY tool for "
            "medication confirmations — never use `make_note` for these. "
            "Examples that MUST trigger this tool: \"I just took my meds\", "
            "\"I took them\", \"I took my pills\", \"yes I took it\", "
            "\"already took my pills\", \"I had it this morning\", "
            "\"I swallowed the tablet\", \"I took my Metformin\". "
            "DO NOT CALL for future intent (no dose taken yet): \"I'll take "
            "it in the morning\", \"I will\", \"I'm going to take it\", "
            "\"remind me later\", \"in a minute\", \"after lunch\". For "
            "those, reply in prose only — no tool. "
            "Optional medication name scopes the log to one prescription; "
            "without it, every overdue dose today is logged. "
            "Returns STEP=logged|nothing_due|unknown_med."
        : "Log a dose the patient took (past tense). Optional `medication` "
            "scopes to one drug. STEP=logged|nothing_due|unknown_med.",
    parameters: {
      'type': 'object',
      'properties': {
        'medication': {
          'type': 'string',
          'description': verbose
              ? "Name of the medication, if the patient mentioned a specific "
                  "one (e.g. 'Vyvanse'). Omit when the patient says 'meds' or "
                  "'them' generically."
              : "Specific medication name, optional.",
        },
      },
    },
  ),
  Tool(
    name: 'today_summary',
    description: verbose
        ? "Get today's agenda: due reminders, scheduled events, and any overdue "
            'medication doses. Use when the patient asks what is happening today, '
            'what they need to do, or as the opening when they greet the assistant.'
        : "Today's agenda: events, reminders, due/upcoming meds.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'tell_me_about',
    description: verbose
        ? "Look up someone or something the patient mentioned. Pass the patient's "
            "phrase verbatim — the dispatcher resolves it as a name ('Sarah'), "
            "a relation ('my daughter', 'my doctor'), a kinship term ('Mom'), "
            "or a memory keyword ('Christmas', 'wedding'). Returns "
            "STEP=person|memory|none plus single/multiple variants. Use for any "
            "'who is X', 'tell me about X', 'when did I X' query. "
            "Photo-driven recognition uses a separate flow."
        : "Look up a person, relation, or memory keyword. Pass the patient's "
            "phrase verbatim. STEP=person|memory|none.",
    parameters: {
      'type': 'object',
      'properties': {
        'query': {
          'type': 'string',
          'description': verbose
              ? "The patient's phrase: a name, relation, or topic word. Examples: "
                  "'Sarah', 'my husband', 'my doctor', 'Mom', 'Christmas', 'wedding'."
              : "Name, relation, or topic word. Verbatim.",
        },
      },
      'required': ['query'],
    },
  ),
  Tool(
    name: 'where_am_i',
    description: verbose
        ? "Resolve the patient's current location. Call when patient asks "
            "'where am I', 'where are we', or 'is this home'. Don't call for "
            "object location ('where are my keys') — use lookup. Returns "
            "STEP=at_known_place|unknown."
        : "Resolve current location. STEP=at_known_place|unknown.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'whos_with_me',
    description: verbose
        ? "Identify a person near the patient using the camera. Call when "
            "patient asks 'who is this', 'who's with me', or wants to know "
            "about a face in front of them. Opens camera, captures, matches "
            "against the people graph. Returns STEP=identified|low_confidence|"
            "self|no_match|no_face|cancelled|unavailable|error. "
            "STEP=self means the camera caught the patient's own face — reply "
            "warmly with \"That's you, <name>.\""
        : "Identify a face via the camera. STEP=identified|low_confidence|"
            "self|no_match|no_face|cancelled|unavailable|error.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'get_help',
    description: verbose
        ? "Surface caregiver contact and emotional support when the patient "
            "expresses distress, fear, disorientation, or explicitly asks for "
            "help. Skip for vague or calm uncertainty — reply in prose. "
            "Returns STEP=presence|reflect|caregiver|map_home."
        : "Distress, fear, or explicit request for help. "
            "STEP=presence|reflect|caregiver|map_home.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'mark_reminder_done',
    description: verbose
        ? "Mark a reminder as completed. Past tense only — patient confirmed "
            "they ALREADY did the thing. "
            "CALL: \"I called my daughter\", \"I drank my water\", \"already "
            "did that\", \"I went on my walk\". "
            "DO NOT CALL for future intent: \"I'll call her\", \"I'll do it "
            "later\", \"in a bit\", \"after this\". For those, reply in prose "
            "only — no tool. "
            "Optional title scopes the mark to one reminder; without it, every "
            "overdue reminder today is marked done. "
            "Returns STEP=marked|nothing_due|unknown_reminder."
        : "Mark a reminder completed (past tense). Optional `title` scopes "
            "to one reminder. STEP=marked|nothing_due|unknown_reminder.",
    parameters: {
      'type': 'object',
      'properties': {
        'title': {
          'type': 'string',
          'description': verbose
              ? "Substring of the reminder's title, if the patient mentioned "
                  "a specific one (e.g. 'water', 'daughter', 'walk'). Omit when "
                  "the patient says 'it' or 'that' generically."
              : "Substring of the reminder title, optional.",
        },
      },
    },
  ),
  Tool(
    name: 'create_reminder',
    description: verbose
        ? "Schedule a reminder that fires at a specific time. Use when "
            "patient asks to be reminded of a task at a trigger time (e.g. "
            "'remind me to water the plant at 5pm'). For facts without a "
            "trigger time, use make_note. Runs a duplicate check first; "
            "returns STEP=duplicate_check|created."
        : "Schedule a time-triggered reminder. "
            "STEP=duplicate_check|created.",
    parameters: {
      'type': 'object',
      'properties': {
        'title': {
          'type': 'string',
          'description': verbose
              ? "Short label for the reminder, e.g. 'water the plant'."
              : "Short label.",
        },
        'trigger_at': {
          'type': 'string',
          'description': verbose
              ? "When the reminder should fire, in the patient's natural language "
                  "— e.g. '5pm', 'tomorrow morning', 'in 2 hours'. Pass the words "
                  'through verbatim; the dispatcher parses them. Do not convert to ISO 8601.'
              : "Trigger time, natural language verbatim. "
                  "Don't convert to ISO 8601.",
        },
        'confirm': {
          'type': 'boolean',
          'description': verbose
              ? 'Set true to skip the duplicate check and force-create. Use only '
                  'after the tool returned STEP=duplicate_check on a previous call '
                  "this turn AND you judge the new reminder is genuinely different."
              : "Set true to force-create after a STEP=duplicate_check.",
        },
      },
      'required': ['title', 'trigger_at'],
    },
  ),
];

/// Dispatch a function-call from the model to the matching tool implementation.
///
/// Returns a human-readable string suitable for sanitization + replay as a
/// `Message.toolResponse` back to the model. Unknown tools yield a descriptive
/// error string (not thrown) so the model can recover gracefully.
Future<String> dispatchTool(
  String name,
  Map<String, dynamic> args,
  ZekraStore store, {
  HelpProtocolState? helpState,
  OverdueAlertRegistry? overdueAlerts,
  String? caregiverPhone,
  double? distanceFromHomeKm,
  String? currentLocation,
  DateTime? now,
  Future<IdentificationOutcome> Function()? identifyFromCamera,
}) async {
  // A null registry from a one-shot dispatch (tests, the macOS harness) gets
  // a fresh per-call ledger so the cooldown tag is well-defined; ChatAgent
  // always passes its session-scoped registry through.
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
      return ppl.tellMeAbout(store, _str(args, 'query'));
    case 'check_meds':
      return med.checkMeds(store, alerts, stamp);
    case 'log_dose_taken':
      return med.logDoseTaken(store, _str(args, 'medication'), alerts, stamp);
    case 'mark_reminder_done':
      return rem.markReminderDone(store, _str(args, 'title'), stamp);
    case 'today_summary':
      return med.todaySummary(store, alerts, stamp);
    case 'where_am_i':
      return orient.whereAmIStep(currentLocation);
    case 'whos_with_me':
      final outcome = identifyFromCamera == null
          ? const IdentificationOutcome.unavailable()
          : await identifyFromCamera();
      return orient.whosWithMeStep(outcome);
    case 'get_help':
      return orient.getHelpStep(
        helpState ?? HelpProtocolState(),
        caregiverPhone,
        distanceFromHomeKm,
      );
    case 'create_reminder':
      return rem.createReminder(
        store,
        _str(args, 'title'),
        _str(args, 'trigger_at'),
        stamp,
        confirm: _bool(args, 'confirm'),
      );
    default:
      return "Unknown tool '$name'. Reply to the patient without it.";
  }
}

String _str(Map<String, dynamic> args, String key) =>
    (args[key] as String?)?.trim() ?? '';

bool _bool(Map<String, dynamic> args, String key) {
  final value = args[key];
  if (value is bool) return value;
  if (value is String) return value.toLowerCase() == 'true';
  return false;
}
