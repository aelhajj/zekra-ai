/// Session-scoped state types shared across the agent's tool layer.
///
/// These live one-per-`ChatAgent` (not per-call) so multi-turn protocols
/// like the `get_help` 3-step ramp and the medication-overdue cooldown
/// survive across turns within a session and reset cleanly when the chat
/// is restarted.
library;

import '../vision/face_search.dart';

/// Per-conversation state for the `get_help` 3-step protocol.
///
/// Step 1 (`presence`) — acknowledge the patient's feeling without solving.
/// Step 2 (`reflect`) — mirror what they're experiencing back to them.
/// Step 3 (`caregiver`) — surface the caregiver phone verbatim.
///
/// Step 1 has a GPS-driven variant: when `distanceFromHomeKm` is in the
/// close-to-home-but-disoriented window (roughly 0.1–1.5 km), the dispatcher
/// emits `STEP=map_home` instead of `STEP=presence` — surfacing a map button
/// is more actionable than verbal acknowledgement when the patient just needs
/// to find their way back. Subsequent calls fall through to reflect →
/// caregiver as normal if the patient remains distressed.
///
/// State must be reset when a new chat session starts so a returning patient
/// gets the gentle ramp again rather than landing on step 3 cold.
class HelpProtocolState {
  int _step = 0;

  int get nextStep => _step;

  /// Advance one step and return the value that was current before the bump.
  int advance() {
    final current = _step;
    if (_step < 2) _step += 1;
    return current;
  }

  void reset() => _step = 0;
}

/// Window during which an overdue dose, once surfaced to the patient, is
/// returned with a softer "ALREADY MENTIONED" tag rather than a fresh
/// OVERDUE alert. Stops the agent re-nagging when the patient asks again.
const overdueMentionCooldown = Duration(minutes: 30);

/// Tracks when an overdue medication dose was last surfaced to the patient,
/// keyed by `MedScheduleEntity.uid`. Owned by `ChatAgent` so each chat
/// session has its own cooldown ledger — process-global state would carry
/// stale alerts across logout/login and make tests interfere with each other.
///
/// Implementation note: every method is purely synchronous, so the registry
/// is safe to share across concurrent tool dispatches inside one session
/// without any explicit locking (the host event loop is single-threaded).
class OverdueAlertRegistry {
  final Map<String, DateTime> _lastMentioned = {};

  /// Mark [scheduleUid] as just-surfaced at [now]. Idempotent.
  void mark(String scheduleUid, DateTime now) {
    _lastMentioned[scheduleUid] = now;
  }

  /// Forget any prior mention for [scheduleUid] — call once a TAKEN log
  /// lands so a future overdue (skipped next dose) re-alerts cleanly.
  void clear(String scheduleUid) => _lastMentioned.remove(scheduleUid);

  /// Minutes since this schedule was last surfaced, or null when no mention
  /// is on file or the cooldown has expired. A negative diff (system clock
  /// jumped backward) is treated as expired so we re-alert rather than
  /// echoing a future-dated mention.
  int? minutesSinceMention(String scheduleUid, DateTime now) {
    final last = _lastMentioned[scheduleUid];
    if (last == null) return null;
    final diff = now.difference(last);
    if (diff.isNegative || diff >= overdueMentionCooldown) return null;
    return diff.inMinutes;
  }

  /// Drop entries whose mention falls on a calendar day other than [now]'s.
  /// Called once per turn so yesterday's "ALREADY MENTIONED" tag doesn't
  /// shadow today's miss when the chat session spans midnight.
  void dropEntriesOlderThanDay(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    _lastMentioned.removeWhere((_, when) {
      final whenDay = DateTime(when.year, when.month, when.day);
      return whenDay.isBefore(today);
    });
  }

  /// Drop everything. Call on session reset.
  void reset() => _lastMentioned.clear();
}

// ─── Identification outcomes (whos_with_me) ──────────────────────────────────

/// Outcome of a `whos_with_me` camera capture + face search round-trip.
///
/// The chat tab supplies the `identifyFromCamera` callback that produces
/// these. `whos_with_me` is the only tool that drives a UI interaction
/// mid-dispatch — every other tool is a pure data lookup.
///
/// `unavailable` and `error` look similar but mean different things to the
/// patient: `unavailable` is "the feature isn't set up yet" (no embedder, no
/// callback wired), `error` is "we tried and something went wrong"
/// (corrupted photo, failed search, broken ToOne relation). The model is
/// told to apologise generically on `error` rather than say "I don't
/// recognize them" — silence about a real failure misleads the patient.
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
