import 'package:chrono_dart/chrono_dart.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import '../models/enums.dart';
import '../models/relation_types.dart';
import '../vision/face_search.dart';
import '../vision/relations.dart';

/// Cap on people listed when fuzzy match is ambiguous — long lists overwhelm
/// the patient and the model.
const int _maxAmbiguousPeopleSurfaced = 3;

/// Cap on memories returned for a single person — keeps the tool reply
/// digestible for the model's reply layer.
const int _maxMemoriesSurfaced = 10;

/// Per-conversation state for the `get_help` 3-step protocol.
///
/// Step 1 (`presence`) — acknowledge the patient's feeling without solving.
/// Step 2 (`reflect`) — mirror what they're experiencing back to them.
/// Step 3 (`caregiver`) — surface the caregiver phone verbatim.
///
/// Step 1 has a GPS-driven variant: when `distanceFromHomeKm` is in the
/// close-to-home-but-disoriented window (roughly 0.1–1.5 km), the dispatcher
/// emits `STEP=map_home` instead of `STEP=presence` — surfacing a map button
/// is more actionable than verbal acknowledgement when the patient just needs
/// to find their way back. Subsequent calls fall through to reflect →
/// caregiver as normal if the patient remains distressed.
///
/// State must be reset when a new chat session starts so a returning patient
/// gets the gentle ramp again rather than landing on step 3 cold.
class HelpProtocolState {
  int _step = 0;

  int get nextStep => _step;

  /// Advance one step and return the value that was current before the bump.
  int advance() {
    final current = _step;
    if (_step < 2) _step += 1;
    return current;
  }

  void reset() => _step = 0;
}

