/// How quickly a Note goes stale.
enum DecayCategory {
  volatile_,   // location observations, <24h (trailing _ avoids Dart keyword)
  slowDecay,   // routines, habits, <7d
  permanent,   // identity facts, never expires
  event;       // expires after a specific date

  /// Serialization name matching the Python StrEnum values.
  String get value => switch (this) {
    volatile_ => 'volatile',
    slowDecay => 'slow_decay',
    permanent => 'permanent',
    event => 'event',
  };

  static DecayCategory fromValue(String v) => switch (v) {
    'volatile' => volatile_,
    'slow_decay' => slowDecay,
    'permanent' => permanent,
    'event' => event,
    _ => volatile_,
  };
}

/// How confidently the agent should present a note.
enum FreshnessTier {
  fresh,  // present confidently
  hedge,  // present with uncertainty ("last I heard...")
  stale,  // deprioritize
}
