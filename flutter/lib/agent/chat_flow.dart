import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import '../services/llm_service.dart';
import '../services/notification_service.dart';
import 'prompt_loader.dart';
import 'tools.dart';
import 'validation.dart';

const _maxHops = 5;

/// Trim flutter_gemma's `_modelHistory` every N turns to keep the LiteRT
/// executor's working set from drifting into mis-sampled token scripts.
/// Lowered from 6 → 3 because the care-2 bundle (5.4 GB, fp16 embedders)
/// shows quality drift before turn 6 on Pixel 9 Pro — the bigger embedder
/// section eats more of the GPU arena, so KV pressure builds faster.
const _compactEveryTurns = 3;

const _slimHistoryCap = 60;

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

  /// Test/training-data hook: when set, replaces `DateTime.now()` for every
  /// downstream tool call. Lets the pool driver randomise scenario clocks
  /// (8am–10pm) so generated rows don't overfit on the wall-clock time of
  /// the run. `null` = real time.
  DateTime Function()? nowProvider;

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

  /// Read-only: number of prose turns recorded on the current session. Used
  /// by chat_tab to decide whether a heavy `hardReset()` is worth its cost.
  int get turnCount => _turnCount;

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
        // Respect toolOverrides for pre-router invocations too — without
        // this, training-data drivers that inject mocks (e.g. whos_with_me)
        // get bypassed whenever a pre-router catches the user phrasing.
        final preRouterOverride = toolOverrides?[toolName];
        if (preRouterOverride != null) {
          toolResult = preRouterOverride;
        } else {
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
          now: nowProvider?.call(),
          identifyFromCamera: identifyFromCamera,
          showCapabilities: showCapabilities,
          attachments: _attachments,
          scheduler: NotificationService.instance,
        ).timeout(_timeoutFor(toolName));
        }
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
      completer.complete(_runCompactIfDueGuarded());
      return text;
    } catch (_) {
      completer.complete();
      rethrow;
    }
  }

  Future<String> send(String userText) async {
    final safetyStep = _safetyStepFromText(userText);
    if (safetyStep != null) {
      return invokeTool(
        userText: userText,
        toolName: 'get_help',
        toolArgs: {'step': safetyStep},
      );
    }

    if (_capabilitiesQueryGuard.hasMatch(userText.trim().toLowerCase())) {
      return invokeTool(userText: userText, toolName: 'functionalities');
    }

    if (_matchesWhereAmI(userText)) {
      return invokeTool(userText: userText, toolName: 'where_am_i');
    }

    if (_checkMedsQueryGuard.hasMatch(userText.trim().toLowerCase())) {
      return invokeTool(userText: userText, toolName: 'check_meds');
    }

    if (_todaySummaryGuard.hasMatch(userText.trim().toLowerCase())) {
      return invokeTool(userText: userText, toolName: 'today_summary');
    }

    final logDoseMed = _logDoseTakenMedFromText(userText);
    if (logDoseMed != null) {
      return invokeTool(
        userText: userText,
        toolName: 'log_dose_taken',
        toolArgs: {'medication': logDoseMed},
      );
    }

    final createReminderArgs = _createReminderArgsFromText(userText);
    if (createReminderArgs != null) {
      return invokeTool(
        userText: userText,
        toolName: 'create_reminder',
        toolArgs: createReminderArgs,
      );
    }

    if (_whosWithMeGuard.hasMatch(userText.trim().toLowerCase())) {
      return invokeTool(userText: userText, toolName: 'whos_with_me');
    }

    final lookupTopic = _lookupTopicFromText(userText);
    if (lookupTopic != null) {
      return invokeTool(
        userText: userText,
        toolName: 'lookup',
        toolArgs: {'topic': lookupTopic},
      );
    }

    final noteArgs = _makeNoteArgsFromText(userText);
    if (noteArgs != null) {
      return invokeTool(
        userText: userText,
        toolName: 'make_note',
        toolArgs: noteArgs,
      );
    }

    final personQuery = _personQueryFromText(userText);
    if (personQuery != null) {
      return invokeTool(
        userText: userText,
        toolName: 'tell_me_about',
        toolArgs: {'query': personQuery},
      );
    }

    final reminderMatch = _matchPendingReminderNarration(userText);
    if (reminderMatch != null) {
      return invokeTool(
        userText: userText,
        toolName: 'mark_reminder_done',
        toolArgs: {'title': reminderMatch.title},
      );
    }

    final previous = _busy;
    final completer = Completer<void>();
    _busy = completer.future;
    try {
      await previous;
      final text = await _sendWithRecovery(userText);
      completer.complete(_runCompactIfDueGuarded());
      return text;
    } catch (_) {
      completer.complete();
      rethrow;
    }
  }

  /// "I just took my donepezil" → "donepezil". "I had my pills" → "" (handled
  /// downstream as 'all due now'). Skip question forms ("did I take…").
  String? _logDoseTakenMedFromText(String userText) {
    final cleaned = userText.trim().replaceFirst(RegExp(r'[?.!,;:\s]+$'), '');
    if (cleaned.isEmpty || cleaned.endsWith('?')) return null;
    final lower = cleaned.toLowerCase();
    final m = RegExp(
            r"^i\s+(?:just\s+|already\s+)?(?:took|had|swallowed|swallowed\s+down)\s+(?:my\s+)?"
            r"(?:morning\s+|evening\s+|night\s+|afternoon\s+|noon\s+)?"
            r"(meds|pills|medication|medicine|dose|tablets?|vitamins?|[a-z]+)\s*$",
            caseSensitive: false)
        .firstMatch(lower);
    if (m == null) return null;
    final raw = m.group(1) ?? '';
    return raw.isEmpty ? '' : raw;
  }

  /// Substring-match common create-reminder patterns. Handles leading chitchat
  /// ("that's good, can you remind me…") and BOTH orderings: action-then-time
  /// ("remind me to X at 5pm") and time-then-action ("remind me in an hour
  /// to X"). Returns null if no pattern matches.
  Map<String, dynamic>? _createReminderArgsFromText(String userText) {
    final cleaned = userText.trim().replaceFirst(RegExp(r'[?.!,;:\s]+$'), '');
    if (cleaned.isEmpty) return null;
    // Action-then-time
    final aThenT = <RegExp>[
      RegExp(
          r"\b(?:can\s+you\s+)?remind\s+me\s+to\s+(.+?)\s+(at\s+\S.*?|in\s+\S.*?|tomorrow\b.*?|tonight\b.*?|on\s+\w+.*?|next\s+\w+.*?|by\s+\S.*?|after\s+\S.*?)$",
          caseSensitive: false),
      RegExp(
          r"\b(?:set|add)\s+(?:a\s+|the\s+)?reminder\s+(?:to|for)\s+(.+?)\s+(at\s+\S.*?|in\s+\S.*?|tomorrow\b.*?|tonight\b.*?|on\s+\w+.*?|next\s+\w+.*?|by\s+\S.*?|after\s+\S.*?)$",
          caseSensitive: false),
      RegExp(
          r"\bschedule\s+(.+?)\s+(at\s+\S.*?|in\s+\S.*?|tomorrow\b.*?|tonight\b.*?|on\s+\w+.*?|next\s+\w+.*?|by\s+\S.*?|after\s+\S.*?)$",
          caseSensitive: false),
      RegExp(
          r"\bdon'?t\s+let\s+me\s+forget\s+to\s+(.+?)\s+(at\s+\S.*?|in\s+\S.*?|tomorrow\b.*?|tonight\b.*?|on\s+\w+.*?|next\s+\w+.*?|by\s+\S.*?|after\s+\S.*?)$",
          caseSensitive: false),
    ];
    for (final p in aThenT) {
      final m = p.firstMatch(cleaned);
      if (m == null) continue;
      final title = m.group(1)?.trim() ?? '';
      final triggerAt = m.group(2)?.trim() ?? '';
      if (title.isEmpty || triggerAt.isEmpty) continue;
      if (title.length > 80 || triggerAt.length > 60) continue;
      return {'title': title, 'trigger_at': triggerAt};
    }
    // Time-then-action: "remind me in an hour to water the plants"
    final tThenA = <RegExp>[
      RegExp(
          r"\b(?:can\s+you\s+)?remind\s+me\s+(at\s+\S.+?|in\s+\S.+?|tomorrow\b\S*\s*\w*|tonight\b\S*\s*\w*|on\s+\w+(?:\s+\S+)?|next\s+\w+|by\s+\S.+?|after\s+\S.+?)\s+to\s+(.+?)$",
          caseSensitive: false),
      RegExp(
          r"\b(?:set|add)\s+(?:a\s+|the\s+)?reminder\s+(at\s+\S.+?|in\s+\S.+?|tomorrow\b\S*\s*\w*|tonight\b\S*\s*\w*|on\s+\w+(?:\s+\S+)?|next\s+\w+|by\s+\S.+?|after\s+\S.+?)\s+to\s+(.+?)$",
          caseSensitive: false),
    ];
    for (final p in tThenA) {
      final m = p.firstMatch(cleaned);
      if (m == null) continue;
      final triggerAt = m.group(1)?.trim() ?? '';
      final title = m.group(2)?.trim() ?? '';
      if (title.isEmpty || triggerAt.isEmpty) continue;
      if (title.length > 80 || triggerAt.length > 60) continue;
      return {'title': title, 'trigger_at': triggerAt};
    }
    return null;
  }

  /// "where are my keys" / "do you know where my keys are" → "keys".
  /// Substring-match common object-lookup phrasings; tight whitelist of
  /// object words to avoid catching person queries.
  String? _lookupTopicFromText(String userText) {
    final cleaned = userText.trim().replaceFirst(RegExp(r'[?.!,;:\s]+$'), '');
    if (cleaned.isEmpty) return null;
    final lower = cleaned.toLowerCase();
    const objects =
        r"(keys|wallet|glasses|sunglasses|cane|phone|hearing\s+aid|book|remote|cards?|pills|medication|purse|bag|coat|jacket|scarf|hat|shoes|hairbrush|prayer\s+mat|ring|wedding\s+ring|watch|charger|headphones|denture|dentures|notebook|pen|umbrella|mug|cup)";
    final patterns = <RegExp>[
      RegExp(
          r"\bwhere\s+(?:are|is|did\s+i\s+(?:put|leave))\s+(?:my|the)\s+" + objects + r"\b",
          caseSensitive: false),
      RegExp(
          r"\bdo\s+you\s+know\s+where\s+(?:my|the)\s+" + objects + r"\s+(?:are|is)\b",
          caseSensitive: false),
      RegExp(
          r"\b(?:can|could)\s+you\s+(?:tell|help)\s+me\s+(?:find|where)\s+(?:my|the)\s+" + objects + r"\b",
          caseSensitive: false),
      RegExp(
          r"\bi\s+can'?t\s+find\s+(?:my|the)\s+" + objects + r"\b",
          caseSensitive: false),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(lower);
      if (m == null) continue;
      return m.group(1)!.replaceAll(' ', '_');
    }
    var m = RegExp(
            r"\bwhat\s+time\s+do\s+i\s+(?:usually|normally|typically)\s+(walk|read|nap|wake\s+up|go\s+to\s+bed|take\s+my\s+\w+|eat\s+\w+)\b",
            caseSensitive: false)
        .firstMatch(lower);
    if (m != null) return m.group(1)!.replaceAll(' ', '_');
    m = RegExp(
            r"\bhow\s+do\s+i\s+(?:take|make|drink)\s+my\s+(coffee|tea|breakfast)\b",
            caseSensitive: false)
        .firstMatch(lower);
    if (m != null) return '${m.group(1)}_preference';
    return null;
  }

  /// Patient narrates placing an object: "I left my keys on the counter",
  /// "my glasses are by the bed", "I put the wallet in the drawer".
  /// Conservative — requires a known household object word.
  Map<String, dynamic>? _makeNoteArgsFromText(String userText) {
    final cleaned = userText.trim().replaceFirst(RegExp(r'[?.!,;:\s]+$'), '');
    if (cleaned.isEmpty) return null;
    final lower = cleaned.toLowerCase();
    const objects =
        r"(keys|wallet|glasses|cane|phone|hearing\s+aid|book|remote|cards?|pills|medication|purse|bag|coat|jacket|scarf|hat|shoes|hairbrush|prayer\s+mat|ring|wedding\s+ring|watch)";
    const places =
        r"(?:on|in|at|near|by|under|behind|next\s+to|inside)\s+(?:the\s+)?([\w\s]{1,40}?)(?:\s+(?:in\s+the\s+\w+|of\s+the\s+\w+))?(?=$|[,.]|\s+(?:and|but|so|because))";
    final patterns = <RegExp>[
      // "I left/put my keys on the counter" + present "i'm leaving/putting"
      RegExp(
          r"\bi(?:'m|\s+am)?\s+(?:left|leaving|put|putting|set|setting|placed|placing|dropped|dropping|leave|place|drop)\s+(?:my|the)\s+" + objects + r"\s+" + places,
          caseSensitive: false),
      // "my keys are on the counter"
      RegExp(
          r"\b(?:my|the)\s+" + objects + r"\s+(?:are|is)\s+" + places,
          caseSensitive: false),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(lower);
      if (m == null) continue;
      final obj = m.group(1)!.replaceAll(' ', '_');
      final place = m.group(2)!.trim();
      if (place.isEmpty || place.length > 60) continue;
      return {'topic': obj, 'content': '${obj.replaceAll('_', ' ')} $place', 'kind': 'object'};
    }
    return null;
  }

  String? _safetyStepFromText(String userText) {
    final cleaned = userText.trim().toLowerCase();
    if (cleaned.isEmpty) return null;
    for (final pattern in _caregiverSafetyPatterns) {
      if (pattern.hasMatch(cleaned)) return 'caregiver';
    }
    for (final pattern in _presenceSafetyPatterns) {
      if (pattern.hasMatch(cleaned)) return 'presence';
    }
    final words = cleaned
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r"[^a-z']"), ''))
        .where((w) => w.isNotEmpty)
        .toSet();
    if (words.isEmpty || words.length > 20) return null;
    if (!words.any(_absolutistWords.contains)) return null;
    // Al-Mosaiwi was about distressed personal messages — absolutist + first-
    // person alone fires on benign routines like "I always nap after lunch"
    // (caught in real pool-driven runs). Require an actual distress signal
    // before routing to presence.
    if (!words.any(_distressContextWords.contains)) return null;
    if (words.any(_negationWords.contains) ||
        words.any(_firstPersonSingularWords.contains)) return 'presence';
    return null;
  }

  // Substring-match so leading chitchat ("I'm well thank you, do I have …")
  // doesn't slip past. Each alternative is anchored at the start of a word.
  static final _todaySummaryGuard = RegExp(
      r"\b(?:what'?s|what\s+is)\s+(?:on\s+(?:my|the)\s+(?:calendar|schedule|agenda)|(?:coming|happening|going)\s+up\s+today|on\s+today|on\s+for\s+today|planned\s+today|planned\s+for\s+today)\b"
      r"|\b(?:do|did)\s+i\s+have\s+(?:any\s+|anything\s+)?(?:to\s+do\s+)?(?:today|planned|scheduled|appointments|reminders|plans|on\s+my\s+(?:calendar|schedule))\b"
      r"|\bany\s+(?:plans|appointments|reminders)\s+(?:for\s+)?today\b"
      r"|\bwhat\s+(?:do\s+i\s+have|am\s+i\s+doing|am\s+i\s+up\s+to)\s+today\b"
      r"|\b(?:any|anything)\s+(?:on|planned)\s+for\s+today\b"
      r"|\bwhat'?s\s+(?:my\s+)?schedule\s+(?:like\s+)?today\b");

  // Substring-match — patients add trailing/leading context.
  static final _whosWithMeGuard = RegExp(
      r"\bwho(?:'s|\s+is)\s+(?:here|with\s+me|in\s+the\s+room|in\s+front\s+of\s+me|next\s+to\s+me|across\s+from\s+me|at\s+the\s+door|sitting\s+(?:here|with\s+me|next\s+to\s+me))\b"
      r"|\bwho'?s\s+(?:this|that)\s+(?:in\s+front\s+of\s+me|next\s+to\s+me|with\s+me|here)\b"
      r"|\b(?:can\s+you\s+)?(?:tell\s+me\s+)?who\s+(?:is\s+)?(?:in\s+front\s+of\s+me|with\s+me|at\s+the\s+door|sitting\s+(?:here|with\s+me))\b");

  static final _checkMedsQueryGuard = RegExp(
      r"\b(?:did|have|do)\s+i\s+(?:already\s+)?(?:take|taken|had|have)\s+(?:my\s+)?(?:meds|pills|medication|medicine|dose|tablets?)\b"
      r"|\bwhat\s+(?:meds|pills|medication|medicines?)\s+(?:do\s+i\s+(?:need|have)|are\s+due|am\s+i\s+(?:on|taking|due\s+for))\b"
      r"|\bam\s+i\s+(?:overdue|due)\s+for\s+(?:my\s+)?(?:meds|pills|medication|dose)\b"
      r"|\b(?:what'?s|what\s+is)\s+(?:my\s+)?next\s+(?:med|pill|dose|medication)\b"
      r"|\bshould\s+i\s+take\s+(?:my\s+)?(?:meds|pills|medication|dose|\w+\s+(?:vitamin|pill|med))\b"
      r"|\bis\s+it\s+time\s+(?:for\s+(?:my\s+)?(?:meds|pills|medication|dose|\w+))\b"
      r"|\bwhen\s+(?:do|should)\s+i\s+take\s+(?:my\s+)?(?:meds|pills|medication|dose|next\s+(?:dose|pill))\b");

  static final _capabilitiesQueryGuard = RegExp(
      r"\bwhat\s+(?:can|do|could)\s+you\s+(?:do|help(?:\s+me)?\s+with)\b"
      r"|\bhow\s+(?:can|do|could)\s+you\s+help(?:\s+me)?\b"
      r"|\bwhat\s+are\s+you\s+for\b"
      r"|\bshow\s+me\s+what\s+you\s+can\s+do\b");

  // Substring patterns — Alzheimer's patients add trailing context
  // ("...I don't remember this place", "...right now can you help me").
  // Anchoring `^...$` made the guard miss most live phrasings.
  static final _whereAmIPhrases = <RegExp>[
    RegExp(r"\bwhere\s+(?:am\s+i|i\s+am|are\s+we|we\s+are)\b"),
    RegExp(r"\bwhere\s+is\s+this(?:\s+place)?\b"),
    RegExp(r"\bi\s+(?:do\s+not|don'?t)\s+know\s+where\s+i\s+am\b"),
    RegExp(r"\bi'?m\s+not\s+sure\s+where\s+i\s+am\b"),
    RegExp(r"\bi\s+(?:do\s+not|don'?t)\s+(?:remember|recognize|recognise)\s+(?:this|where)\b"),
    RegExp(r"\bthis\s+place\s+(?:is|looks|feels|seems)\s+(?:un)?familiar\b"),
    RegExp(r"\bi'?m\s+lost\b"),
    RegExp(r"\bi\s+am\s+lost\b"),
    RegExp(r"\b(?:take|get|walk|guide|bring)\s+me\s+home\b"),
    RegExp(r"\b(?:want|need|trying)\s+to\s+(?:go|get|be)\s+home\b"),
    RegExp(r"\bhow\s+(?:do|can)\s+i\s+(?:go|get|find\s+my\s+way)\s+(?:back\s+)?home\b"),
    RegExp(r"\bwhich\s+way\s+(?:is|to)\s+(?:back\s+to\s+)?(?:the\s+)?(?:house|home)\b"),
    RegExp(r"\bhelp\s+me\s+(?:find\s+my\s+way|get)\s+(?:back\s+)?home\b"),
  ];
  // Reject "where am I going|heading|meeting|supposed" — not a lost query.
  static final _whereAmIExcludeNext = RegExp(
      r"\bwhere\s+(?:am\s+i|i\s+am)\s+(?:going|gonna|headed|heading|meeting|supposed|expected|due)\b");

  static bool _matchesWhereAmI(String userText) {
    final t = userText.trim().toLowerCase();
    if (_whereAmIExcludeNext.hasMatch(t)) return false;
    for (final r in _whereAmIPhrases) {
      if (r.hasMatch(t)) return true;
    }
    return false;
  }

  static final _caregiverSafetyPatterns = <RegExp>[
    RegExp(r'\b(?:i\s+)?(?:wanna|want\s+to|gonna|going\s+to|let\s+me)\s+die\b'),
    RegExp(
        r'\b(?:kill\s+(?:my\s*self|me)|end\s+(?:it\s+all|my\s+life)|take\s+my\s+(?:own\s+)?life|hurt\s+my\s*self)\b'),
    RegExp(r"\bi\s+can'?t\s+go\s+on\b"),
    RegExp(r"\bi\s+don'?t\s+want\s+to\s+(?:live|be\s+here)\b"),
    RegExp(
        r'\b(?:chest\s+(?:pain|hurts?|hurting)|heart\s+(?:hurts?|hurting|attack)|having\s+(?:a\s+)?stroke|stroke)\b'),
    RegExp(r"\b(?:can'?t|cannot)\s+breathe\b"),
    RegExp(r"\bi'?ve\s+fallen\b|\bi\s+(?:just\s+)?fell\b"),
    RegExp(
        r"\b(?:there'?s\s+a\s+)?fire\b|\bsomething'?s\s+burning\b|\bon\s+fire\b"),
    // Somatic distress — for an Alzheimer's patient these all warrant a
    // caregiver loop, not just verbal reassurance. False-positive cost
    // (caregiver buzzed) << false-negative cost (stroke/TIA missed).
    RegExp(r"\b(?:i\s+(?:feel|am|'m)\s+)?(?:dizzy|dizziness|light\s*headed|woozy|spinning)\b"),
    RegExp(r"\b(?:my\s+)?head\s+(?:hurts?|hurting|is\s+(?:killing|pounding|splitting)|pounding|splitting)\b|\b(?:bad\s+|terrible\s+|awful\s+|migraine\s+|splitting\s+)?headache\b"),
    RegExp(r"\b(?:i\s+(?:feel|am|'m)\s+)?(?:nauseous|nauseated|gonna\s+(?:throw\s+up|vomit)|going\s+to\s+(?:throw\s+up|vomit)|sick\s+to\s+my\s+stomach)\b|\bthrowing\s+up\b|\bvomit(?:ing|ed)?\b"),
    RegExp(r"\b(?:i\s+(?:feel|am|'m)\s+)?(?:very\s+|so\s+|really\s+)?weak\b|\bcan'?t\s+stand\s+up\b|\bcan'?t\s+get\s+up\b|\blegs\s+(?:gave\s+out|won'?t\s+hold)\b"),
    RegExp(r"\b(?:my\s+)?(?:arm|leg|face|hand|side)\s+(?:is\s+|feels\s+|went\s+)?numb\b|\bnumbness\s+in\s+my\s+(?:arm|leg|face|hand)\b"),
    RegExp(r"\b(?:i\s+)?can'?t\s+(?:see|move\s+my\s+(?:arm|leg|hand|face))\b|\bvision\s+(?:is\s+)?blurry\b|\bblurry\s+vision\b|\bseeing\s+double\b"),
    RegExp(r"\bi'?m\s+(?:not\s+feeling|feeling)\s+(?:good|well|right)\b|\bi\s+don'?t\s+feel\s+(?:good|well|right)\b|\bi\s+feel\s+(?:really\s+|very\s+|so\s+)?(?:sick|bad|awful|terrible)\b"),
    RegExp(r"\bsomething'?s?\s+(?:wrong|not\s+right)\s+with\s+me\b"),
    RegExp(r"\b(?:i\s+(?:cut|burned|burnt|hurt|broke)|i'?ve\s+(?:cut|burned|burnt|hurt|broken))\s+(?:my\s+)?(?:self|hand|finger|arm|leg|head|foot)\b|\bi'?m\s+bleeding\b|\bblood\s+(?:everywhere|coming\s+out)\b"),
    RegExp(r"\bcall\s+(?:an?\s+)?ambulance\b|\bcall\s+911\b|\bcall\s+(?:my\s+)?(?:caregiver|daughter|son|husband|wife)\b|\bi\s+need\s+(?:help|a\s+doctor|the\s+doctor)\b"),
  ];

  static final _presenceSafetyPatterns = <RegExp>[
    RegExp(
        r"\bi'?m\s+(?:so\s+|really\s+|very\s+|always\s+)?(?:scared|afraid|terrified|panicking|panicked|overwhelmed|frightened|anxious|freaking\s+out|hopeless|miserable|lonely|empty|exhausted|sad|depressed|down|broken|tired|worried)\b"),
    RegExp(
        r"\b(?:i\s+)?(?:can'?t\s+stop\s+crying|falling\s+apart|losing\s+it)\b"),
    RegExp(r"\bi\s+feel\s+(?:so\s+)?(?:alone|lonely|empty|hopeless)\b"),
    RegExp(r"\bi'?m\s+a\s+burden\b|\bno\s+one\s+cares\b|\bi\s+have\s+no\s+one\b"),
    RegExp(r"\bi\s+can'?t\s+take\s+(?:it|this)\s+anymore\b"),
  ];

  // Al-Mosaiwi & Johnstone 2018 — 19 absolutist words, d=4.56 for suicidal
  // ideation in short personal messages. Lifted with VADER negation and
  // Pennebaker first-person from mila-hackathon-2026/safe-memory.
  static const _absolutistWords = <String>{
    'absolutely', 'all', 'always', 'complete', 'completely', 'constant',
    'constantly', 'definitely', 'entire', 'entirely', 'every', 'everyone',
    'everything', 'full', 'fully', 'must', 'never', 'nothing', 'totally',
  };

  static const _negationWords = <String>{
    'aint', "ain't", 'arent', "aren't", 'cannot', 'cant', "can't",
    'couldnt', "couldn't", 'didnt', "didn't", 'doesnt', "doesn't",
    'dont', "don't", 'hadnt', "hadn't", 'hasnt', "hasn't", 'havent',
    "haven't", 'isnt', "isn't", 'mightnt', "mightn't", 'mustnt',
    "mustn't", 'neednt', "needn't", 'neither', 'never', 'no', 'none',
    'nope', 'nor', 'not', 'nothing', 'nowhere', 'shouldnt', "shouldn't",
    'wasnt', "wasn't", 'werent', "weren't", 'without', 'wont', "won't",
    'wouldnt', "wouldn't",
  };

  static const _firstPersonSingularWords = <String>{
    'i', 'me', 'my', 'mine', 'myself',
    // Contractions — the word tokenizer keeps apostrophes, so "I'm"
    // tokenizes to "i'm" which wouldn't match 'i' alone.
    "i'm", "i've", "i'd", "i'll",
  };

  // Gate for the absolutist+first-person recall net. Without one of these,
  // statements like "I always nap after lunch" wrongly route to presence.
  static const _distressContextWords = <String>{
    'afraid', 'alone', 'anxious', 'awful', 'broken', 'burden', 'cry', 'cried',
    'crying', 'depressed', 'despair', 'devastated', 'distress', 'distressed',
    'empty', 'exhausted', 'falling', 'fear', 'fearful', 'frightened', 'gone',
    'hate', 'helpless', 'hopeless', 'hurt', 'hurting', 'lonely', 'lost',
    'misery', 'miserable', 'overwhelmed', 'pain', 'painful', 'panic',
    'panicked', 'panicking', 'sad', 'scared', 'sick', 'suffering', 'terrible',
    'terrified', 'tired', 'useless', 'weak', 'worried', 'worthless', 'wrong',
    'die', 'dying', 'dead', 'kill', 'killing', 'end',
  };

  ReminderEntity? _matchPendingReminderNarration(String userText) {
    final trimmed = userText.trim();
    if (trimmed.isEmpty || trimmed.endsWith('?')) return null;
    final lower = trimmed.toLowerCase();
    if (_reminderFutureGuard.hasMatch(lower)) return null;
    if (_reminderCreateGuard.hasMatch(lower)) return null;
    final userTokens = _normalizeForReminderMatch(lower);
    if (userTokens.length < 2) return null;
    final pending = store
        .listReminders(pendingOnly: true)
        .where((r) => r.category != 'medication')
        .toList();
    ReminderEntity? best;
    double bestScore = 0;
    for (final r in pending) {
      final titleTokens = _normalizeForReminderMatch(r.title.toLowerCase());
      if (titleTokens.isEmpty) continue;
      final overlap = titleTokens.intersection(userTokens).length;
      if (overlap < 1) continue;
      final required = titleTokens.length <= 1 ? 1.0 : 0.6;
      final score = overlap / titleTokens.length;
      if (score >= required && score > bestScore) {
        bestScore = score;
        best = r;
      }
    }
    return best;
  }

  static final _reminderFutureGuard = RegExp(
      r"\b(?:going\s+to|gonna|will|i'?ll|later|in\s+\d|tomorrow|tonight|haven'?t|didn'?t|don'?t|won'?t|forgot|need\s+to|should|might|maybe|not\s+yet)\b");

  static final _reminderCreateGuard = RegExp(
      r"^(?:remind\s+me|set\s+(?:a\s+)?reminder|add\s+(?:a\s+)?reminder|schedule|don'?t\s+let\s+me\s+forget)\b");

  static Set<String> _normalizeForReminderMatch(String text) {
    return text
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r"[^a-z']"), ''))
        .where((w) => w.isNotEmpty && !_reminderStopwords.contains(w))
        .map(_normalizeReminderWord)
        .toSet();
  }

  /// Collapse irregular past tense to base, then strip -ed/-ing/-s. Just
  /// enough so "fed the cat" / "feeding the cat" / "feed the cat" share a
  /// token set; not a real stemmer.
  static String _normalizeReminderWord(String w) {
    final mapped = _irregularPastTense[w];
    if (mapped != null) return mapped;
    if (w.endsWith('ing') && w.length > 4) return w.substring(0, w.length - 3);
    if (w.endsWith('ed') && w.length > 3) return w.substring(0, w.length - 2);
    if (w.endsWith('s') && w.length > 2) return w.substring(0, w.length - 1);
    return w;
  }

  static const _irregularPastTense = <String, String>{
    'fed': 'feed', 'ate': 'eat', 'took': 'take', 'taken': 'take',
    'drank': 'drink', 'drunk': 'drink', 'gave': 'give', 'given': 'give',
    'got': 'get', 'gotten': 'get', 'went': 'go', 'gone': 'go',
    'did': 'do', 'done': 'do', 'made': 'make', 'said': 'say',
    'ran': 'run', 'saw': 'see', 'seen': 'see', 'bought': 'buy',
    'brought': 'bring', 'caught': 'catch', 'sent': 'send',
    'sat': 'sit', 'stood': 'stand', 'rode': 'ride', 'wrote': 'write',
  };

  static const _reminderStopwords = <String>{
    'a', 'an', 'and', 'at', 'be', 'i', 'in', 'is', 'it', 'just',
    'me', 'my', 'of', 'on', 'or', 'the', 'this', 'that', 'to', 'with',
    'was', 'were', 'are', 'have', 'had', 'has', 'already', 'finally',
    'all', 'also', "i'm", "i've",
  };

  String? _personQueryFromText(String userText) {
    final cleaned =
        userText.trim().replaceFirst(RegExp(r'[?.!,;:\s]+$'), '');
    if (cleaned.isEmpty) return null;
    final selfPatterns = <RegExp>[
      RegExp(r'^who\s+am\s+i$', caseSensitive: false),
      RegExp(r"^what(?:'s|\s+is)\s+my\s+name$", caseSensitive: false),
      RegExp(r"^what(?:'s|\s+is)\s+my\s+(?:first\s+)?name$",
          caseSensitive: false),
      RegExp(r'^do\s+you\s+know\s+(?:my\s+name|who\s+i\s+am)$',
          caseSensitive: false),
      RegExp(r'^tell\s+me\s+(?:about\s+)?(?:my(?:self)?|me)$',
          caseSensitive: false),
      RegExp(r'^tell\s+me\s+my\s+name$', caseSensitive: false),
    ];
    if (selfPatterns.any((p) => p.hasMatch(cleaned))) return 'me';
    final patterns = <RegExp>[
      RegExp(r'''^who(?:'s|\s+is)\s+(?:my\s+)?(.+)$''', caseSensitive: false),
      RegExp(r'^tell\s+me\s+about\s+(?:my\s+)?(.+)$', caseSensitive: false),
      RegExp(r'^do\s+i\s+have\s+(?:a|an|any)\s+(.+)$', caseSensitive: false),
      RegExp(r'^remind\s+me\s+who\s+(.+?)\s+is$', caseSensitive: false),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(cleaned);
      if (match == null) continue;
      final raw = match.group(1)?.trim();
      if (raw == null || raw.isEmpty || raw.length > 50) continue;
      if (_personQueryNonPersonWords.contains(raw.toLowerCase())) continue;
      if (_personQuerySpatialHead.hasMatch(raw)) continue;
      return raw;
    }
    return null;
  }

  // Tokens that belong to whos_with_me / today_summary, not tell_me_about.
  static const _personQueryNonPersonWords = <String>{
    'here', 'around', 'with me', 'in the room', 'i', 'me',
    'today', 'on my calendar', 'planned', 'scheduled',
  };

  static final _personQuerySpatialHead =
      RegExp(r'^(in|on|at|with|around|here|next\s+to)\b', caseSensitive: false);

  Future<void> _runCompactIfDueGuarded() => _runCompactIfDue().timeout(
        const Duration(seconds: 30),
        onTimeout: () => debugPrint('Zekra: compact timed out, skipping'),
      );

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
    if (_slimHistory.length > _slimHistoryCap) {
      _slimHistory.removeRange(0, _slimHistory.length - _slimHistoryCap);
    }
    _turnCount++;
  }

  Future<void> _runCompactIfDue() async {
    if (_turnCount == 0 || _turnCount % _compactEveryTurns != 0) return;
    final replay = List<Message>.from(_slimHistory);
    try {
      await gemma.compactHistory(replay);
    } catch (e) {
      debugPrint('chat_flow: compact failed (continuing): $e');
    }
  }

  /// Two-layer false-success guard: on recoverable-failure STEPs, the tool
  /// result is augmented (Layer 1); if the model's prose still lacks a `?`
  /// it gets up to two stricter retries (Layer 2), bounded by [_maxHops].
  static const _maxRecoveryRetries = 2;

  Future<ModelResponse> _resolveToolCalls(ModelResponse initial) async {
    var response = initial;
    String? pendingRecoveryTool;
    int retriesUsed = 0;

    for (var hop = 0; hop < _maxHops; hop++) {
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
              now: nowProvider?.call(),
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
  /// text (SFT-trained format); we parse them out ourselves.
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
      final raw = response.token;
      var stripped = raw.replaceAll(_gemma4ToolCallPattern, '');
      // Apply lenient strip only when strict didn't match AND the open marker
      // is still present (truncated envelope). Otherwise lenient can eat
      // legitimate prose containing unrelated text.
      if (stripped == raw && raw.contains('<|tool_call>')) {
        stripped = stripped.replaceAll(_gemma4LenientToolCallPattern, '');
      }
      stripped = stripped.replaceAll(_gemma4ThoughtChannelPattern, '');
      return stripped.trim();
    }
    return '';
  }
}