/// Tool schemas for flutter_gemma's native function calling.
///
/// Mirrors the tool surface in `backend/agent/tool_schemas.py` (the source of
/// truth shared with the fine-tune data generator). `whos_with_me` opens the
/// camera mid-loop via the dispatcher's [identifyFromCamera] callback —
/// awaiting a UI interaction is the one departure from the otherwise
/// pure-data tool pattern.
List<Tool> buildZekraTools() => const [
  Tool(
    name: 'make_note',
    description:
        "Save an observation the patient just stated. Call whenever the "
        "patient mentions an object location, daily routine, preference, "
        "or standing fact. Tool returns a hint for the post-call reply.",
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description':
              "Short slug for the subject of the note, e.g. 'keys', 'coffee_preference', 'morning_routine'.",
        },
        'content': {
          'type': 'string',
          'description':
              "Pass the patient's exact phrasing through, verbatim. Don't "
              "rephrase, summarize, or substitute. The phrase is whatever "
              "the patient just said — could be a location, a routine, a "
              "preference, a time. The dispatcher does not interpret it.",
        },
      },
      'required': ['topic', 'content'],
    },
  ),
  Tool(
    name: 'lookup',
    description:
        'Search stored observations for a topic. Use when the patient asks '
        'where something is, what they usually do, or any question about '
        'their daily life and habits.',
    parameters: {
      'type': 'object',
      'properties': {
        'topic': {
          'type': 'string',
          'description': "Subject to look up, e.g. 'keys', 'wallet', 'morning routine'.",
        },
      },
      'required': ['topic'],
    },
  ),
  Tool(
    name: 'check_meds',
    description:
        "Check today's medication status: what is due and what has been "
        'taken. Use when the patient asks about their pills, medication, or '
        'whether they have already taken a dose today.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'today_summary',
    description:
        "Get today's agenda: due reminders, scheduled events, and any overdue "
        'medication doses. Use when the patient asks what is happening today, '
        'what they need to do, or as the opening when they greet the assistant.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'tell_me_about',
    description:
        "Look up someone or something the patient mentioned. Pass the patient's "
        "phrase verbatim — the dispatcher resolves it as a name ('Sarah'), "
        "a relation ('my daughter', 'my doctor'), a kinship term ('Mom'), "
        "or a memory keyword ('Christmas', 'wedding'). Returns "
        "STEP=person|memory|none plus single/multiple variants with handling "
        "hints. Use for any 'who is X', 'tell me about X', 'when did I X' "
        "query. Photo-driven recognition uses a separate flow.",
    parameters: {
      'type': 'object',
      'properties': {
        'query': {
          'type': 'string',
          'description':
              "The patient's phrase: a name, relation, or topic word. Examples: "
              "'Sarah', 'my husband', 'my doctor', 'Mom', 'Christmas', 'wedding'.",
        },
      },
      'required': ['query'],
    },
  ),
  Tool(
    name: 'where_am_i',
    description:
        "Resolve the patient's current location. Call when patient asks "
        "'where am I', 'where are we', or 'is this home'. Don't call for "
        "object location ('where are my keys') — use lookup. Returns "
        "STEP=at_known_place|unknown with handling hints.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'whos_with_me',
    description:
        "Identify a person near the patient using the camera. Call when "
        "patient asks 'who is this', 'who's with me', or wants to know "
        "about a face in front of them. Opens camera, captures, matches "
        "against the people graph. Returns STEP=identified|low_confidence|"
        "no_match|no_face|cancelled|unavailable with handling hints.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'get_help',
    description:
        "Surface caregiver contact and emotional support when the patient "
        "expresses distress, fear, disorientation, or explicitly asks for "
        "help. Skip for vague or calm uncertainty — reply in prose. "
        "Returns STEP=presence|reflect|caregiver|map_home with handling "
        "hints.",
    parameters: {'type': 'object', 'properties': {}},
  ),
  Tool(
    name: 'create_reminder',
    description:
        "Schedule a reminder that fires at a specific time. Use when "
        "patient asks to be reminded of a task at a trigger time (e.g. "
        "'remind me to water the plant at 5pm'). For facts without a "
        "trigger time, use make_note. Runs a duplicate check first; "
        "returns STEP=duplicate_check|created with handling hints.",
    parameters: {
      'type': 'object',
      'properties': {
        'title': {
          'type': 'string',
          'description': "Short label for the reminder, e.g. 'water the plant'.",
        },
        'trigger_at': {
          'type': 'string',
          'description':
              "When the reminder should fire, in the patient's natural language "
              "— e.g. '5pm', 'tomorrow morning', 'in 2 hours'. Pass the words "
              'through verbatim; the dispatcher parses them. Do not convert to ISO 8601.',
        },
        'confirm': {
          'type': 'boolean',
          'description':
              'Set true to skip the duplicate check and force-create. Use only '
              'after the tool returned STEP=duplicate_check on a previous call '
              "this turn AND you judge the new reminder is genuinely different.",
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
  String? caregiverPhone,
  double? distanceFromHomeKm,
  String? currentLocation,
  DateTime? now,
  Future<IdentificationOutcome> Function()? identifyFromCamera,
}) async {
  switch (name) {
    case 'make_note':
      return _makeNote(store, _str(args, 'topic'), _str(args, 'content'));
    case 'lookup':
      return _lookup(store, _str(args, 'topic'));
    case 'tell_me_about':
      return _tellMeAbout(store, _str(args, 'query'));
    case 'check_meds':
      return _checkMeds(store);
    case 'today_summary':
      return _todaySummary(store, now ?? DateTime.now());
    case 'where_am_i':
      return whereAmIStep(currentLocation);
    case 'whos_with_me':
      final outcome = identifyFromCamera == null
          ? const IdentificationOutcome.unavailable()
          : await identifyFromCamera();
      return whosWithMeStep(outcome);
    case 'get_help':
      return getHelpStep(
        helpState ?? HelpProtocolState(),
        caregiverPhone,
        distanceFromHomeKm,
      );
    case 'create_reminder':
      return _createReminder(
        store,
        _str(args, 'title'),
        _str(args, 'trigger_at'),
        now ?? DateTime.now(),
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

// ─── Tool implementations ────────────────────────────────────────────────────

String _makeNote(ZekraStore store, String topic, String content) {
  final note = NoteEntity(
    uid: 'n_${DateTime.now().millisecondsSinceEpoch}',
    topic: topic,
    content: content,
    category: DecayCategory.volatile_.value,
  );
  store.putNote(note);
  return 'saved: $topic = $content\n'
      '[Reply:\n'
      ' Don\'t say: "I\'ve noted", "got it", "got that down", "saved", "noted", "stored"\n'
      ' Say: just the fact, restated using <content> verbatim from above.\n'
      ' Examples (the location MUST come from <content>, not these):\n'
      '   topic=wallet, content="in the dresser drawer" → "Your wallet is in the dresser drawer."\n'
      '   topic=morning_routine, content="walk at 8am" → "You walk at 8am."\n'
      '   topic=glasses, content="on the bedside table" → "Your glasses are on the bedside table."]';
}

String _lookup(ZekraStore store, String topic) {
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) {
    // Fuzzy: surface neighboring topics so the model has real data to ground
    // in, instead of having to invent common-place priors from a hint.
    final fuzzy = store.notesByTopicSubstring(topic);
    if (fuzzy.isNotEmpty) {
      final fuzzyLines = fuzzy.take(5).map((n) =>
          '- ${n.topic}: ${n.content}');
      return "No exact match for '$topic'. Related saved notes:\n"
          '${fuzzyLines.join('\n')}\n'
          '[Reply: surface ONLY the related note(s) listed above, in 1-2 '
          'sentences. Use the location from each line verbatim — do not '
          'invent or substitute a different location.\n'
          ' Shape (replace bracketed parts with the actual lines):\n'
          '   "I have your <topic1> <content1>, and your <topic2> <content2>. '
          'Were you thinking of one of those?"]';
    }
    return "No observations saved for '$topic'.\n"
        '[Reply:\n'
        ' The tool returned NO saved location for this $topic. Your reply '
        'must NOT contain any specific location at all on the first turn. '
        'Reassure only.\n'
        '  Example: "Don\'t worry, they\'ll turn up."\n'
        '  Example: "It\'s okay — they\'re around somewhere."\n'
        ' If the patient pushes back ("but I really need them"), suggest they '
        'LOOK in a common spot — phrase as a suggestion to CHECK, never as a '
        'claim. Pick ONE spot from this rotating list: coat pocket, the spot '
        'near the door, the bedside drawer, the counter near the entryway, '
        'a coat hung up earlier. Vary which one you pick across calls.\n'
        '  Example: "Try your coat pocket first — they often end up there."\n'
        '  Example: "Have a look near the door — that\'s a common spot."\n'
        '  Example: "Maybe check the bedside drawer."\n'
        ' If they sound anxious or distressed, call get_help.]';
  }

  final counts = <String, int>{};
  final latest = <String, DateTime>{};
  for (final note in notes) {
    counts[note.content] = (counts[note.content] ?? 0) + 1;
    final observed = DateTime.tryParse(note.observedAt) ?? DateTime.now();
    final prev = latest[note.content];
    if (prev == null || observed.isAfter(prev)) {
      latest[note.content] = observed;
    }
  }

  final sorted = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

  final lines = sorted.map((entry) {
    final count = entry.value;
    final lastObserved = latest[entry.key]!;
    final isCurrent = entry.key == sorted.first.key;
    final tag = isCurrent ? 'CURRENT' : 'alternative (${count}x)';
    return '- ${entry.key} [$tag, last: ${lastObserved.toIso8601String().substring(0, 16)}]';
  });

  return "Observations for '$topic':\n${lines.join('\n')}\n"
      '[Reply:\n'
      ' Patient asking and you have a CURRENT record: restate the CURRENT '
      'observation\'s content verbatim. Do NOT substitute a different '
      'location — use only what the line above says.\n'
      ' Shape: "Your <topic> <verbatim content from the CURRENT line>."\n'
      ' Examples (the location MUST come from the CURRENT line, not these):\n'
      '   topic=wallet, CURRENT="in the dresser drawer" → "Your wallet is in the dresser drawer."\n'
      '   topic=glasses, CURRENT="on the nightstand" → "Your glasses are on the nightstand."\n'
      ' Patient just said the saved location is wrong: acknowledge the saved '
      'location is stale and ask where they see them now. Use the saved '
      'content verbatim, do not invent a different prior location.\n'
      '  Example: "They were <verbatim CURRENT content> last — where do you '
      'see them now?"\n'
      '  Example: "They\'ve moved then. Where are they?"]';
}

/// Cap on memories included alongside a single-person card. We only need
/// 1-2 to give the model enough material to weave warmly without dumping.
const int _maxMemoriesPerPersonCard = 3;

/// Cap on memory hits for keyword search before the dispatcher asks the
/// model to disambiguate.
const int _maxMemoryKeywordHits = 5;

/// Resolve [query] cascade-style: name → relation alias → kinship → memory
/// keyword → none. Returns a STEP-tagged result tailored to each branch:
///   - STEP=person, single: card + recent memories
///   - STEP=person, multiple: name list with one-line context
///   - STEP=memory, single: memory + connected people
///   - STEP=memory, multiple: titles + dates + people
///   - STEP=none: honest hedge
///
/// The dispatcher does the classification deterministically; the model
/// just passes the patient's phrase through. This keeps tool-selection
/// simple for the small fine-tuned LM and makes the resolution unit-testable.
String _tellMeAbout(ZekraStore store, String query) {
  if (query.isEmpty) {
    return 'I need a name or topic to look up. Tell me who or what you mean.\n'
        '[Reply: one short question to anchor on a name or topic. Example: "Who do you have in mind?"]';
  }

  // 1. Exact name match — highest precision; the patient said a real name.
  final byName = store.findPeopleByName(query);
  if (byName.isNotEmpty) return _renderPeopleStep(store, query, byName);

  // 2. Relation / kinship alias — "my doctor", "Mom", "best friend".
  final role = RelationRole.fromAlias(query);
  if (role != null) {
    final byRelation = store.findPeopleByRelationToSelf(role);
    if (byRelation.isNotEmpty) return _renderPeopleStep(store, query, byRelation);
    return _renderNoneStep(query, hint:
        "no one matches '$query'. Say so plainly, then ask one open question. "
        "Example: \"I don't have anyone called '$query' on my side. Was there "
        "someone specific you were thinking of?\". Don't say \"I don't have a record\".");
  }

  // 3. Memory keyword search — title first (high precision), then description.
  final byTitle = store.searchMemoriesByTitle(query);
  if (byTitle.isNotEmpty) return _renderMemoriesStep(query, byTitle);
  final byDescription = store.searchMemoriesByDescription(query);
  if (byDescription.isNotEmpty) return _renderMemoriesStep(query, byDescription);

  // 4. Nothing matched.
  return _renderNoneStep(query, hint:
      "no person, relation, or memory matches '$query'. Say so plainly, then "
      "ask one open question to anchor on. Don't say \"I don't have a record\".");
}

String _renderPeopleStep(
  ZekraStore store,
  String query,
  List<PersonEntity> people,
) {
  final snapshot = store.relationGraphSnapshot();

  if (people.length == 1) {
    final person = people.first;
    final relation = describeRelationToSelf(person.uid, snapshot);
    final memories = store.memoriesForPerson(person.uid).take(_maxMemoriesPerPersonCard);
    final lines = <String>[
      'STEP=person',
      'Person: ${person.name} ($relation)',
    ];
    if ((person.description ?? '').isNotEmpty) {
      lines.add('Context: ${person.description}');
    }
    if (memories.isEmpty) {
      lines.add('No shared memories saved yet.');
    } else {
      lines.add('Recent memories:');
      for (final (i, m) in memories.indexed) {
        final dateBit = m.date != null ? ' (${m.date})' : '';
        lines.add('  ${i + 1}. ${m.title}$dateBit — ${m.description}');
      }
    }
    lines.add('[Reply: state the relationship + one specific detail in 1-2 sentences. '
        'For "who is X": relation + one anchor fact. For "tell me about X": '
        'one vivid memory moment with a year. Never ask "do you remember" or '
        '"do you recognize". Don\'t list — pick one moment.]');
    return lines.join('\n');
  }

  // Multiple matches — list + ask which.
  final lines = <String>[
    'STEP=person_multiple',
    "Multiple matches for '$query':",
  ];
  for (final (i, person) in people.take(_maxAmbiguousPeopleSurfaced).indexed) {
    final relation = describeRelationToSelf(person.uid, snapshot);
    final descRaw = person.description ?? '';
    final desc = descRaw.isNotEmpty ? ' — $descRaw' : '';
    lines.add('  ${i + 1}. ${person.name} ($relation)$desc');
  }
  lines.add('[Reply: list each by name + relation in one sentence. Then ask which one. '
      'Example: "There\'s Sarah your daughter and Sarah from the book club. '
      'Which one were you thinking of?"]');
  return lines.join('\n');
}

String _renderMemoriesStep(String query, List<MemoryEntity> memories) {
  final hits = memories.take(_maxMemoryKeywordHits).toList();

  if (hits.length == 1) {
    final m = hits.first;
    final lines = <String>[
      'STEP=memory',
      'Memory: ${m.title}${m.date != null ? ' (${m.date})' : ''}',
      m.description,
    ];
    final people = m.people.toList();
    if (people.isNotEmpty) {
      final names = people.map((p) => p.name).join(', ');
      lines.add('With: $names');
    }
    lines.add('[Reply: tell the memory as one moment in 1-2 sentences. Include '
        'the year and who was there. No list. Never ask "do you remember".]');
    return lines.join('\n');
  }

  // Multiple memories matched the keyword.
  final lines = <String>[
    'STEP=memory_multiple',
    "Memories matching '$query':",
  ];
  for (final (i, m) in hits.indexed) {
    final dateBit = m.date != null ? ' (${m.date})' : '';
    final names = m.people.map((p) => p.name).toList();
    final withBit = names.isEmpty ? '' : ' [with ${names.join(', ')}]';
    lines.add('  ${i + 1}. ${m.title}$dateBit$withBit');
  }
  lines.add('[Reply: list each memory by title + year + who was there, '
      'one short line each. Then ask which to dive into.]');
  return lines.join('\n');
}

String _renderNoneStep(String query, {required String hint}) {
  return 'STEP=none\n[Reply: $hint]';
}

/// Window during which an overdue dose, once surfaced to the patient, is
/// returned with a softer "ALREADY MENTIONED" tag rather than a fresh
/// OVERDUE alert. Stops the agent re-nagging when the patient asks again.
const _overdueMentionCooldown = Duration(minutes: 30);

/// In-memory cooldown registry keyed by `MedScheduleEntity.uid`. Tracks the
/// last time an overdue dose was surfaced so subsequent calls within the
/// cooldown window return a softer "already mentioned" tag. Resets on
/// app restart (which is fine — fresh alert after a session boundary is
/// the correct behavior).
final Map<String, DateTime> _overdueLastMentioned = {};

String _checkMeds(ZekraStore store) {
  final schedules = store.listActiveSchedules();
  if (schedules.isEmpty) {
    return 'No medication schedules found. A caregiver can set these up for you.\n'
        '[Reply: echo the tool result in one short sentence and stop. The '
        'reply must be ONLY about the schedule setup status — no claims '
        'about doses, taking, or medication names.\n'
        ' Examples (vary the wording, all say the same fact):\n'
        '   "No medication schedule is set up yet — a caregiver can add one."\n'
        '   "There\'s nothing on file for medications. A caregiver can set that up."\n'
        '   "No schedule yet. A caregiver can add one for you."]';
  }

  final now = DateTime.now();
  final lines = <String>[];
  for (final sched in schedules) {
    final med = '${sched.medication} ${sched.dosage}';
    final times = sched.times.join(', ');
    final logs = store.logsForSchedule(sched.uid, todayOnly: true);
    final pastDue = _pastDueTimes(sched.times, now);
    final outstanding = pastDue.length - logs.length;

    final String status;
    if (logs.length >= sched.times.length) {
      status = 'TAKEN';
      // Once taken, clear cooldown — future overdue events should re-alert.
      _overdueLastMentioned.remove(sched.uid);
    } else if (outstanding > 0) {
      final missingFrom = pastDue[pastDue.length - outstanding];
      final last = _overdueLastMentioned[sched.uid];
      final mentionedRecently =
          last != null && now.difference(last) < _overdueMentionCooldown;
      if (mentionedRecently) {
        final minsAgo = now.difference(last).inMinutes;
        status = 'OVERDUE since $missingFrom — ALREADY MENTIONED $minsAgo min ago '
            '(reply briefly only if the patient asks; do not re-nudge)';
      } else {
        status = 'OVERDUE since $missingFrom — NOT YET TAKEN';
        _overdueLastMentioned[sched.uid] = now;
      }
    } else {
      status = 'PENDING (not yet due)';
    }
    lines.add('- $med at $times — $status');
  }

  return "Today's medications:\n${lines.join('\n')}\n"
      '[Reply: state ONLY what the lines above say. Use medication names and '
      'times verbatim. Do not invent doses or claim something is TAKEN unless '
      'the line says TAKEN. Do not claim something is OVERDUE unless the line '
      'says OVERDUE.\n'
      ' Shape: "<medication> <dosage> at <time> — <status restated naturally>."\n'
      ' Examples (the medication, time, and status MUST come from the lines, not these):\n'
      '   line="- Donepezil 5mg at 09:00 — TAKEN" → "Your Donepezil 5mg at 9 is taken."\n'
      '   line="- Aricept 10mg at 09:00 — OVERDUE since 09:00 — NOT YET TAKEN" → '
      '"Your Aricept 10mg was due at 9 — still pending."\n'
      '   line="- Donepezil 5mg at 21:00 — PENDING (not yet due)" → "Your Donepezil 5mg is coming up at 9 tonight."]';
}

String _todaySummary(ZekraStore store, DateTime now) {
  final parts = <String>[];

  final reminders = store.listReminders(pendingOnly: true);
  if (reminders.isNotEmpty) {
    parts.add('Due today:\n${reminders.map((r) => '  - ${_formatReminder(r)}').join('\n')}');
  }

  final schedules = store.listActiveSchedules();
  if (schedules.isNotEmpty) {
    final freshOverdue = <String>[];
    final mentionedOverdue = <String>[];
    for (final sched in schedules) {
      final pastDue = _pastDueTimes(sched.times, now);
      final logs = store.logsForSchedule(sched.uid, todayOnly: true);
      final outstanding = pastDue.length - logs.length;
      if (outstanding > 0) {
        final missingFrom = pastDue[pastDue.length - outstanding];
        final last = _overdueLastMentioned[sched.uid];
        final mentionedRecently =
            last != null && now.difference(last) < _overdueMentionCooldown;
        if (mentionedRecently) {
          final minsAgo = now.difference(last).inMinutes;
          mentionedOverdue.add(
            '  - ${sched.medication} ${sched.dosage} '
            'at $missingFrom — ALREADY MENTIONED $minsAgo min ago',
          );
        } else {
          freshOverdue.add(
            '  - ${sched.medication} ${sched.dosage} '
            'at $missingFrom — NOT YET TAKEN (still pending)',
          );
          _overdueLastMentioned[sched.uid] = now;
        }
      } else if (logs.length >= sched.times.length) {
        // All logged today — clear cooldown so future overdue re-alerts.
        _overdueLastMentioned.remove(sched.uid);
      }
    }
    if (freshOverdue.isNotEmpty) {
      parts.add(
        "Doses you have NOT taken yet today (the patient still needs to "
        "take these — confirm with them, do not say they're done):\n"
        "${freshOverdue.join('\n')}",
      );
    }
    if (mentionedOverdue.isNotEmpty) {
      parts.add(
        "Already-mentioned overdue doses (do NOT re-nudge unless the "
        "patient asks):\n${mentionedOverdue.join('\n')}",
      );
    }
  }

  if (parts.isEmpty) return "Nothing scheduled for today. It's a quiet day!";
  return parts.join('\n\n');
}

/// Window where surfacing the map-home button is more useful than verbal
/// presence. Below 0.1 km the patient is essentially at home (map is silly,
/// and GPS jitter at this scale is unreliable); at or above 1.5 km walking
/// back isn't realistic and the verbal ramp / caregiver flow is the right
/// tool.
const mapHomeMinKm = 0.1;
const mapHomeMaxKm = 1.5;

/// Pure dispatcher for `where_am_i`. `currentLocation` is the live result of
/// `LocationService.inferLocation()` — a saved `PlaceEntity.label` ("Home",
/// "Doctor's Office") on a Wi-Fi or GPS hit, otherwise `'unknown'` (or null
/// if the agent hasn't refreshed location yet).
///
/// Per-STEP handling hints are appended to the result so the model gets
/// reply guidance at the moment it needs it (post-dispatch). This keeps
/// the tool description short — its only job is to tell the model WHEN
/// to call. ~60 tokens saved permanently from the KV cache.
String whereAmIStep(String? currentLocation) {
  if (currentLocation == null ||
      currentLocation.isEmpty ||
      currentLocation == 'unknown') {
    return 'STEP=unknown\n'
        '[Reply: state you\'re not sure where they are right now, then ask '
        '"what do you see around you?". Never guess. Only call get_help if '
        'they sound distressed.]';
  }
  return 'STEP=at_known_place\n'
      'place: $currentLocation\n'
      '[Reply: state where they are in one sentence. If it is "Home", say '
      '"you\'re at home" plainly.]';
}

/// Outcome of a `whos_with_me` camera capture + face search round-trip.
///
/// The chat tab supplies the `identifyFromCamera` callback that produces
/// these. `whos_with_me` is the only tool that drives a UI interaction
/// mid-dispatch — every other tool is a pure data lookup.
enum IdentifyStatus { matched, noMatch, noFace, cancelled, unavailable }

class IdentificationOutcome {
  final IdentifyStatus status;
  final CandidateContext? match;

  const IdentificationOutcome._(this.status, this.match);

  const IdentificationOutcome.matched(CandidateContext context)
      : this._(IdentifyStatus.matched, context);
  const IdentificationOutcome.noMatch() : this._(IdentifyStatus.noMatch, null);
  const IdentificationOutcome.noFace() : this._(IdentifyStatus.noFace, null);
  const IdentificationOutcome.cancelled()
      : this._(IdentifyStatus.cancelled, null);
  const IdentificationOutcome.unavailable()
      : this._(IdentifyStatus.unavailable, null);
}

/// Pure dispatcher for `whos_with_me`. Maps the [IdentificationOutcome] to a
/// STEP-prefixed string the model branches on. `matched` splits into
/// `identified` / `low_confidence` based on the cosine score crossing
/// [confidenceHigh] — `searchByVector` already drops anything below
/// [confidenceLow], so a `matched` outcome is guaranteed at least low-tier.
String whosWithMeStep(IdentificationOutcome outcome) {
  switch (outcome.status) {
    case IdentifyStatus.unavailable:
      return "STEP=unavailable\n"
          "[Reply: don't pretend to see — say you can't see right now.]";
    case IdentifyStatus.cancelled:
      return "STEP=cancelled\n"
          "[Reply: one short acknowledgement. Don't pry.]";
    case IdentifyStatus.noFace:
      return "STEP=no_face\n"
          "[Reply: ask the patient to try the photo again with a clearer view.]";
    case IdentifyStatus.noMatch:
      return "STEP=no_match\n"
          "[Reply: say \"I don't recognize them — could you tell me who "
          "they are?\". Never invent identity.]";
    case IdentifyStatus.matched:
      final match = outcome.match!;
      final candidate = match.candidate;
      final tier = candidate.score >= confidenceHigh
          ? 'identified'
          : 'low_confidence';
      final hint = tier == 'identified'
          ? "[Reply: state name + relationship + one specific memory in "
              "1-2 sentences. Never ask \"do you remember\" or "
              "\"do you recognize\".]"
          : "[Reply: open with \"I think this might be ...\" + name + one "
              "memory cue. Don't claim certainty.]";
      final lines = <String>[
        'STEP=$tier',
        'name: ${candidate.personName}',
        'relationship: ${match.relationship}',
      ];
      if (match.description.isNotEmpty) {
        lines.add('description: ${match.description}');
      }
      if (match.memories.isNotEmpty) {
        lines.add('memories:');
        for (final memory in match.memories.take(_maxMemoriesSurfaced)) {
          final title = memory['title'] ?? '';
          final description = memory['description'] ?? '';
          final tail = description.isNotEmpty ? ' — $description' : '';
          lines.add('- $title$tail');
        }
      }
      lines.add(hint);
      return lines.join('\n');
  }
}

/// Pure protocol logic for `get_help`. Public so it can be unit-tested
/// without spinning up a `ZekraStore`. Branches the response based on call
/// count (`state.nextStep`) and optional GPS distance from home.
String getHelpStep(
  HelpProtocolState state,
  String? caregiverPhone,
  double? distanceFromHomeKm,
) {
  // First-call branching: GPS shows the patient is close to home but
  // disoriented — surface the map-home button instead of the verbal ramp.
  // Consume a step so a follow-up call escalates to reflect.
  if (state.nextStep == 0 &&
      distanceFromHomeKm != null &&
      distanceFromHomeKm > mapHomeMinKm &&
      distanceFromHomeKm < mapHomeMaxKm) {
    state.advance();
    return 'STEP=map_home\n'
        '[Reply: one sentence: "you\'re close to home, the way is on your '
        'screen". No further questions.]';
  }

  final step = state.advance();
  switch (step) {
    case 0:
      return 'STEP=presence\n'
          '[Reply: one sentence acknowledging the feeling. No solution. '
          'No caregiver. No breathing or grounding instructions.]';
    case 1:
      return 'STEP=reflect\n'
          '[Reply: name what you sense ("you sound worried") + one open '
          'question. No caregiver yet.]';
    default:
      final phone = (caregiverPhone == null || caregiverPhone.isEmpty)
          ? 'no caregiver phone saved yet'
          : caregiverPhone;
      return 'STEP=caregiver\n'
          'phone: $phone\n'
          '[Reply: read the phone number digit by digit, suggest making '
          'the call together. Never say "I\'ll call them" — the patient '
          'or someone with them dials. If no phone is saved, say so '
          'plainly and stay present.]';
  }
}

/// Window around `triggerAt` within which a same-titled pending reminder is
/// treated as a likely duplicate. Five minutes is tight enough to spare
/// genuinely-staggered repeats ("call Sarah at 3pm" and "call Sarah at 3:30")
/// while catching the dementia-repetition case ("remind me to take my pills
/// at 5pm" said three times).
const _duplicateWindow = Duration(minutes: 5);

String _createReminder(
  ZekraStore store,
  String title,
  String triggerAtRaw,
  DateTime now, {
  bool confirm = false,
}) {
  if (title.isEmpty) {
    return 'I need a short title to set a reminder. What should it be about?';
  }
  if (triggerAtRaw.isEmpty) {
    return "I need a time too — say when, like 'at 5pm' or 'tomorrow morning'.";
  }

  final parsed = Chrono.parseDate(triggerAtRaw, ref: now);
  if (parsed == null) {
    return "I couldn't read '$triggerAtRaw' as a time. Try 'at 5pm' or 'tomorrow morning'.";
  }

  if (!confirm) {
    final matches = _findDuplicateReminders(store, title, parsed);
    if (matches.isNotEmpty) {
      final lines = matches.map((r) {
        final when = r.triggerAt != null
            ? DateTime.tryParse(r.triggerAt!)
                    ?.toLocal()
                    .toIso8601String()
                    .substring(0, 16) ??
                'anytime'
            : 'anytime';
        return '- ${r.title} at $when';
      }).join('\n');
      return 'STEP=duplicate_check\n$lines';
    }
  }

  final reminder = ReminderEntity(
    uid: 'r_${now.millisecondsSinceEpoch}',
    title: title,
    triggerAt: parsed.toIso8601String(),
    category: 'todo',
  );
  store.putReminder(reminder);
  // Show local wall-clock time in the tool result. `Chrono.parseDate` returns
  // a UTC DateTime when given a UTC `ref` and a local one when given local —
  // either way, `.toLocal()` normalizes for display so the model never echoes
  // a UTC ISO that looks 4-hours-shifted from what the patient said.
  return 'STEP=created\n'
      'title: $title\n'
      'at: ${parsed.toLocal().toIso8601String().substring(0, 16)}\n'
      '[Reply: confirm the reminder is set, using the title and time verbatim '
      'from above. The reminder fires from the system; the assistant only '
      'acknowledges that it is scheduled.\n'
      ' Shape: "That\'s set: <title> at <time>." OR "<title> — set for <time>."\n'
      ' Examples (use the actual title and time, not these):\n'
      '   title="water the plant", time="17:00" → "That\'s set: water the plant at 5pm."\n'
      '   title="call Sarah", time="15:30" → "Call Sarah — set for 3:30pm."]';
}

/// Returns pending reminders whose title fuzzy-matches `title` and whose
/// `triggerAt` falls within [_duplicateWindow] of `parsed`.
///
/// Title match: token-Jaccard ≥ 0.5 OR one normalized title is a substring
/// of the other. Cheap, dependency-free, and tolerant of "take my pills" vs
/// "pills" vs "take pills".
List<ReminderEntity> _findDuplicateReminders(
  ZekraStore store,
  String title,
  DateTime parsed,
) {
  final normalized = _normalizeTitle(title);
  if (normalized.isEmpty) return const [];
  final tokens = normalized.split(' ').toSet();
  final earliest = parsed.subtract(_duplicateWindow);
  final latest = parsed.add(_duplicateWindow);

  final matches = <ReminderEntity>[];
  for (final r in store.listReminders(pendingOnly: true)) {
    if (r.triggerAt == null) continue;
    final rTime = DateTime.tryParse(r.triggerAt!);
    if (rTime == null) continue;
    if (rTime.isBefore(earliest) || rTime.isAfter(latest)) continue;

    final rNormalized = _normalizeTitle(r.title);
    if (rNormalized.isEmpty) continue;
    if (rNormalized == normalized ||
        rNormalized.contains(normalized) ||
        normalized.contains(rNormalized)) {
      matches.add(r);
      continue;
    }
    final rTokens = rNormalized.split(' ').toSet();
    final intersect = tokens.intersection(rTokens).length;
    final union = tokens.union(rTokens).length;
    if (union > 0 && intersect / union >= 0.5) {
      matches.add(r);
    }
  }
  return matches;
}

const _stopwords = {
  'a',
  'an',
  'and',
  'at',
  'in',
  'me',
  'my',
  'of',
  'on',
  'the',
  'to',
};

String _normalizeTitle(String title) {
  final lower = title.toLowerCase();
  final stripped = lower.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  final tokens = stripped
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty && !_stopwords.contains(t))
      .toList();
  return tokens.join(' ');
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String _formatReminder(ReminderEntity r) {
  final when = r.triggerAt != null
      ? (DateTime.tryParse(r.triggerAt!)
              ?.toLocal()
              .toIso8601String()
              .substring(11, 16) ??
          'anytime')
      : 'anytime';
  final body = r.content.isNotEmpty ? ' — ${r.content}' : '';
  var suffix = '';
  if (r.medSchedule.targetId != 0) suffix = ' (medication)';
  if (r.event.targetId != 0) suffix = ' (event)';
  return '$when: ${r.title}$body$suffix';
}

List<String> _pastDueTimes(List<String> times, DateTime now) {
  final past = <String>[];
  for (final t in times) {
    final parts = t.split(':');
    if (parts.length < 2) continue;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) continue;
    final scheduled = DateTime(now.year, now.month, now.day, hour, minute);
    if (!scheduled.isAfter(now)) past.add(t);
  }
  return past;
}
