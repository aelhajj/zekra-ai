import 'dart:math' as math;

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

/// Frequency-weighted recency score for ranking note alternatives.
///
/// score = count * recencyFactor
/// Recency decays over days: 1.0 at t=0, ~0.5 at 24h, ~0.33 at 48h.
double recallScore(int count, DateTime lastObserved) {
  final ageHours = math.max(DateTime.now().difference(lastObserved).inSeconds / 3600.0, 0.0);
  final recency = 1.0 / (1.0 + ageHours / 24.0);
  return count * recency;
}
