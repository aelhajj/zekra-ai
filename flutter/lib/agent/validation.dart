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

/// Precompiled word-boundary patterns for each banned phrase.
final _bannedPatterns = bannedPhrases.map((phrase) {
  final escaped = RegExp.escape(phrase);
  return RegExp('\\b$escaped\\b', caseSensitive: false);
}).toList();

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
  final flagged = <String>[];
  var sanitized = text;

  for (var i = 0; i < _bannedPatterns.length; i++) {
    if (_bannedPatterns[i].hasMatch(sanitized)) {
      flagged.add(bannedPhrases[i]);
      sanitized = sanitized.replaceAll(_bannedPatterns[i], '[...]');
    }
  }

  return ValidationResult(
    isSafe: flagged.isEmpty,
    flaggedPhrases: flagged,
    originalText: text,
    sanitizedText: sanitized,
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

final _kgToxicPatterns = _kgToxicPhrases.map((phrase) {
  final escaped = RegExp.escape(phrase);
  return RegExp('\\b$escaped\\b', caseSensitive: false);
}).toList();

/// Scrub KG data for phrases that would be harmful if the agent echoed them.
String sanitizeToolResult(String text) {
  var result = text;
  for (var i = 0; i < _kgToxicPatterns.length; i++) {
    if (_kgToxicPatterns[i].hasMatch(result)) {
      result = result.replaceAll(_kgToxicPatterns[i], '[redacted]');
    }
  }
  return result;
}
