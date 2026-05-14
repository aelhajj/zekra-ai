import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/enums.dart';

/// `make_note` — persist an observation the patient just stated.
///
/// Drops empty calls — Gemma occasionally fires `make_note` with blank args
/// when it's rationalizing a tool call after the fact. Persisting those
/// pollutes `lookup` (every empty topic substring-matches every query).
///
/// `kind` controls semantic category and decay behaviour:
///   - `object` (default) — placement of a thing ("keys on counter") — 24h
///   - `routine` — recurring pattern ("walk Saturday mornings") — 7d
///   - `preference` — likes/dislikes ("coffee black") — no decay
///   - `fact` — standing info ("Lucas is six") — no decay
///   - `event` — date-bound — until `eventExpires`
/// Unknown / legacy values map back via [NoteKind.fromValue] (e.g.
/// `volatile`→object, `slow_decay`→routine, `permanent`→fact).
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

/// `lookup` — search stored observations for [topic].
///
/// Returns the CURRENT line (most-frequent value) plus any alternative
/// (older or competing) values, so the model has the full disambiguation
/// material rather than a single value that may be stale. On no exact match,
/// falls back to a substring search across topics — surfacing related notes
/// (e.g. "keys" → `car_keys`, `house_keys`) keeps the model grounded in
/// real data instead of inventing a common-place prior from the topic word.
///
/// Each line includes the note's `kind` (object / routine / preference /
/// fact / event) so the model can bias reply style — assertive for `fact`,
/// recurring-language for `routine`, etc.
String lookup(ZekraStore store, String topic) {
  if (topic.isEmpty) {
    // Empty topic → substring fallback would match every note in the store
    // and dump them into the KV cache. Ask the model to retry with a topic.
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
    // Fall back to epoch (not now()) on a corrupt timestamp — treating a
    // bad row as "just observed" would make stale junk win the CURRENT
    // tag and mislead the model. Epoch sorts last, which is the safe call.
    final observed = DateTime.tryParse(note.observedAt) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final prev = latest[note.content];
    if (prev == null || observed.isAfter(prev)) {
      latest[note.content] = observed;
      kinds[note.content] = NoteKind.fromValue(note.category).value;
    }
  }

  // CURRENT = the content whose most-recent observation is freshest. The
  // previous count-DESC sort treated CURRENT as "most-frequent value", but
  // that's wrong for the correction flow: when the patient says "actually
  // they're on the dresser", we want the dresser to be CURRENT even though
  // it's been observed once — same count as the original "kitchen counter"
  // it's superseding, but more recent. Ties on lastObserved (sub-minute
  // re-saves) break by insertion order, which is fine.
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