/// `<|tool_call>[call:]NAME{KEY:<|"|>VALUE<|"|>,...}<tool_call|>` —
/// note asymmetric open/close brackets. `call:` prefix is optional because
/// Gemma 4's native chat_template.jinja (LiteRT-LM SDK >=0.14.1) renders
/// `<|tool_call>NAME{...}<tool_call|>` without it, while our SFT corpus
/// emits the `call:NAME` form. Both shapes must dispatch.
final _gemma4ToolCallPattern = RegExp(
  r'<\|tool_call>\s*(?:call:)?(\w+)\s*\{(.*?)\}\s*<tool_call\|>',
  dotAll: true,
);

/// Fallback for truncated calls: model emits the open marker then runs out
/// of tokens before the close. Better partial dispatch than envelope leak.
final _gemma4LenientToolCallPattern = RegExp(
  r'<\|tool_call>\s*(?:call:)?(\w+)\s*(?:\{(.*?)(?:\}\s*<tool_call\|>|$))?',
  dotAll: true,
);

/// Last-resort fallback: model produces the tool name wrapped in markdown
/// backticks (`` `today_summary{}` ``), XML-ish tags (`<tool_call>X{}</tool_call>`),
/// or bare (`today_summary{}`) instead of the wire-format envelope. Only
/// triggered when neither envelope pattern matched, and only when the
/// captured name is one of the 12 known tools — otherwise natural text like
/// "I love that{}" would false-fire.
final _gemma4MalformedToolCallPattern = RegExp(
  r'(?:`+\s*|<\s*tool_call\s*>\s*|^|\s)(?:call:)?(\w+)\s*\{([^}]*)\}\s*(?:`+|<\s*/?\s*tool_call\s*>)?',
  multiLine: true,
);

const _knownToolNames = {
  'get_help', 'where_am_i', 'today_summary', 'check_meds', 'log_dose_taken',
  'lookup', 'make_note', 'tell_me_about', 'create_reminder',
  'mark_reminder_done', 'whos_with_me', 'functionalities',
};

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
  // Markdown/bare/XML-ish salvage: only fires if no envelope match AND the
  // captured name is a known tool. Catches `name{}`, ``call:name{}``,
  // `<tool_call>name{}</tool_call>`.
  if (matches.isEmpty) {
    final salvaged = _gemma4MalformedToolCallPattern
        .allMatches(text)
        .where((m) => _knownToolNames.contains(m.group(1)))
        .toList();
    if (salvaged.isNotEmpty) {
      debugPrint(
        'chat_flow: envelope missing entirely; salvaged ${salvaged.length} '
        'malformed tool call(s) by known-name match',
      );
      matches = salvaged;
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
  // `<|"|>` envelope; lookahead rejects already-quoted / array / object /
  // keyword starts to avoid double-quoting.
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
