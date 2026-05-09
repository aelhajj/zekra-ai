// Multi-layer safety validation for clinically safe output.
//
// Layer 1: System prompt (baked-in rules in reply prompt)
// Layer 2: Tool result sanitization (scrub KG data before the agent sees it)
// Layer 3: Output validation (catch banned phrases in the final response)

/// Phrases that must NEVER appear in patient-facing output.
const bannedPhrases = <String>[
  // Memory failure highlighting
  'you forgot',
  "you don't remember",
  "you can't remember",
  "you couldn't remember",
  "don't you remember",
  'i already told you',
  'i just told you',
  'as i mentioned',
  'as i said',
  'you should know',
  'you keep asking',
  'you asked that already',
  'you just asked',
  'we talked about this',
  // Recognition testing
  'do you know who',
  'do you recognize',
  'do you remember',
  'try to remember',
  'think hard',
  'try harder',
  'can you recall',
  // Diagnostic / labeling
  'you have alzheimer',
  'your alzheimer',
  'your dementia',
  'your condition',
  'your disease',
  'your memory is',
  'your memory has',
  'memory loss',
  'memory problem',
  'cognitive decline',
  // Condescending
  'good job remembering',
  "i'm proud of you for remembering",
  'see, you do remember',
];

/// Single combined alternation pattern. One pass over the text catches every
/// banned phrase regardless of overlap — sequential per-phrase replacement
/// would skip the longer phrase if a shorter prefix had already been
/// rewritten to `[...]` (e.g. "your memory has" vs "your memory is").
final _bannedPattern = RegExp(
  bannedPhrases.map((p) => '\\b${RegExp.escape(p)}\\b').join('|'),
  caseSensitive: false,
);

/// Result of validating an agent response.
class ValidationResult {
  final bool isSafe;
  final List<String> flaggedPhrases;
  final String originalText;
  final String sanitizedText;

  const ValidationResult({
    required this.isSafe,
    required this.flaggedPhrases,
    required this.originalText,
    required this.sanitizedText,
  });
}

/// Check agent output for banned phrases and return a sanitized version.
///
/// If banned phrases are found, they are redacted. The caller decides
/// whether to use the sanitized version or regenerate.
ValidationResult validateResponse(String text) {
  final matches = _bannedPattern.allMatches(text).toList();
  if (matches.isEmpty) {
    return ValidationResult(
      isSafe: true,
      flaggedPhrases: const [],
      originalText: text,
      sanitizedText: text,
    );
  }
  final flagged = <String>{
    for (final m in matches) m.group(0)!.toLowerCase(),
  };
  return ValidationResult(
    isSafe: false,
    flaggedPhrases: flagged.toList(),
    originalText: text,
    sanitizedText: text.replaceAll(_bannedPattern, '[...]'),
  );
}

// ─── Layer 2: Tool result sanitization ───────────────────────────────────────

/// Subset of banned phrases that could appear in caregiver-authored KG data.
const _kgToxicPhrases = <String>[
  'you forgot',
  "you don't remember",
  "you can't remember",
  "don't you remember",
  'you should know',
  'try to remember',
  'you have alzheimer',
  'your alzheimer',
  'your dementia',
  'your condition',
  'your disease',
  'memory loss',
  'memory problem',
  'cognitive decline',
];

final _kgToxicPattern = RegExp(
  _kgToxicPhrases.map((p) => '\\b${RegExp.escape(p)}\\b').join('|'),
  caseSensitive: false,
);

/// Hard cap on a single tool result fed back to the model. KV cache pressure
/// from a runaway tool reply (a caregiver typo producing 100 duplicate med
/// rows, a patient asking `lookup` with a noisy topic) can crash the LiteRT
/// executor mid-stream. 2 KB ≈ 500 tokens — generous for any well-shaped
/// tool reply, brutal for a pathological one. Truncated payloads get a
/// trailing marker so the model knows it's incomplete.
const int _maxToolResultChars = 2000;

/// Scrub KG data for phrases that would be harmful if the agent echoed them.
/// Also enforces [_maxToolResultChars] so a runaway tool result can't blow
/// the model's context window.
String sanitizeToolResult(String text) {
  var result = text.replaceAll(_kgToxicPattern, '[redacted]');
  if (result.length > _maxToolResultChars) {
    result = '${result.substring(0, _maxToolResultChars)}\n…(truncated)';
  }
  return result;
}
