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

// ─── Recoverable-failure steps ───────────────────────────────────────────────
//
// STEP sentinels that mean "the action FAILED but the model has enough info
// to either ask the patient a clarification question or re-call the tool with
// corrected args." Distinct from terminal steps (logged|marked|created|...)
// where the action succeeded, and from soft-fail steps (nothing_due|no_pending)
// where the patient should just be told plainly.
//
// chat_flow.dart uses these to (a) prepend strict instructions to the tool
// result fed back to the model and (b) detect false-success prose
// ("I've noted that you took it.") on the next response.
const _recoverableFailureSteps = <String>[
  'unknown_med',
  'unknown_reminder',
  'needs_title',
  'duplicate_check',
  'no_match',
  'low_confidence',
];

/// Returns the recoverable-failure STEP name found in [toolResult], or null
/// when the result isn't one of them. Matches on `STEP=<name>` at any position.
String? recoverableFailureStep(String toolResult) {
  for (final step in _recoverableFailureSteps) {
    if (toolResult.contains('STEP=$step')) return step;
  }
  return null;
}

/// When [toolResult] is a recoverable failure, append a strict instruction
/// to the result text so the model sees both the data AND the directive in
/// the same tool-response frame. Returns the input unchanged otherwise.
///
/// This is the cheap, first-line guard against the model claiming success
/// after the action failed (e.g. "I've noted that you took it" after
/// `STEP=unknown_med`). chat_flow.dart adds a second-line guard (retry on
/// statement-shaped response).
String augmentIfRecoverableFailure(String toolResult) {
  if (recoverableFailureStep(toolResult) == null) return toolResult;
  return '$toolResult\n\n'
      'FAILURE — the action did NOT succeed. Do not say "noted", "logged", '
      '"recorded", "marked", or "done". Either ask the patient a clarifying '
      'question (end with a question mark), or re-call the tool with the '
      'corrected argument.';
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
