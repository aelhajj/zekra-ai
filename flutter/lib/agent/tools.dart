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
import '../models/entities.dart';
import '../objectbox.g.dart';
import '../services/notification_service.dart';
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
        : "Save a DECLARATIVE statement the patient just made. NEVER for "
            "questions — use `lookup`. `kind` picks object|routine|preference|fact.",
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description': verbose
              ? "Short slug for the subject of the note, e.g. 'keys', "
                  "'coffee_preference', 'book_club', 'morning_walk'."
              : "Short slug.",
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
        : "Look up a saved note by topic. Use for QUESTIONS.",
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
            "Returns STEP=logged|nothing_due|unknown_med. "
            "On STEP=unknown_med the tool echoes the active list under "
            "`active:` — use it to ask the patient which one they mean, or "
            "if the patient was clearly talking about something non-medical "
            "(plants, a walk, water), don't re-call the tool."
        : "Log a dose the patient took (past tense). Optional `medication` "
            "scopes to one drug. STEP=logged|nothing_due|unknown_med (+active list).",
    parameters: {
      'type': 'object',
      'properties': {
        'medication': {
          'type': 'string',
          'description': verbose
              ? "Name of the medication, if the patient mentioned a specific "
                  "one (e.g. 'Vyvanse'). Omit — leave empty — when the patient "
                  "uses a pronoun ('it', 'them', 'this', 'that', 'one') or a "
                  "generic word ('meds', 'pills', 'my medication'). Never pass "
                  "a pronoun as the medication name."
              : "Specific medication name, optional. Never a pronoun.",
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
        ? "Resolve the patient's current location and check whether they have "
            "a scheduled event nearby in time. Call when patient asks "
            "'where am I', 'where are we', 'is this home', or is disoriented "
            "about their location. Don't call for object location ('where are "
            "my keys') — use lookup. "
            "Two-step orientation protocol: "
            "(1) First call leaves `request_map` unset — answer the patient's "
            "question plainly, soothe if confused. "
            "(2) Only escalate to `request_map: true` when the patient EXPLICITLY "
            "asks for navigation home: 'I want to go home', 'how do I get home', "
            "'take me home', 'show me the way back'. Do not pre-empt the map on "
            "first contact — it can feel pushy. "
            "Returns STEP=at_known_place|get_home. "
            "When STEP=at_known_place, the result may include `event:` and "
            "`event_details:` if a calendar event falls within ±1h of Now — "
            "use these to explain why the patient is there: 'You're at the "
            "clinic for your 2pm appointment.' "
            "STEP=get_home means a map-home button is now on screen — "
            "offer a warm 'would you like a map home?' / 'here's a map to home'. "
            "If `distance_from_home_km` is present, you may mention it."
        : "Resolve current location; includes nearby calendar event if any. "
            "Two-step: first call orients, `request_map:true` escalates with map. "
            "STEP=at_known_place (+ event/event_details when scheduled) | "
            "get_home.",
    parameters: {
      'type': 'object',
      'properties': {
        'request_map': {
          'type': 'boolean',
          'description': verbose
              ? "Only true when the patient explicitly asks for navigation "
                  "home (e.g. 'I want to go home'). First-contact 'where am I' "
                  "leaves this false."
              : "true only when patient explicitly asks for the way home.",
        },
      },
    },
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
        ? "Surface presence, reflection, or caregiver contact when the "
            "patient expresses distress, fear, or asks for help. Skip for "
            "vague or calm uncertainty — reply in prose. For "
            "orientation/lost-ness use `where_am_i` (it surfaces a map-home "
            "button when the patient is near home). "
            "Pass `step` to drive the action directly when intent is "
            "clear: `caregiver` for explicit \"call my caregiver\" / \"I "
            "need my daughter now\", `presence` for raw distress where the "
            "right first move is just being there, `reflect` to mirror "
            "feeling after a `presence` reply. Omit `step` to let the "
            "dispatcher ramp presence → reflect → caregiver across calls. "
            "Returns STEP=presence|reflect|caregiver."
        : "Distress / fear / explicit help ask. "
            "Pass `step:caregiver` for explicit caregiver ask, "
            "`step:presence` for raw distress, or omit to auto-ramp. "
            "STEP=presence|reflect|caregiver. For lost / home-finding use "
            "`where_am_i`, not this.",
    parameters: {
      'type': 'object',
      'properties': {
        'step': {
          'type': 'string',
          'enum': ['presence', 'reflect', 'caregiver'],
          'description': verbose
              ? "Which step to drive directly. Omit to auto-ramp."
              : "presence | reflect | caregiver (optional).",
        },
      },
    },
  ),
  Tool(
    name: 'mark_reminder_done',
    description: verbose
        ? "Mark a reminder as completed. Past tense only — patient confirmed "
            "they ALREADY did the thing. "
            "CALL: \"I called my daughter\", \"I drank my water\", \"already "
            "did the walk\", \"I went on my walk\". "
            "DO NOT CALL for future intent: \"I'll call her\", \"I'll do it "
            "later\", \"in a bit\", \"after this\". For those, reply in prose "
            "only — no tool. "
            "DO NOT CALL on vague affirmations without a specific reminder in "
            "mind (\"yeah\", \"okay\", \"did that\"): you'd be guessing which "
            "reminder. Ask which one. "
            "Title is required and scopes the mark to one reminder. "
            "Returns STEP=marked|no_pending|unknown_reminder. "
            "STEP=unknown_reminder includes a `pending:` list of titles — "
            "retry with the closest match, or ask the patient if none fits. "
            "STEP=no_pending means nothing was on the docket; give a warm "
            "ack without mentioning the empty roster."
        : "Mark a reminder completed (past tense). `title` is required — "
            "substring of the reminder title. "
            "STEP=marked|no_pending|unknown_reminder (+pending list).",
    parameters: {
      'type': 'object',
      'properties': {
        'title': {
          'type': 'string',
          'description': verbose
              ? "Substring of the reminder's title. Required: pull it from "
                  "what the patient just said (e.g. 'water' from \"drank my "
                  "water\", 'walk' from \"did my walk\"). If the patient said "
                  "\"yeah\" or \"did that\" with no specific reminder named, "
                  "do NOT call this tool — ask them which reminder."
              : "Substring of the reminder title. Required.",
        },
      },
      'required': ['title'],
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
  Tool(
    name: 'functionalities',
    // Side-effect tool: the dispatcher shows a capabilities widget to the
    // patient and returns a 3-token stub (`STEP=shown`). The full bulleted
    // capability text never enters the model's KV cache. After the call the
    // model produces a brief one-line nudge ("anything sound useful, X?")
    // — it doesn't relay the content because the patient already saw it.
    description: verbose
        ? "Show Zekra's capability list to the patient as a UI panel. Call "
            "when patient asks 'what can you do', 'how can you help me', "
            "'what are you for', or after the patient says 'yes' to the "
            "'want to know what I can help with?' offer. Returns STEP=shown — "
            "do NOT try to repeat the capability list in your reply; the "
            "patient already sees it. Just give a brief friendly nudge."
        : "Show capability list. STEP=shown.",
    parameters: {
      'type': 'object',
      'properties': {},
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
  String? caregiverName,
  double? distanceFromHomeKm,
  String? currentLocation,
  DateTime? now,
  Future<IdentificationOutcome> Function()? identifyFromCamera,
  void Function()? showCapabilities,
  ToolAttachmentSink? attachments,
  NotificationScheduler? scheduler,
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
        requestMap: _bool(args, 'request_map'),
      );
    case 'whos_with_me':
      // Short-circuit: with no non-SELF people in the graph yet, there's
      // nothing to identify against. Skip the camera entirely and nudge
      // the model to tell the patient to ask their caregiver to fill the
      // profile — avoids a useless capture + STEP=no_match dance on a
      // fresh / post-reset device.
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
      // Side-effect tool: render the capabilities widget for the patient,
      // return a tiny stub so the model's KV cache stays clean. The actual
      // capability text lives in the UI widget, never tokenized.
      showCapabilities?.call();
      return 'STEP=shown\n'
          "hint: A capability card is now on screen — do NOT re-list the "
          "tools in prose. Say something short and warm like 'Here are some "
          "things I can help with.' / 'I'm here to help you with whatever "
          "you need.' Let the card carry the detail.";
    default:
      return "Unknown tool '$name'. Reply to the patient without it.";
  }
}

/// Pulled from the singleton [PatientProfileEntity]. Cheap (one keyless box
/// fetch); cached only across a single tool dispatch — re-read per call so a
/// caregiver edit lands without any restart-the-chat dance. Required field
/// at onboarding, so the dispatcher trusts it to be non-empty here.
String _homeAddressFromStore(ZekraStore store) {
  return store.patientProfileBox.getAll().first.homeAddress.trim();
}

/// Events within ±1h of [stamp], sorted nearest-first. Passed to
/// `whereAmIStep` so the model can explain why the patient is at a location.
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

String _str(Map<String, dynamic> args, String key) =>
    (args[key] as String?)?.trim() ?? '';

bool _bool(Map<String, dynamic> args, String key) {
  final value = args[key];
  if (value is bool) return value;
  if (value is String) return value.toLowerCase() == 'true';
  return false;
}
