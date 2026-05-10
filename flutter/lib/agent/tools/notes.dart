import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../models/enums.dart';

/// `make_note` — persist an observation the patient just stated.
String makeNote(ZekraStore store, String topic, String content, DateTime now) {
  final note = NoteEntity(
    uid: 'n_${now.millisecondsSinceEpoch}',
    topic: topic,
    content: content,
    category: DecayCategory.volatile_.value,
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
String lookup(ZekraStore store, String topic) {
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) {
    final fuzzy = store.notesByTopicSubstring(topic);
    if (fuzzy.isNotEmpty) {
      final lines = fuzzy.take(5).map((n) => '- ${n.topic}: ${n.content}');
      return "No exact match for '$topic'. Related saved notes:\n"
          '${lines.join('\n')}';
    }
    return "No observations saved for '$topic'.";
  }

  final counts = <String, int>{};
  final latest = <String, DateTime>{};
  for (final note in notes) {
    counts[note.content] = (counts[note.content] ?? 0) + 1;
    final observed = DateTime.tryParse(note.observedAt) ?? DateTime.now();
    final prev = latest[note.content];
    if (prev == null || observed.isAfter(prev)) {
      latest[note.content] = observed;
    }
  }

  final sorted = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final lines = sorted.map((entry) {
    final isCurrent = entry.key == sorted.first.key;
    final tag = isCurrent ? 'CURRENT' : 'alternative (${entry.value}x)';
    final lastObserved = latest[entry.key]!;
    return '- ${entry.key} [$tag, last: '
        '${lastObserved.toIso8601String().substring(0, 16)}]';
  });
  return "Observations for '$topic':\n${lines.join('\n')}";
}
