import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/enums.dart';

/// Drops empty calls — Gemma occasionally fires `make_note` with blank
/// args, and persisting those pollutes `lookup` (every empty topic
/// substring-matches every query).
String makeNote(
  ZekraStore store,
  String topic,
  String content,
  DateTime now, {
  String kind = 'object',
}) {
  if (topic.isEmpty || content.isEmpty) {
    return 'STEP=skipped\n'
        'reason: empty topic or content\n'
        "hint: The note couldn't be saved because either the topic or the "
        "content was empty. Don't claim it was saved. Ask the patient to "
        "repeat what they wanted noted.";
  }
  final note = NoteEntity(
    uid: 'n_${now.millisecondsSinceEpoch}',
    topic: topic,
    content: content,
    category: NoteKind.fromValue(kind).value,
  );
  store.putNote(note);
  return 'STEP=saved\n'
      'topic: $topic\n'
      'content: $content\n'
      "hint: Note saved. Acknowledge briefly and warmly — echo back what was "
      "saved so the patient knows you got it ('Got it, your $topic are "
      "$content.' / 'OK, $content.'). Don't say 'noted' alone; restate the "
      "value.";
}

String lookup(ZekraStore store, String topic) {
  if (topic.isEmpty) {
    // Empty topic would substring-match every note and flood the KV cache.
    return 'STEP=needs_topic\n'
        "hint: No topic was given so there's nothing to look up. Ask the "
        "patient what they were trying to find — 'What were you looking "
        "for?' Don't pretend you searched.";
  }
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) {
    final fuzzy = store.notesByTopicSubstring(topic);
    if (fuzzy.isNotEmpty) {
      final lines = fuzzy.take(5).map((n) {
        final k = NoteKind.fromValue(n.category).value;
        return '- ${n.topic}: ${n.content} [kind=$k]';
      });
      return "STEP=fuzzy_match\n"
          "query: $topic\n"
          "related:\n${lines.join('\n')}\n"
          "hint: No exact match, but related notes turned up. Offer the "
          "closest one as a gentle suggestion — 'I don't have a note for "
          "$topic specifically, but I have one for X — would that help?' "
          "Don't claim certainty about a fuzzy match.";
    }
    return "STEP=no_match\n"
        "query: $topic\n"
        "hint: Nothing saved for '$topic'. Be honest — 'I don't have a "
        "note about that' / 'I haven't written anything down about $topic.' "
        "Don't invent a location or a value. If it sounds like a routine "
        "object (keys, glasses, phone), gently suggest the caregiver could "
        "help track it down.";
  }

  final counts = <String, int>{};
  final latest = <String, DateTime>{};
  final kinds = <String, String>{};
  for (final note in notes) {
    counts[note.content] = (counts[note.content] ?? 0) + 1;
    // Epoch (not now()) on a corrupt timestamp — treating a bad row as
    // "just observed" would let stale junk win the CURRENT tag.
    final observed = DateTime.tryParse(note.observedAt) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final prev = latest[note.content];
    if (prev == null || observed.isAfter(prev)) {
      latest[note.content] = observed;
      kinds[note.content] = NoteKind.fromValue(note.category).value;
    }
  }

  // CURRENT = freshest observation, not most-frequent. The correction flow
  // ("actually they're on the dresser") needs the new value to win over the
  // older value it supersedes, even at the same count.
  final mostRecentContent =
      latest.entries.reduce((a, b) => a.value.isAfter(b.value) ? a : b).key;

  final sorted = counts.entries.toList()
    ..sort((a, b) {
      if (a.key == mostRecentContent) return -1;
      if (b.key == mostRecentContent) return 1;
      return b.value.compareTo(a.value);
    });
  final lines = sorted.map((entry) {
    final isCurrent = entry.key == mostRecentContent;
    final tag = isCurrent ? 'CURRENT' : 'alternative (${entry.value}x)';
    final lastObserved = latest[entry.key]!;
    final kind = kinds[entry.key]!;
    return '- ${entry.key} [kind=$kind, $tag, last: '
        '${lastObserved.toIso8601String().substring(0, 16)}]';
  });
  return "STEP=found\n"
      "topic: $topic\n"
      "observations:\n${lines.join('\n')}\n"
      "hint: Reply with the CURRENT value (the one tagged CURRENT — that's "
      "the most recently observed). Don't recite alternatives unless asked. "
      "Phrase naturally: 'Your $topic are on the kitchen counter.' If kind "
      "is `routine`/`preference`/`fact`, you can be assertive. If kind is "
      "`object`, phrase it as a known location.";
}
