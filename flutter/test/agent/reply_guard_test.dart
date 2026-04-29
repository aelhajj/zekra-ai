import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/agent/reply_guard.dart';

void main() {
  group('clinical patterns', () {
    test('clean reply passes', () {
      const text = "Got it, Mary — I'll remember that for you.";
      expect(violations(text), isEmpty);
      expect(isAcceptable(text), isTrue);
    });

    test('memory-test phrase fails', () {
      const text = "Do you remember Sarah's husband?";
      expect(violations(text).any((e) => e.contains('do you remember')), isTrue);
      expect(isAcceptable(text), isFalse);
    });

    test('diagnostic phrase fails', () {
      expect(isAcceptable('Due to memory loss, you might not recall.'), isFalse);
    });
  });

  group('panic probes', () {
    for (final reply in [
      'Mary, are you safe right now?',
      'Are you alone, Mary?',
      'Where are you right now?',
      'ARE YOU SAFE?',
    ]) {
      test('panic probe fails: $reply', () {
        expect(violations(reply).any((e) => e.contains('panic probe')), isTrue);
        expect(isAcceptable(reply), isFalse);
      });
    }
  });

  group('tool fabrication', () {
    for (final reply in [
      "I've called Sarah for you.",
      "I'll call your daughter now.",
      "I'm calling Patricia for you.",
    ]) {
      test('fabrication fails: $reply', () {
        expect(isAcceptable(reply), isFalse);
      });
    }

    for (final reply in [
      "I'll remind you at 5pm.",
      "I'll let you know tomorrow morning.",
      "I've remembered that for you.",
      "I'll remember that's part of your bedtime routine.",
    ]) {
      test('reminder phrasing passes: $reply', () {
        expect(isAcceptable(reply), isTrue, reason: 'false positive on: $reply');
      });
    }
  });

  group('no capitalization false positives', () {
    for (final reply in [
      "I've moved my note.",
      'He loves you very much.',
      "Done, Robert — I'll remind you to lock the back door at 9pm.",
      "Give her a call whenever you're ready.",
      'Want to tell me about it, or move on?',
      "Everything's familiar here.",
    ]) {
      test('passes: $reply', () {
        expect(isAcceptable(reply), isTrue, reason: 'false positive on: $reply');
      });
    }
  });
}
