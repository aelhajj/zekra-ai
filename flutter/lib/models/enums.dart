/// Semantic kind of a Note, which also determines decay behaviour.
///
/// The model picks one of these when calling `make_note`. Decay rates are
/// derived from the kind (see `memory/decay.dart` for the mapping).
///
/// Backwards compatibility: `fromValue` accepts both the new semantic
/// strings (`object`, `routine`, `preference`, `fact`, `event`) and the
/// legacy decay-rate strings (`volatile`, `slow_decay`, `permanent`,
/// `event`) that earlier ObjectBox rows may carry.
enum NoteKind {
  object,      // placement of a thing — "keys on counter" — decays in ~24h
  routine,     // recurring patterns ("walk Sundays", "tea 4pm") — decays in ~7d
  preference,  // likes / dislikes / lasting taste — never decays
  fact,        // relationships, identity, standing info — never decays
  event;       // date-bound — expires by `eventExpires`

  /// Serialization name. Stored in `NoteEntity.category`.
  String get value => switch (this) {
    object => 'object',
    routine => 'routine',
    preference => 'preference',
    fact => 'fact',
    event => 'event',
  };

  static NoteKind fromValue(String v) => switch (v) {
    // New semantic values
    'object' => object,
    'routine' => routine,
    'preference' => preference,
    'fact' => fact,
    'event' => event,
    // Legacy decay-rate values that older rows may still carry
    'volatile' => object,
    'slow_decay' => routine,
    'permanent' => fact,
    _ => object,
  };
}

/// Legacy alias kept for any external code that referenced the old name.
/// New code should use [NoteKind] directly.
typedef DecayCategory = NoteKind;

/// How confidently the agent should present a note.
enum FreshnessTier {
  fresh,  // present confidently
  hedge,  // present with uncertainty ("last I heard...")
  stale,  // deprioritize
}
