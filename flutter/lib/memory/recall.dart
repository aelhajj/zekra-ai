import '../data/zekra_store.dart';
import '../models/enums.dart';
import 'decay.dart';

/// A ranked observation for a topic.
class RecallResult {
  final String content;
  final int count;
  final DateTime lastObserved;
  final FreshnessTier freshness;
  final double score;
  final bool isCurrent;

  const RecallResult({
    required this.content,
    required this.count,
    required this.lastObserved,
    required this.freshness,
    required this.score,
    required this.isCurrent,
  });
}

/// Search notes by topic, return frequency-ranked results.
///
/// Groups notes by content, counts occurrences, and ranks by
/// score = count * recencyFactor. The most recent note is marked
/// as current; the rest are alternatives sorted by score.
List<RecallResult> recallTopic(ZekraStore store, String topic) {
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) return [];

  final now = DateTime.now();

  // Filter out expired event entries
  final active = notes.where((note) {
    if (note.eventExpires != null) {
      final expires = DateTime.tryParse(note.eventExpires!);
      if (expires != null && expires.isBefore(now)) return false;
    }
    return true;
  }).toList();

  if (active.isEmpty) return [];

  // Group by content: count occurrences, track most recent
  final groups = <String, _NoteGroup>{};
  for (final note in active) {
    final observed = DateTime.tryParse(note.observedAt) ?? now;
    final category = DecayCategory.fromValue(note.category);

    final group = groups.putIfAbsent(
      note.content,
      () => _NoteGroup(count: 0, lastObserved: observed, category: category),
    );
    group.count++;
    if (observed.isAfter(group.lastObserved)) {
      group.lastObserved = observed;
    }
  }

  // The overall most recent content
  final mostRecentContent = active.first.content;

  // Build ranked results
  final results = groups.entries.map((entry) {
    final group = entry.value;
    return RecallResult(
      content: entry.key,
      count: group.count,
      lastObserved: group.lastObserved,
      freshness: freshnessTier(group.lastObserved, group.category),
      score: recallScore(group.count, group.lastObserved),
      isCurrent: entry.key == mostRecentContent,
    );
  }).toList();

  // Sort: current first, then by score descending
  results.sort((a, b) {
    if (a.isCurrent != b.isCurrent) return a.isCurrent ? -1 : 1;
    return b.score.compareTo(a.score);
  });

  return results;
}

class _NoteGroup {
  int count;
  DateTime lastObserved;
  DecayCategory category;

  _NoteGroup({
    required this.count,
    required this.lastObserved,
    required this.category,
  });
}
