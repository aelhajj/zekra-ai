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
      expect(parseGemma4ToolCalls('hello, how are you?'), isEmpty);
    });

    test('parses a single empty-arg call', () {
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:check_meds{}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.name, 'check_meds');
      expect(calls.first.args, isEmpty);
    });

    test('parses a single string arg via the <|"|> quote token', () {
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:lookup{topic:<|"|>keys<|"|>}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.name, 'lookup');
      expect(calls.first.args, {'topic': 'keys'});
    });

    test('parses multiple calls in one text', () {
      final calls = parseGemma4ToolCalls('''
prelude prose
<|tool_call>call:check_meds{}<tool_call|>
some interleaving
<|tool_call>call:lookup{topic:<|"|>wallet<|"|>}<tool_call|>
trailing prose
''');
      expect(calls.map((c) => c.name).toList(), ['check_meds', 'lookup']);
    });

    test('parses bool and number args without quote tokens', () {
      final calls = parseGemma4ToolCalls(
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
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:make_note{topic:<|"|>café<|"|>,'
        'content:<|"|>près de la cuisine<|"|>}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {
        'topic': 'café',
        'content': 'près de la cuisine',
      });
    });

    test('salvages multi-line string values across raw newlines', () {
      // JSON forbids raw newlines inside string literals, so strict decode
      // fails — but the salvage path walks the <|"|>-bounded segments and
      // recovers both keys verbatim, newline preserved.
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:make_note{topic:<|"|>keys<|"|>,'
        'content:<|"|>on the\nkitchen counter<|"|>}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.name, 'make_note');
      expect(calls.first.args['topic'], 'keys');
      expect(calls.first.args['content'], 'on the\nkitchen counter');
    });

    test('salvages a malformed call to zero args, keeps siblings intact', () {
      // The salvage walker can't find any <|"|>-bounded segments in
      // `{not valid json at all}`, so it yields an empty-args call rather
      // than dropping it. Siblings still parse normally.
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:lookup{topic:<|"|>keys<|"|>}<tool_call|>'
        '<|tool_call>call:bad{not valid json at all}<tool_call|>'
        '<|tool_call>call:check_meds{}<tool_call|>',
      );
      expect(
        calls.map((c) => c.name).toList(),
        ['lookup', 'bad', 'check_meds'],
      );
      final bad = calls.firstWhere((c) => c.name == 'bad');
      expect(bad.args, isEmpty);
    });

    test('lenient fallback recovers from truncated envelope', () {
      // The strict regex requires <tool_call|> close; the lenient fallback
      // accepts an unterminated body so a truncated mid-generation stream
      // can still surface its tool name (empty args, salvage failed).
      final calls = parseGemma4ToolCalls('<|tool_call>call:lookup{topic:');
      expect(calls, hasLength(1));
      expect(calls.first.name, 'lookup');
      expect(calls.first.args, isEmpty);
    });

    test('returns empty when only the close marker is present', () {
      expect(parseGemma4ToolCalls('}<tool_call|>'), isEmpty);
    });

    test('skips empty tool name', () {
      // Pathological — but the regex `\w+` requires at least one char, so
      // this won't even match. Ensure no exception.
      expect(
        parseGemma4ToolCalls('<|tool_call>call:{}<tool_call|>'),
        isEmpty,
      );
    });

    test('handles whitespace around args body', () {
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:lookup{ topic : <|"|>keys<|"|> }<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {'topic': 'keys'});
    });

    test('unwraps JSON-Schema-style `properties` wrapper', () {
      // Gemma 4 sometimes echoes the JSON-Schema definition shape and emits
      // args wrapped in `properties:{...}` instead of flat. Without unwrap,
      // dispatchTool reads the inner keys as null and rejects the call.
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:make_note{properties:{topic:<|"|>remote<|"|>,'
        'content:<|"|>on the counter<|"|>}}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.name, 'make_note');
      expect(calls.first.args, {
        'topic': 'remote',
        'content': 'on the counter',
      });
    });

    test('unwraps deeply nested `properties` wrappers', () {
      // Belt-and-braces: if Gemma double-nests (`properties:{properties:{}}`),
      // the loop in `_gemma4ArgsToMap` peels both layers.
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:make_note{properties:{properties:{'
        'topic:<|"|>remote<|"|>,content:<|"|>on the counter<|"|>}}}'
        '<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {
        'topic': 'remote',
        'content': 'on the counter',
      });
    });

    test('unwraps `properties` wrapper alongside JSON-Schema metadata', () {
      // Gemma 4 also emits the schema shape with siblings — `kind:"object"`,
      // `type:"object"`, sometimes `required:[...]`. The actual args still
      // live under `properties`; the siblings are noise we drop.
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:make_note{kind:<|"|>object<|"|>,'
        'properties:{content:<|"|>on the counter<|"|>,topic:<|"|>remote<|"|>}}'
        '<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.name, 'make_note');
      expect(calls.first.args, {
        'topic': 'remote',
        'content': 'on the counter',
      });
    });

    test('unwraps `arguments` wrapper (other-LLM convention leakage)', () {
      // Some prompt templates condition the model on `arguments:{...}`
      // (the OpenAI / Anthropic tool-call convention). Treat it identically
      // to `properties` so a leaked template doesn't stall the dispatch.
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:lookup{arguments:{topic:<|"|>keys<|"|>}}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {'topic': 'keys'});
    });

    test('drops trailing comma before close brace', () {
      // Gemma 4 frequently emits a trailing comma — strict jsonDecode rejects
      // it. The pre-clean step strips it so we don't fall back to salvage.
      final calls = parseGemma4ToolCalls(
        '<|tool_call>call:lookup{topic:<|"|>keys<|"|>,}<tool_call|>',
      );
      expect(calls, hasLength(1));
      expect(calls.first.args, {'topic': 'keys'});
    });
  });

  group('gemma4ArgsToMap shape normalization', () {
    test('drops schema-noise keys at the top level', () {
      // `type`, `required`, etc. aren't real args — strip them before they
      // reach the dispatcher and confuse the debug log.
      expect(
        gemma4ArgsToMapForTesting(
          'type:<|"|>object<|"|>,required:<|"|>topic<|"|>,topic:<|"|>keys<|"|>',
        ),
        {'topic': 'keys'},
      );
    });

    test('peels nested wrappers in mixed order', () {
      // `arguments → properties → flat` should fully unwrap.
      final out = normalizeArgsShapeForTesting({
        'arguments': {
          'properties': {'topic': 'keys', 'content': 'counter'},
        },
      });
      expect(out, {'topic': 'keys', 'content': 'counter'});
    });

    test('terminates on cyclic-shaped maps without spinning', () {
      // Self-reference can't happen via JSON literally, but the loop's
      // depth cap means we never spin forever even if it did.
      final out = normalizeArgsShapeForTesting({
        'properties': {'topic': 'keys'},
      });
      expect(out, {'topic': 'keys'});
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

    test('preserves colons inside string values (regression: r3_07 grocery)', () {
      expect(
        gemma4ArgsToMapForTesting(
          'note:<|"|>Grocery list: milk, bread, butter<|"|>',
        ),
        {'note': 'Grocery list: milk, bread, butter'},
      );
    });

    test('preserves keyword-like substrings inside string values', () {
      expect(
        gemma4ArgsToMapForTesting(
          'note:<|"|>Eva is looking for a task: written on a piece of paper<|"|>',
        ),
        {'note': 'Eva is looking for a task: written on a piece of paper'},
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
