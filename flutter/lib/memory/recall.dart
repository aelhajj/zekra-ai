import '../data/zekra_store.dart';
import '../models/enums.dart';
import 'decay.dart';

/// Delete notes whose `eventExpires` is in the past. Returns the number pruned.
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

/// Delete notes whose [NoteKind] has crossed the STALE threshold. `preference`,
/// `fact`, and `event` kinds are never stale by age — `event` uses
/// [pruneExpiredNotes] against their explicit `eventExpires` instead.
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
