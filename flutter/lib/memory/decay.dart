import '../models/enums.dart';

/// Freshness thresholds per NoteKind: (freshLimit, hedgeLimit).
/// Below freshLimit → FRESH, below hedgeLimit → HEDGE, else → STALE.
/// Kinds not present here never go stale (preference, fact, event).
const _thresholds = {
  NoteKind.object: (Duration(hours: 6), Duration(hours: 24)),
  NoteKind.routine: (Duration(days: 2), Duration(days: 7)),
};

/// Determine how confidently the agent should present a note.
///
/// [now] is exposed for tests and the resume-time prune sweep so callers
/// can compute a deterministic tier rather than rely on wall-clock time.
FreshnessTier freshnessTier(
  DateTime observedAt,
  NoteKind kind, {
  DateTime? now,
}) {
  // preference and fact are lasting; event uses its own eventExpires field.
  if (kind == NoteKind.preference || kind == NoteKind.fact || kind == NoteKind.event) {
    return FreshnessTier.fresh;
  }

  final threshold = _thresholds[kind];
  if (threshold == null) return FreshnessTier.fresh;

  final age = (now ?? DateTime.now()).difference(observedAt);
  if (age < threshold.$1) return FreshnessTier.fresh;
  if (age < threshold.$2) return FreshnessTier.hedge;
  return FreshnessTier.stale;
}
