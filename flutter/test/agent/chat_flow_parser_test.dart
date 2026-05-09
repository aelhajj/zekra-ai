// Adversarial coverage for the Gemma 4 native tool-call parser. The wire
// format is asymmetric (`<|tool_call>` open, `<tool_call|>` close) and uses
// `<|"|>` as the string-quote token, which we replace with `"` before
// JSON-decoding. These tests pin down the edge cases that bit during live
// testing on Pixel.

import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/agent/chat_flow.dart';

void main() {
  group('parseGemma4ToolCalls', () {
    test('returns empty when text contains no tool-call envelope', () {
      expect(parseGemma4ToolCallsForTesting('hello, how are you?'), isEmpty);
    });

    test('parses a single empty-arg call', () {
      final calls = parseGemma4ToolCallsForTesting(
        '<|tool_call>call:check_meds{}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.name, 'check_meds');
      expect(calls.first.args, isEmpty);
    });

    test('parses a single string arg via the <|"|> quote token', () {
      final calls = parseGemma4ToolCallsForTesting(
        '<|tool_call>call:lookup{topic:<|"|>keys<|"|>}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.name, 'lookup');
      expect(calls.first.args, {'topic': 'keys'});
    });

    test('parses multiple calls in one text', () {
      final calls = parseGemma4ToolCallsForTesting('''
prelude prose
<|tool_call>call:check_meds{}<tool_call|>
some interleaving
<|tool_call>call:lookup{topic:<|"|>wallet<|"|>}<tool_call|>
trailing prose
''');
      expect(calls.map((c) => c.name).toList(), ['check_meds', 'lookup']);
    });

    test('parses bool and number args without quote tokens', () {
      final calls = parseGemma4ToolCallsForTesting(
        '<|tool_call>call:create_reminder{title:<|"|>pills<|"|>,'
        'trigger_at:<|"|>5pm<|"|>,confirm:true}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {
        'title': 'pills',
        'trigger_at': '5pm',
        'confirm': true,
      });
    });

    test('handles unicode inside string values', () {
      final calls = parseGemma4ToolCallsForTesting(
        '<|tool_call>call:make_note{topic:<|"|>café<|"|>,'
        'content:<|"|>près de la cuisine<|"|>}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {
        'topic': 'café',
        'content': 'près de la cuisine',
      });
    });

    test('handles dotAll multi-line args (newline inside string value)', () {
      // The tool-call regex uses dotAll, but JSON itself doesn't tolerate raw
      // newlines in strings — we expect this to surface as a parse failure
      // and the call to be dropped (logged to debugPrint), not crash.
      final calls = parseGemma4ToolCallsForTesting(
        '<|tool_call>call:make_note{topic:<|"|>keys<|"|>,'
        'content:<|"|>on the\nkitchen counter<|"|>}<tool_call|>',
      );
      // Whichever side ultimately handles it, the contract is "no exception".
      // Today it drops the malformed call and returns empty.
      expect(calls, isEmpty);
    });

    test('drops a malformed call but keeps siblings', () {
      final calls = parseGemma4ToolCallsForTesting(
        '<|tool_call>call:lookup{topic:<|"|>keys<|"|>}<tool_call|>'
        '<|tool_call>call:bad{not valid json at all}<tool_call|>'
        '<|tool_call>call:check_meds{}<tool_call|>',
      );
      expect(calls.map((c) => c.name).toList(), ['lookup', 'check_meds']);
    });

    test('returns empty when only the open marker is present', () {
      expect(
        parseGemma4ToolCallsForTesting('<|tool_call>call:lookup{topic:'),
        isEmpty,
      );
    });

    test('returns empty when only the close marker is present', () {
      expect(parseGemma4ToolCallsForTesting('}<tool_call|>'), isEmpty);
    });

    test('skips empty tool name', () {
      // Pathological — but the regex `\w+` requires at least one char, so
      // this won't even match. Ensure no exception.
      expect(
        parseGemma4ToolCallsForTesting('<|tool_call>call:{}<tool_call|>'),
        isEmpty,
      );
    });

    test('handles whitespace around args body', () {
      final calls = parseGemma4ToolCallsForTesting(
        '<|tool_call>call:lookup{ topic : <|"|>keys<|"|> }<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {'topic': 'keys'});
    });
  });

  group('gemma4ArgsToMap', () {
    test('returns empty map for empty body', () {
      expect(gemma4ArgsToMapForTesting(''), isEmpty);
      expect(gemma4ArgsToMapForTesting('   '), isEmpty);
    });

    test('decodes single string arg', () {
      expect(
        gemma4ArgsToMapForTesting('topic:<|"|>keys<|"|>'),
        {'topic': 'keys'},
      );
    });

    test('decodes mixed types', () {
      expect(
        gemma4ArgsToMapForTesting(
          'title:<|"|>pills<|"|>,count:3,confirm:true',
        ),
        {'title': 'pills', 'count': 3, 'confirm': true},
      );
    });

    test('preserves underscore in keys', () {
      expect(
        gemma4ArgsToMapForTesting('trigger_at:<|"|>5pm<|"|>'),
        {'trigger_at': '5pm'},
      );
    });

    test('throws on unparseable garbage so caller can drop the call', () {
      expect(
        () => gemma4ArgsToMapForTesting('not valid json at all'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
