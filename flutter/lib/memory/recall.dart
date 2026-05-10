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

/// Delete notes whose `eventExpires` is in the past. Returns the number
/// of notes pruned. Lazy decay — call from query-time and on app resume,
/// no scheduler needed.
int pruneExpiredNotes(ZekraStore store, {DateTime? now}) {
  final cutoff = now ?? DateTime.now();
  var pruned = 0;
  for (final note in store.listNotes()) {
    final expires = note.eventExpires;
    if (expires == null) continue;
    final dt = DateTime.tryParse(expires);
    if (dt == null) continue;
    if (dt.isBefore(cutoff)) {
      store.deleteNote(note.obxId);
      pruned++;
    }
  }
  return pruned;
}

/// Delete notes whose [DecayCategory] has crossed the STALE threshold.
///
/// Volatile notes (object locations, ad-hoc observations) go stale at 24h;
/// slow-decay notes (routines, habits) at 7 days. Permanent + event notes
/// are never stale by category — `event` notes use [pruneExpiredNotes]
/// against their explicit `eventExpires` field instead.
///
/// Returns the number of notes deleted. Idempotent — a second call within
/// the same wall-clock minute is a no-op.
int pruneStaleNotes(ZekraStore store, {DateTime? now}) {
  final stamp = now ?? DateTime.now();
  var pruned = 0;
  for (final note in store.listNotes()) {
    final category = DecayCategory.fromValue(note.category);
    final observed = DateTime.tryParse(note.observedAt) ?? stamp;
    if (freshnessTier(observed, category, now: stamp) == FreshnessTier.stale) {
      store.deleteNote(note.obxId);
      pruned++;
    }
  }
  return pruned;
}

/// Search notes by topic, return frequency-ranked results.
///
/// Groups notes by content, counts occurrences, and ranks by
/// score = count * recencyFactor. The most recent note is marked
/// as current; the rest are alternatives sorted by score.
List<RecallResult> recallTopic(ZekraStore store, String topic) {
  pruneExpiredNotes(store);
  final notes = store.notesByTopic(topic);
  if (notes.isEmpty) return [];

  final now = DateTime.now();

  // Group by content: count occurrences, track most recent
  final groups = <String, _NoteGroup>{};
  for (final note in notes) {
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
  final mostRecentContent = notes.first.content;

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
