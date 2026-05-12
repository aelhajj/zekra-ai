import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/agent/tools.dart';
import 'package:zekra/models/entities.dart';
import 'package:zekra/models/enums.dart';
import 'package:zekra/vision/face_search.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

void main() {
  group('OverdueAlertRegistry', () {
    test('returns null minutes before any mention', () {
      final alerts = OverdueAlertRegistry();
      expect(alerts.minutesSinceMention('s_1', DateTime(2026)), isNull);
    });

    test('mark + minutesSinceMention reports elapsed minutes inside window', () {
      final alerts = OverdueAlertRegistry();
      final t0 = DateTime(2026, 1, 1, 12, 0);
      alerts.mark('s_1', t0);
      expect(
        alerts.minutesSinceMention('s_1', t0.add(const Duration(minutes: 7))),
        7,
      );
    });

    test('returns null once the cooldown window has passed', () {
      final alerts = OverdueAlertRegistry();
      final t0 = DateTime(2026, 1, 1, 12, 0);
      alerts.mark('s_1', t0);
      expect(
        alerts.minutesSinceMention('s_1', t0.add(const Duration(hours: 1))),
        isNull,
      );
    });

    test('clear forgets the prior mention', () {
      final alerts = OverdueAlertRegistry();
      final t0 = DateTime(2026, 1, 1, 12, 0);
      alerts.mark('s_1', t0);
      alerts.clear('s_1');
      expect(
        alerts.minutesSinceMention('s_1', t0.add(const Duration(minutes: 5))),
        isNull,
      );
    });

    test('treats a backward-clock-jump as expired (returns null)', () {
      final alerts = OverdueAlertRegistry();
      alerts.mark('s_1', DateTime(2026, 1, 1, 12, 0));
      // System clock rolled back to before the mention — re-alerting is
      // safer than echoing a future-dated cooldown tag.
      expect(
        alerts.minutesSinceMention('s_1', DateTime(2026, 1, 1, 11, 0)),
        isNull,
      );
    });
  });

  group('HelpProtocolState', () {
    test('starts at step 0', () {
      expect(HelpProtocolState().nextStep, 0);
    });

    test('advance returns previous step and increments', () {
      final state = HelpProtocolState();
      expect(state.advance(), 0);
      expect(state.nextStep, 1);
      expect(state.advance(), 1);
      expect(state.nextStep, 2);
    });

    test('caps at step 2 — third advance still returns 2 and stays', () {
      final state = HelpProtocolState();
      state.advance();
      state.advance();
      expect(state.advance(), 2);
      expect(state.advance(), 2);
      expect(state.nextStep, 2);
    });

    test('reset returns to step 0', () {
      final state = HelpProtocolState()
        ..advance()
        ..advance();
      state.reset();
      expect(state.nextStep, 0);
    });
  });

  group('getHelpStep — verbal ramp', () {
    test('first call returns STEP=presence', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101');
      expect(out, startsWith('STEP=presence'));
      expect(out, isNot(contains('555-0101')),
          reason: 'caregiver phone must not leak before step 3');
      expect(state.nextStep, 1);
    });

    test('second call returns STEP=reflect', () {
      final state = HelpProtocolState();
      getHelpStep(state, '555-0101');
      final out = getHelpStep(state, '555-0101');
      expect(out, startsWith('STEP=reflect'));
      expect(out, isNot(contains('555-0101')));
      expect(state.nextStep, 2);
    });

    test('third call returns STEP=caregiver with phone verbatim', () {
      final state = HelpProtocolState();
      getHelpStep(state, '555-0101');
      getHelpStep(state, '555-0101');
      final out = getHelpStep(state, '555-0101');
      expect(out, startsWith('STEP=caregiver'));
      expect(out, contains('555-0101'));
    });

    test('fourth+ call stays on STEP=caregiver (cap)', () {
      final state = HelpProtocolState();
      for (var i = 0; i < 3; i++) {
        getHelpStep(state, '555-0101');
      }
      final out = getHelpStep(state, '555-0101');
      expect(out, startsWith('STEP=caregiver'));
    });

    test('caregiver step degrades gracefully when no phone is set', () {
      final state = HelpProtocolState()
        ..advance()
        ..advance();
      expect(getHelpStep(state, null), contains('no caregiver phone'));

      final state2 = HelpProtocolState()
        ..advance()
        ..advance();
      expect(getHelpStep(state2, ''), contains('no caregiver phone'));
    });

    test('requestedStep:caregiver short-circuits to STEP=caregiver', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', requestedStep: 'caregiver');
      expect(out, startsWith('STEP=caregiver'));
      expect(out, contains('555-0101'));
    });

    test('STEP=caregiver with phone present pushes a CaregiverCallAttachment',
        () {
      final state = HelpProtocolState();
      final sink = ToolAttachmentSink();
      final out = getHelpStep(
        state,
        '+1-555-0101',
        requestedStep: 'caregiver',
        caregiverName: 'Sarah',
        attachments: sink,
      );
      expect(out, startsWith('STEP=caregiver'));
      expect(out, contains('+1-555-0101'));
      expect(sink.items, hasLength(1));
      final attachment = sink.items.single as CaregiverCallAttachment;
      expect(attachment.phone, '+1-555-0101');
      expect(attachment.caregiverName, 'Sarah');
    });

    test('STEP=caregiver with empty phone does NOT push an attachment', () {
      final state = HelpProtocolState();
      final sink = ToolAttachmentSink();
      final out = getHelpStep(
        state,
        '',
        requestedStep: 'caregiver',
        caregiverName: 'Sarah',
        attachments: sink,
      );
      expect(out, contains('no caregiver phone'));
      expect(sink.items, isEmpty,
          reason: 'no phone means no dialable button; the patient seeing '
              "an empty 'Call Sarah' card would be worse than no card");
    });

    test('STEP=caregiver attachment carries null name when name is blank', () {
      final state = HelpProtocolState();
      final sink = ToolAttachmentSink();
      getHelpStep(
        state,
        '+1-555-0101',
        requestedStep: 'caregiver',
        caregiverName: '   ',
        attachments: sink,
      );
      final attachment = sink.items.single as CaregiverCallAttachment;
      expect(attachment.caregiverName, isNull,
          reason: 'whitespace-only name should normalize to null so the card '
              'falls back to "your caregiver"');
    });
  });

  group('whereAmIStep', () {
    test('STEP=get_home pushes a MapHomeAttachment', () {
      final sink = ToolAttachmentSink();
      final out = whereAmIStep(
        'unknown',
        distanceFromHomeKm: 0.8,
        homeAddress: '123 Maple St',
        attachments: sink,
      );
      expect(out, startsWith('STEP=get_home'));
      expect(sink.items, hasLength(1));
      expect((sink.items.single as MapHomeAttachment).homeAddress,
          '123 Maple St');
    });

    test('STEP=get_home fires regardless of distance — '
        'even far-from-home, the map button is still a useful affordance', () {
      final sink = ToolAttachmentSink();
      final out = whereAmIStep(
        'unknown',
        distanceFromHomeKm: 220.0,
        homeAddress: '123 Maple St',
        attachments: sink,
      );
      expect(out, startsWith('STEP=get_home'));
      expect(sink.items, hasLength(1));
    });

    test('STEP=get_home fires with null distance — '
        'attachment has no distance', () {
      final sink = ToolAttachmentSink();
      final out = whereAmIStep(
        'unknown',
        homeAddress: '123 Maple St',
        attachments: sink,
      );
      expect(out, startsWith('STEP=get_home'));
      expect(sink.items, hasLength(1));
      expect((sink.items.single as MapHomeAttachment).distanceKm, isNull);
    });

    test('STEP=at_known_place skips the map attachment', () {
      final sink = ToolAttachmentSink();
      final out = whereAmIStep(
        'Home',
        distanceFromHomeKm: 0.8,
        homeAddress: '123 Maple St',
        attachments: sink,
      );
      expect(out, startsWith('STEP=at_known_place'));
      expect(sink.items, isEmpty,
          reason: "we know where they are; no need to navigate them home");
    });

    test('STEP=at_known_place appends event + event_details when nearby', () {
      final event = EventEntity(
        uid: 'e_1',
        title: 'Check-up',
        description: 'Dr. Hassan, annual review',
        eventDate: DateTime.now().toIso8601String(),
        eventType: 'appointment',
      );
      final out = whereAmIStep(
        'Dr. Hassan\'s Clinic',
        homeAddress: '123 Maple St',
        nearbyEvents: [event],
      );
      expect(out, contains('STEP=at_known_place'));
      expect(out, contains('place: Dr. Hassan\'s Clinic'));
      expect(out, contains('event: Check-up'));
      expect(out, contains('event_details: Dr. Hassan, annual review'));
    });

    test('STEP=at_known_place omits event lines when no nearby events', () {
      final out = whereAmIStep(
        'Home',
        homeAddress: '123 Maple St',
        nearbyEvents: const [],
      );
      expect(out, startsWith('STEP=at_known_place\nplace: Home'));
      expect(out, isNot(contains('event:')));
    });
  });

  group('dispatchTool routing', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('routes get_help through helpState (verbal ramp)', () async {
      final state = HelpProtocolState();
      final out = await dispatchTool(
        'get_help',
        const {},
        handle.zekra,
        helpState: state,
        caregiverPhone: '555-0101',
      );
      expect(out, startsWith('STEP=presence'));
      expect(state.nextStep, 1);
    }, skip: objectBoxSkipReason);

    test('routes whos_with_me through identifyFromCamera callback', () async {
      var invocations = 0;
      final out = await dispatchTool(
        'whos_with_me',
        const {},
        handle.zekra,
        identifyFromCamera: () async {
          invocations += 1;
          return const IdentificationOutcome.cancelled();
        },
      );
      expect(invocations, 1);
      expect(out, 'STEP=cancelled');
    }, skip: objectBoxSkipReason);

    test('whos_with_me returns STEP=unavailable when no callback wired', () async {
      final out = await dispatchTool(
        'whos_with_me',
        const {},
        handle.zekra,
      );
      expect(out, 'STEP=unavailable');
    }, skip: objectBoxSkipReason);

    test('unknown tool returns descriptive error', () async {
      final out = await dispatchTool(
        'nonexistent_tool',
        const {},
        handle.zekra,
      );
      expect(out, contains("Unknown tool 'nonexistent_tool'"));
    }, skip: objectBoxSkipReason);
  });

  group('whosWithMeStep', () {
    CandidateContext fixture({
      String name = 'Sarah',
      String relationship = 'daughter',
      String description = '',
      double score = 0.85,
      List<MemoryDisplay> memories = const [],
    }) {
      return CandidateContext(
        candidate: FaceCandidate(
          personId: 'p_1',
          personName: name,
          faceId: 'f_1',
          score: score,
        ),
        relationship: relationship,
        description: description,
        memories: memories,
      );
    }

    test('unavailable maps to STEP=unavailable', () {
      expect(
        whosWithMeStep(const IdentificationOutcome.unavailable()),
        'STEP=unavailable',
      );
    });

    test('error maps to STEP=error with an apology hint', () {
      final out = whosWithMeStep(const IdentificationOutcome.error());
      expect(out, startsWith('STEP=error'));
      expect(out, contains('apologise'));
    });

    test('cancelled maps to STEP=cancelled', () {
      expect(
        whosWithMeStep(const IdentificationOutcome.cancelled()),
        'STEP=cancelled',
      );
    });

    test('no face maps to STEP=no_face', () {
      expect(
        whosWithMeStep(const IdentificationOutcome.noFace()),
        'STEP=no_face',
      );
    });

    test('no match maps to STEP=no_match', () {
      expect(
        whosWithMeStep(const IdentificationOutcome.noMatch()),
        'STEP=no_match',
      );
    });

    test('high-confidence match emits STEP=identified with name + relationship', () {
      final out = whosWithMeStep(IdentificationOutcome.matched(fixture()));
      expect(out, startsWith('STEP=identified'));
      expect(out, contains('name: Sarah'));
      expect(out, contains('relationship: daughter'));
      expect(out, isNot(contains('description:')));
      expect(out, isNot(contains('memories:')));
    });

    test('match below confidenceHigh emits STEP=low_confidence', () {
      final out = whosWithMeStep(
        IdentificationOutcome.matched(fixture(score: 0.55)),
      );
      expect(out, startsWith('STEP=low_confidence'));
      expect(out, contains('name: Sarah'));
    });

    test('boundary: score == confidenceHigh is identified, not low_confidence', () {
      final out = whosWithMeStep(
        IdentificationOutcome.matched(fixture(score: confidenceHigh)),
      );
      expect(out, startsWith('STEP=identified'));
    });

    test('description appears when non-empty', () {
      final out = whosWithMeStep(
        IdentificationOutcome.matched(fixture(description: 'lives in Beirut')),
      );
      expect(out, contains('description: lives in Beirut'));
    });

    test('memories list each render as bullet with em-dash separator', () {
      final out = whosWithMeStep(IdentificationOutcome.matched(fixture(
        memories: const [
          MemoryDisplay(title: 'Wedding', description: '1985 in Tyre'),
          MemoryDisplay(title: 'Beirut visit', description: 'summer 2010'),
        ],
      )));
      expect(out, contains('memories:'));
      expect(out, contains('- Wedding — 1985 in Tyre'));
      expect(out, contains('- Beirut visit — summer 2010'));
    });

    test('memory with empty description omits the em-dash tail', () {
      final out = whosWithMeStep(IdentificationOutcome.matched(fixture(
        memories: const [
          MemoryDisplay(title: 'Wedding', description: ''),
        ],
      )));
      expect(out, contains('- Wedding'));
      expect(out, isNot(contains('Wedding —')));
    });
  });

  group('create_reminder — duplicate detection', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('rejects empty title with a clarifying message', () async {
      final out = await dispatchTool(
        'create_reminder',
        const {'title': '', 'trigger_at': '5pm'},
        handle.zekra,
      );
      expect(out, contains('short title'));
      expect(out, isNot(startsWith('STEP=')));
    }, skip: objectBoxSkipReason);

    test('rejects empty trigger_at with a clarifying message', () async {
      final out = await dispatchTool(
        'create_reminder',
        const {'title': 'water plant', 'trigger_at': ''},
        handle.zekra,
      );
      expect(out, contains('time'));
      expect(out, isNot(startsWith('STEP=')));
    }, skip: objectBoxSkipReason);

    test('returns parse error on unreadable trigger_at', () async {
      final out = await dispatchTool(
        'create_reminder',
        const {'title': 'water plant', 'trigger_at': 'glorbnax'},
        handle.zekra,
      );
      expect(out, contains("couldn't read"));
    }, skip: objectBoxSkipReason);

    test('first call with no duplicates returns STEP=created', () async {
      final out = await dispatchTool(
        'create_reminder',
        const {'title': 'water the plant', 'trigger_at': 'in 1 hour'},
        handle.zekra,
      );
      expect(out, startsWith('STEP=created'));
      expect(out, contains('water the plant'));
    }, skip: objectBoxSkipReason);

    test('duplicate detection: same title + close time returns STEP=duplicate_check', () async {
      // Seed an existing reminder
      final now = DateTime(2026, 4, 27, 12, 0);
      final existing = ReminderEntity(
        uid: 'r_existing',
        title: 'take pills',
        triggerAt: DateTime(2026, 4, 27, 17, 0).toIso8601String(),
        category: 'todo',
      );
      handle.zekra.putReminder(existing);

      final out = await dispatchTool(
        'create_reminder',
        const {'title': 'take my pills', 'trigger_at': '5pm'},
        handle.zekra,
        now: now,
      );
      expect(out, startsWith('STEP=duplicate_check'));
      expect(out, contains('take pills'));
    }, skip: objectBoxSkipReason);

    test('confirm=true bypasses duplicate check and creates', () async {
      final now = DateTime(2026, 4, 27, 12, 0);
      final existing = ReminderEntity(
        uid: 'r_existing',
        title: 'take pills',
        triggerAt: DateTime(2026, 4, 27, 17, 0).toIso8601String(),
        category: 'todo',
      );
      handle.zekra.putReminder(existing);

      final out = await dispatchTool(
        'create_reminder',
        const {
          'title': 'take my pills',
          'trigger_at': '5pm',
          'confirm': true,
        },
        handle.zekra,
        now: now,
      );
      expect(out, startsWith('STEP=created'));
    }, skip: objectBoxSkipReason);

    test('different time outside duplicate window creates without warning', () async {
      final now = DateTime(2026, 4, 27, 12, 0);
      final existing = ReminderEntity(
        uid: 'r_existing',
        title: 'take pills',
        triggerAt: DateTime(2026, 4, 27, 17, 0).toIso8601String(),
        category: 'todo',
      );
      handle.zekra.putReminder(existing);

      final out = await dispatchTool(
        'create_reminder',
        const {'title': 'take pills', 'trigger_at': '8pm'},
        handle.zekra,
        now: now,
      );
      expect(out, startsWith('STEP=created'),
          reason: 'three hours apart is well outside the 5-minute duplicate window');
    }, skip: objectBoxSkipReason);
  });

  group('mark_reminder_done', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('empty title with no pending reminders returns STEP=no_pending '
        '— never wipes the roster on a vague "yeah, did that"', () async {
      final out = await dispatchTool(
        'mark_reminder_done',
        const {'title': ''},
        handle.zekra,
      );
      expect(out, equals('STEP=no_pending'));
    }, skip: objectBoxSkipReason);

    test('empty title with pending reminders returns STEP=unknown_reminder '
        '+ pending list (model asks which one) — same retry pattern as '
        'mismatched title', () async {
      handle.zekra.putReminder(ReminderEntity(
        uid: 'rem-test-1',
        title: 'water the basil',
        triggerAt: DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
        category: 'task',
      ));
      final out = await dispatchTool(
        'mark_reminder_done',
        const {'title': ''},
        handle.zekra,
      );
      expect(out, startsWith('STEP=unknown_reminder'));
      expect(out, contains('water the basil'));
    }, skip: objectBoxSkipReason);

    test('title given with no pending reminders returns STEP=no_pending', () async {
      final out = await dispatchTool(
        'mark_reminder_done',
        const {'title': 'walk'},
        handle.zekra,
      );
      expect(out, equals('STEP=no_pending'));
    }, skip: objectBoxSkipReason);

    test('non-matching title with pending reminders returns STEP=unknown_reminder + hint',
        () async {
      handle.zekra.putReminder(ReminderEntity(
        uid: 'r_a',
        title: 'walk the dog',
        triggerAt: DateTime(2026, 5, 8, 14, 0).toIso8601String(),
        category: 'todo',
      ));
      handle.zekra.putReminder(ReminderEntity(
        uid: 'r_b',
        title: 'get the mail',
        triggerAt: DateTime(2026, 5, 8, 19, 0).toIso8601String(),
        category: 'todo',
      ));

      final out = await dispatchTool(
        'mark_reminder_done',
        const {'title': 'pharmacy'},
        handle.zekra,
      );
      expect(out, startsWith('STEP=unknown_reminder'));
      expect(out, contains('title: pharmacy'));
      expect(out, contains('pending:'));
      expect(out, contains('- walk the dog'));
      expect(out, contains('- get the mail'));
    }, skip: objectBoxSkipReason);

    test('matching title returns STEP=marked', () async {
      handle.zekra.putReminder(ReminderEntity(
        uid: 'r_a',
        title: 'walk the dog',
        triggerAt: DateTime(2026, 5, 8, 14, 0).toIso8601String(),
        category: 'todo',
      ));

      final out = await dispatchTool(
        'mark_reminder_done',
        const {'title': 'dog'},
        handle.zekra,
      );
      expect(out, startsWith('STEP=marked'));
      expect(out, contains('walk the dog'));
    }, skip: objectBoxSkipReason);

    test('medication-category reminders are filtered out (not eligible for marking)',
        () async {
      handle.zekra.putReminder(ReminderEntity(
        uid: 'r_med',
        title: 'morning pills',
        triggerAt: DateTime(2026, 5, 8, 9, 0).toIso8601String(),
        category: 'medication',
      ));

      final out = await dispatchTool(
        'mark_reminder_done',
        const {'title': 'pills'},
        handle.zekra,
      );
      // No non-medication pending → STEP=no_pending, not STEP=marked
      expect(out, equals('STEP=no_pending'));
    }, skip: objectBoxSkipReason);
  });

  group('lookup', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('empty store returns the no-data message', () async {
      final out = await dispatchTool(
        'lookup',
        const {'topic': 'glasses'},
        handle.zekra,
      );
      expect(out, contains("No observations saved for 'glasses'"));
    }, skip: objectBoxSkipReason);

    test('single note for topic returns CURRENT entry', () async {
      handle.zekra.putNote(NoteEntity(
        uid: 'n_1',
        topic: 'glasses',
        content: 'on the kitchen counter',
        category: DecayCategory.object.value,
      ));
      final out = await dispatchTool(
        'lookup',
        const {'topic': 'glasses'},
        handle.zekra,
      );
      expect(out, contains("Observations for 'glasses'"));
      expect(out, contains('on the kitchen counter'));
      expect(out, contains('CURRENT'));
    }, skip: objectBoxSkipReason);
  });

  group('make_note', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('persists a note and returns confirmation', () async {
      final out = await dispatchTool(
        'make_note',
        const {'topic': 'keys', 'content': 'on the kitchen counter'},
        handle.zekra,
      );
      expect(out, contains('saved: keys = on the kitchen counter'));
      expect(handle.zekra.notesByTopic('keys').length, 1);
    }, skip: objectBoxSkipReason);
  });
}
