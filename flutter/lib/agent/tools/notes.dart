import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/enums.dart';

/// Drops empty calls, Gemma occasionally fires `make_note` with blank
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
      "hint: Note saved. Acknowledge briefly and warmly, one short sentence, "
      "natural English. Restate the value so the patient knows it's caught "
      "(e.g. 'Got it, $content.' or 'OK, I have $topic: $content.'). "
      "Avoid the words 'noted', 'logged', 'saved' alone.";
}

String lookup(ZekraStore store, String topic) {
  if (topic.isEmpty) {
    // Empty topic would substring-match every note and flood the KV cache.
    return 'STEP=needs_topic\n'
        "hint: No topic was given so there's nothing to look up. Ask the "
        "patient what they were trying to find, 'What were you looking "
        "for?' Don't pretend you searched.";
  }
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) {
    // Fuzzy substring match still counts as STEP=found, the model treats
    // both the same prose-wise, so we don't need a separate STEP. The
    // `match: fuzzy` marker lets prose hedge gently when needed.
    // Fuzzy substring match still counts as STEP=found; `match: fuzzy` hedges.
    final fuzzy = store.notesByTopicSubstring(topic);
    if (fuzzy.isNotEmpty) {
      final lines = fuzzy.take(5).map((n) {
        final k = NoteKind.fromValue(n.category).value;
        return '- ${n.topic}: ${n.content} [kind=$k]';
      });
      return "STEP=found\n"
          "query: $topic\n"
          "match: fuzzy\n"
          "related:\n${lines.join('\n')}\n"
          "hint: No exact match, but related notes turned up. Offer the "
          "closest related topic by NAME (use the actual topic value from "
          "the related list above; don't print a placeholder). Hedge gently: "
          "'I don't have a note for $topic, but I have one for <related_topic> "
          ", would that help?'";
    }
    return "STEP=no_match\n"
        "query: $topic\n"
        "hint: Nothing saved for '$topic'. Be honest, 'I don't have a "
        "note about that' / 'I haven't written anything down about $topic.' "
        "Don't invent a location or value. Stay with the patient: ask where "
        "they usually keep it, or what they last did with it. Do NOT redirect "
        "to a caregiver, that's their job to track lost objects, not yours "
        "to delegate.";
  }

  final counts = <String, int>{};
  final latest = <String, DateTime>{};
  final kinds = <String, String>{};
  for (final note in notes) {
    counts[note.content] = (counts[note.content] ?? 0) + 1;
    // Skip rows with un-parseable observedAt entirely, a bogus timestamp
    // would either pick the freshness race non-deterministically (now()) or
    // anchor every bad row at epoch (tying with all other bad rows).
    final observed = DateTime.tryParse(note.observedAt);
    if (observed == null) continue;
    final prev = latest[note.content];
    if (prev == null || observed.isAfter(prev)) {
      latest[note.content] = observed;
      kinds[note.content] = NoteKind.fromValue(note.category).value;
    }
  }

  if (latest.isEmpty) {
    // All matching notes had unparseable timestamps, treat as no usable hit.
    return "STEP=no_match\n"
        "query: $topic\n"
        "hint: Notes for '$topic' exist but their timestamps are unreadable, "
        "so I can't tell which is current. Ask the patient what they were "
        "looking for so we can re-record it.";
  }

  // CURRENT = freshest observation, not most-frequent.
  final mostRecentContent =
      latest.entries.reduce((a, b) => a.value.isAfter(b.value) ? a : b).key;

  final sorted = counts.entries
      .where((e) => latest.containsKey(e.key))
      .toList()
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
      "match: exact\n"
      "observations:\n${lines.join('\n')}\n"
      "hint: Reply with the CURRENT value (the one tagged CURRENT, that's "
      "the most recently observed). Don't recite alternatives unless asked. "
      "Phrase naturally: 'Your $topic are on the kitchen counter.' If kind "
      "is `routine`/`preference`/`fact`, you can be assertive. If kind is "
      "`object`, phrase it as a known location.";
}
