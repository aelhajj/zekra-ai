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

  group('getHelpStep — verbal ramp (no GPS)', () {
    test('first call returns STEP=presence', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', null);
      expect(out, startsWith('STEP=presence'));
      expect(out, isNot(contains('555-0101')),
          reason: 'caregiver phone must not leak before step 3');
      expect(state.nextStep, 1);
    });

    test('second call returns STEP=reflect', () {
      final state = HelpProtocolState();
      getHelpStep(state, '555-0101', null);
      final out = getHelpStep(state, '555-0101', null);
      expect(out, startsWith('STEP=reflect'));
      expect(out, isNot(contains('555-0101')));
      expect(state.nextStep, 2);
    });

    test('third call returns STEP=caregiver with phone verbatim', () {
      final state = HelpProtocolState();
      getHelpStep(state, '555-0101', null);
      getHelpStep(state, '555-0101', null);
      final out = getHelpStep(state, '555-0101', null);
      expect(out, startsWith('STEP=caregiver'));
      expect(out, contains('555-0101'));
    });

    test('fourth+ call stays on STEP=caregiver (cap)', () {
      final state = HelpProtocolState();
      for (var i = 0; i < 3; i++) {
        getHelpStep(state, '555-0101', null);
      }
      final out = getHelpStep(state, '555-0101', null);
      expect(out, startsWith('STEP=caregiver'));
    });

    test('caregiver step degrades gracefully when no phone is set', () {
      final state = HelpProtocolState()
        ..advance()
        ..advance();
      final outNull = getHelpStep(state, null, null);
      expect(outNull, contains('no caregiver phone'));

      final state2 = HelpProtocolState()
        ..advance()
        ..advance();
      final outEmpty = getHelpStep(state2, '', null);
      expect(outEmpty, contains('no caregiver phone'));
    });
  });

  group('getHelpStep — GPS-driven map_home branch', () {
    test('first call inside the window emits STEP=map_home', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', 0.7);
      expect(out, startsWith('STEP=map_home'));
      expect(state.nextStep, 1,
          reason: 'map_home consumes step 0 so a follow-up escalates');
    });

    test('boundary: distance == 0.1 (min) does NOT trigger map_home', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', mapHomeMinKm);
      expect(out, startsWith('STEP=presence'),
          reason: 'min boundary is exclusive — at-home GPS jitter shouldn\'t map');
    });

    test('boundary: distance == 1.5 (max) does NOT trigger map_home', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', mapHomeMaxKm);
      expect(out, startsWith('STEP=presence'),
          reason: 'max boundary is exclusive — too far for map-home to help');
    });

    test('at-home (< min) falls through to STEP=presence', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', 0.05);
      expect(out, startsWith('STEP=presence'));
    });

    test('far away (> max) falls through to STEP=presence', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', 5.0);
      expect(out, startsWith('STEP=presence'));
    });

    test('null distance falls through to STEP=presence', () {
      final state = HelpProtocolState();
      final out = getHelpStep(state, '555-0101', null);
      expect(out, startsWith('STEP=presence'));
    });

    test('after map_home, follow-up call escalates to STEP=reflect', () {
      final state = HelpProtocolState();
      getHelpStep(state, '555-0101', 0.7);
      final out = getHelpStep(state, '555-0101', 0.7);
      expect(out, startsWith('STEP=reflect'),
          reason: 'distance only branches the first call; subsequent calls follow the verbal ladder');
    });

    test('map_home branch is first-call only — distance ignored on second call', () {
      final state = HelpProtocolState()..advance(); // already past step 0
      final out = getHelpStep(state, '555-0101', 0.7);
      expect(out, startsWith('STEP=reflect'));
    });
  });

  group('dispatchTool routing', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('routes get_help through helpState + GPS arg', () async {
      final state = HelpProtocolState();
      final out = await dispatchTool(
        'get_help',
        const {},
        handle.zekra,
        helpState: state,
        caregiverPhone: '555-0101',
        distanceFromHomeKm: 0.7,
      );
      expect(out, startsWith('STEP=map_home'));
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
        category: DecayCategory.volatile_.value,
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
