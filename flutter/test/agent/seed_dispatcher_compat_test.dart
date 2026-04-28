/// Cross-checks the converted seed JSONL against the live dispatcher.
///
/// The Python conversion script (`scripts/finetune/convert_seed_candidates.py`)
/// rewrites tool-response strings to match what `tools.dart` actually emits.
/// This test loads the converted JSONL and asserts that every `STEP=...`
/// string is either byte-identical to a dispatcher output (for the fully
/// deterministic STEPs) or matches the dispatcher's structural shape (for
/// STEPs that vary by phone / ISO timestamp / store contents).
///
/// If this test fails, the seed corpus has drifted from `tools.dart` — fix
/// one side or the other before generating bulk training data.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/agent/tools.dart';

const _seedRelativePath = 'data/finetune/synthetic/tool_calling_seed_candidates_v2.jsonl';

/// Walk up from CWD until we find the repo root (the directory containing
/// the seed JSONL). `flutter test` may run from `flutter/` or from the
/// repo root depending on how the user invokes it.
File _resolveSeedFile() {
  Directory dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final candidate = File('${dir.path}/$_seedRelativePath');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError(
    'Could not locate $_seedRelativePath above ${Directory.current.path}',
  );
}

Set<String> _toolResponses(File seedFile) {
  final responses = <String>{};
  for (final line in seedFile.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final row = json.decode(line) as Map<String, dynamic>;
    for (final m in row['messages'] as List) {
      final msg = m as Map<String, dynamic>;
      if (msg['role'] != 'tool') continue;
      final content = msg['content'] as String? ?? '';
      if (content.startsWith('STEP=')) responses.add(content);
    }
  }
  return responses;
}

String _stepLabel(String response) =>
    response.split('\n').first.replaceFirst('STEP=', '');

void main() {
  group('seed → dispatcher compatibility', () {
    late File seedFile;
    late Set<String> seedResponses;

    setUpAll(() {
      seedFile = _resolveSeedFile();
      seedResponses = _toolResponses(seedFile);
    });

    test('seed JSONL contains STEP responses to validate', () {
      expect(seedResponses, isNotEmpty,
          reason: 'no STEP= tool responses found in $_seedRelativePath');
    });

    test('STEP=presence seeds match dispatcher output verbatim', () {
      final canonical = getHelpStep(HelpProtocolState(), 'placeholder', null);
      expect(canonical, startsWith('STEP=presence'));
      final presenceSeeds = seedResponses
          .where((r) => r.startsWith('STEP=presence'))
          .toList();
      for (final seed in presenceSeeds) {
        expect(seed, canonical,
            reason: 'presence seed drifts from dispatcher');
      }
    });

    test('STEP=reflect seeds match dispatcher output verbatim', () {
      final state = HelpProtocolState()..advance(); // bump past presence
      final canonical = getHelpStep(state, 'placeholder', null);
      expect(canonical, startsWith('STEP=reflect'));
      final reflectSeeds = seedResponses
          .where((r) => r.startsWith('STEP=reflect'))
          .toList();
      for (final seed in reflectSeeds) {
        expect(seed, canonical,
            reason: 'reflect seed drifts from dispatcher');
      }
    });

    test('STEP=map_home seeds match dispatcher output verbatim', () {
      final canonical = getHelpStep(HelpProtocolState(), 'placeholder', 0.7);
      expect(canonical, startsWith('STEP=map_home'));
      final mapHomeSeeds = seedResponses
          .where((r) => r.startsWith('STEP=map_home'))
          .toList();
      for (final seed in mapHomeSeeds) {
        expect(seed, canonical,
            reason: 'map_home seed drifts from dispatcher');
      }
    });

    test('STEP=caregiver seeds match dispatcher structural shape', () {
      // Caregiver phone varies per patient, so we can't byte-compare.
      // Instead, generate a canonical example and assert each seed is
      // structurally identical apart from the phone digits.
      final state = HelpProtocolState()
        ..advance()
        ..advance();
      final canonical = getHelpStep(state, '555-9999', null);

      // Build a regex that matches any phone of the form "555-NNNN" or "555-NNNNN".
      final phoneEscape = RegExp(r'555-\d{4}');
      final canonicalEscaped = RegExp.escape(canonical)
          .replaceAll(RegExp.escape('555-9999'), r'\d{3}-\d{3,4}');
      final shape = RegExp('^$canonicalEscaped\$');

      final caregiverSeeds = seedResponses
          .where((r) => r.startsWith('STEP=caregiver'))
          .toList();
      for (final seed in caregiverSeeds) {
        expect(shape.hasMatch(seed), true,
            reason: 'caregiver seed shape drifts from dispatcher: $seed');
        expect(phoneEscape.hasMatch(seed), true,
            reason: 'caregiver seed has no recognisable phone digits: $seed');
      }
    });

    test('STEP=created seeds match the create_reminder dispatcher shape', () {
      // STEP=created has an ISO timestamp that depends on `now` + trigger_at,
      // so we structural-check via regex.
      final shape = RegExp(
        r'^STEP=created\n'
        r'Reminder set: .+ at \d{4}-\d{2}-\d{2}T\d{2}:\d{2}\n'
        r'Guidance: confirm warmly in one sentence\..*',
        dotAll: true,
      );
      final createdSeeds = seedResponses
          .where((r) => r.startsWith('STEP=created'))
          .toList();
      expect(createdSeeds, isNotEmpty,
          reason: 'expected at least one STEP=created seed');
      for (final seed in createdSeeds) {
        expect(shape.hasMatch(seed), true,
            reason: 'created seed shape drifts from dispatcher: $seed');
      }
    });

    test(
      'STEP=duplicate_check seeds match the create_reminder dispatcher shape (when present)',
      () {
        final shape = RegExp(
          r'^STEP=duplicate_check\n'
          r'Found pending reminders that look similar:\n'
          r'(?:- .+\n)+'
          r'Guidance: .+',
          dotAll: true,
        );
        final dupSeeds = seedResponses
            .where((r) => r.startsWith('STEP=duplicate_check'))
            .toList();
        for (final seed in dupSeeds) {
          expect(shape.hasMatch(seed), true,
              reason: 'duplicate_check seed shape drifts from dispatcher: $seed');
        }
        // Note: zero examples is a coverage gap, not a test failure — the
        // hand-crafted seeds task will populate this.
      },
    );

    test('every STEP= response in the corpus is one of the known kinds', () {
      const knownSteps = {
        'presence',
        'reflect',
        'caregiver',
        'map_home',
        'created',
        'duplicate_check',
      };
      final unknown = seedResponses
          .map(_stepLabel)
          .where((s) => !knownSteps.contains(s))
          .toSet();
      expect(unknown, isEmpty,
          reason: 'unknown STEP labels in seeds: $unknown');
    });
  });
}
