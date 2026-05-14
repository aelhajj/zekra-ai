import '../data/zekra_store.dart';
import '../models/enums.dart';
import 'decay.dart';

/// Delete notes whose `eventExpires` is in the past. Returns the number
/// of notes pruned. Lazy decay — call from the periodic in-app prune
/// timer in [ZekraShell] and on app resume.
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

/// Delete notes whose [NoteKind] has crossed the STALE threshold.
///
/// `object` notes (placements, ad-hoc observations) go stale at 24h;
/// `routine` notes (recurring patterns) at 7 days. `preference`, `fact`,
/// and `event` are never stale by kind — `event` notes use
/// [pruneExpiredNotes] against their explicit `eventExpires` field instead.
///
/// Returns the number of notes deleted. Idempotent — a second call within
/// the same wall-clock minute is a no-op.
int pruneStaleNotes(ZekraStore store, {DateTime? now}) {
  final stamp = now ?? DateTime.now();
  var pruned = 0;
  for (final note in store.listNotes()) {
    final kind = NoteKind.fromValue(note.category);
    final observed = DateTime.tryParse(note.observedAt) ?? stamp;
    if (freshnessTier(observed, kind, now: stamp) == FreshnessTier.stale) {
      store.deleteNote(note.obxId);
      pruned++;
    }
  }
  return pruned;
}
