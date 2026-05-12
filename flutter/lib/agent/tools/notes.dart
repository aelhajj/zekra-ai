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
    return 'STEP=skipped\nreason: empty topic or content';
  }
  final note = NoteEntity(
    uid: 'n_${now.millisecondsSinceEpoch}',
    topic: topic,
    content: content,
    category: NoteKind.fromValue(kind).value,
  );
  store.putNote(note);
  return 'saved: $topic = $content';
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
    return 'STEP=needs_topic';
  }
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) {
    final fuzzy = store.notesByTopicSubstring(topic);
    if (fuzzy.isNotEmpty) {
      final lines = fuzzy.take(5).map((n) {
        final k = NoteKind.fromValue(n.category).value;
        return '- ${n.topic}: ${n.content} [kind=$k]';
      });
      return "No exact match for '$topic'. Related saved notes:\n"
          '${lines.join('\n')}';
    }
    return "No observations saved for '$topic'.";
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

  final sorted = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final lines = sorted.map((entry) {
    final isCurrent = entry.key == sorted.first.key;
    final tag = isCurrent ? 'CURRENT' : 'alternative (${entry.value}x)';
    final lastObserved = latest[entry.key]!;
    final kind = kinds[entry.key]!;
    return '- ${entry.key} [kind=$kind, $tag, last: '
        '${lastObserved.toIso8601String().substring(0, 16)}]';
  });
  return "Observations for '$topic':\n${lines.join('\n')}";
}
