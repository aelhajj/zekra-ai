/// Session-scoped state types shared across the agent's tool layer.
/// One-per-`ChatAgent` so multi-turn protocols (get_help 3-step ramp,
/// overdue-med cooldown) survive across turns and reset on session restart.
library;

import '../vision/face_search.dart';

/// 3-step protocol: presence → reflect → caregiver.
/// GPS variant: when distanceFromHomeKm is in the close-to-home-but-
/// disoriented window (~0.1–1.5 km), step 1 emits `STEP=map_home` instead
/// of `STEP=presence`. Reset on new session so a returning patient gets
/// the gentle ramp rather than landing on step 3 cold.
class HelpProtocolState {
  int _step = 0;

  int get nextStep => _step;

  int advance() {
    final current = _step;
    if (_step < 2) _step += 1;
    return current;
  }

  void reset() => _step = 0;
}

/// Window after surfacing an overdue dose during which we tag it
/// "ALREADY MENTIONED" instead of re-alerting. Stops re-nagging.
const overdueMentionCooldown = Duration(minutes: 30);

/// Per-session ledger keyed by `MedScheduleEntity.uid`. Owned by `ChatAgent`
/// (process-global state would leak across logout/login and tests).
class OverdueAlertRegistry {
  final Map<String, DateTime> _lastMentioned = {};

  void mark(String scheduleUid, DateTime now) {
    _lastMentioned[scheduleUid] = now;
  }

  /// Call once a TAKEN log lands so a future overdue re-alerts cleanly.
  void clear(String scheduleUid) => _lastMentioned.remove(scheduleUid);

  /// Negative diff (system clock jumped back) is treated as expired so we
  /// re-alert rather than echoing a future-dated mention.
  int? minutesSinceMention(String scheduleUid, DateTime now) {
    final last = _lastMentioned[scheduleUid];
    if (last == null) return null;
    final diff = now.difference(last);
    if (diff.isNegative || diff >= overdueMentionCooldown) return null;
    return diff.inMinutes;
  }

  /// Called once per turn so yesterday's "ALREADY MENTIONED" tag doesn't
  /// shadow today's miss when the chat spans midnight.
  void dropEntriesOlderThanDay(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    _lastMentioned.removeWhere((_, when) {
      final whenDay = DateTime(when.year, when.month, when.day);
      return whenDay.isBefore(today);
    });
  }

  void reset() => _lastMentioned.clear();
}

/// `unavailable` = feature not set up yet (no embedder/callback wired);
/// `error` = we tried and failed (corrupted photo, broken ToOne). Model
/// apologises generically on error rather than say "I don't recognize them"
/// — silence about a real failure misleads the patient.
enum IdentifyStatus { matched, noMatch, noFace, cancelled, unavailable, error }

class IdentificationOutcome {
  final IdentifyStatus status;
  final CandidateContext? match;

  const IdentificationOutcome._(this.status, this.match);

  const IdentificationOutcome.matched(CandidateContext context)
      : this._(IdentifyStatus.matched, context);
  const IdentificationOutcome.noMatch() : this._(IdentifyStatus.noMatch, null);
  const IdentificationOutcome.noFace() : this._(IdentifyStatus.noFace, null);
  const IdentificationOutcome.cancelled()
      : this._(IdentifyStatus.cancelled, null);
  const IdentificationOutcome.unavailable()
      : this._(IdentifyStatus.unavailable, null);
  const IdentificationOutcome.error() : this._(IdentifyStatus.error, null);
}
