/// Semantic kind of a Note. `fromValue` also accepts legacy decay-rate
/// strings (volatile / slow_decay / permanent) that older rows may carry.
/// Decay mapping lives in `memory/decay.dart`.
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

/// How confidently the agent should present a note.
enum FreshnessTier {
  fresh,  // present confidently
  hedge,  // present with uncertainty ("last I heard...")
  stale,  // deprioritize
}
