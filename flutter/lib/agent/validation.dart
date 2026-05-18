/// Phrases that must NEVER appear in patient-facing output.
const bannedPhrases = <String>[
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
  'do you know who',
  'do you recognize',
  'do you remember',
  'try to remember',
  'think hard',
  'try harder',
  'can you recall',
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
  'good job remembering',
  "i'm proud of you for remembering",
  'see, you do remember',
  // Base-Gemma refusal leaks — the patient owns the data, the model has
  // access via tools. These phrasings recurred across pool-driven generation.
  'i do not have access to your',
  "i don't have access to your",
  'i do not have access to that',
  "i don't have access to that",
  'real-time location',
  'tomorrow\'s schedule',
  // Internal-mechanic / wire-format leaks
  'the tool indicated',
  'tool execution failed',
  'i have initiated the',
  "i've initiated the",
  'fire `get_help`',
  'fire `where_am_i`',
  'i seem to have failed',
];

// Single combined alternation: sequential per-phrase replacement would skip
// the longer phrase if a shorter prefix had already been rewritten to `[...]`
// (e.g. "your memory has" vs "your memory is").
final _bannedPattern = RegExp(
  bannedPhrases.map((p) => '\\b${RegExp.escape(p)}\\b').join('|'),
  caseSensitive: false,
);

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

// flutter_gemma 0.15 sometimes returns KV-cache garbage: coherent English then
// mid-stream switch into Thai/Chinese/Arabic. No exception fires (chat_flow's
// _isKvCacheCrash only catches LiteRT executor errors), so the patient sees
// the corrupted reply and the next turn stays poisoned. Heuristic: count
// script-family runs; a patient reply is effectively monolingual.
bool looksLikeCorruptedResponse(String text) {
  if (text.length < 20) return false;
  var latinCount = 0;
  var arabicCount = 0;
  var cjkOrThaiCount = 0;
  for (final rune in text.runes) {
    if (rune < 0x80) {
      if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
        latinCount++;
      }
    } else if (rune >= 0x0600 && rune <= 0x06FF) {
      arabicCount++;
    } else if ((rune >= 0x0E00 && rune <= 0x0E7F) ||
        (rune >= 0x3000 && rune <= 0x9FFF) ||
        (rune >= 0xAC00 && rune <= 0xD7AF)) {
      cjkOrThaiCount++;
    } else if (rune >= 0x00C0 && rune <= 0x024F) {
      latinCount++;
    }
  }
  // 10-char threshold ≈ a clause, not a stray accent or named entity.
  final hasLatin = latinCount >= 10;
  final hasArabic = arabicCount >= 10;
  final hasCjkOrThai = cjkOrThaiCount >= 10;
  final scriptsSeen =
      (hasLatin ? 1 : 0) + (hasArabic ? 1 : 0) + (hasCjkOrThai ? 1 : 0);
  return scriptsSeen >= 2;
}

// STEP sentinels meaning "the action FAILED but the model can ask a
// clarification question or re-call the tool with corrected args." Distinct
// from terminal steps (logged|marked|created) and soft-fail steps
// (nothing_due|no_pending). chat_flow.dart uses these to prepend strict
// instructions and detect false-success prose on the next response.
const _recoverableFailureSteps = <String>[
  'unknown_med',
  // `unknown_reminder` intentionally excluded — the strict "ask or re-call"
  // nudge fought against the legitimate "narration, just acknowledge" path.
  // reminders.dart's own guidance lets the model judge based on whether any
  // pending title plausibly matches.
  'needs_title',
  'needs_time',
  'needs_query',
  'needs_topic',
  'duplicate_check',
  'no_match',
  'low_confidence',
  // Patient claimed a dose but none was due — must clarify to avoid
  // dangerous double-dose acknowledgement.
  'nothing_due',
  // Emitted by dispatchTool's default arm when the model calls a tool that
  // doesn't exist. The hint enumerates valid tools so the model can re-emit.
  'unknown_tool',
];

String? recoverableFailureStep(String toolResult) {
  for (final step in _recoverableFailureSteps) {
    // Word boundary prevents `unknown_med` from matching `unknown_med_v2`.
    if (RegExp('STEP=${RegExp.escape(step)}\\b').hasMatch(toolResult)) {
      return step;
    }
  }
  return null;
}

/// First-line guard against the model claiming success after the action
/// failed (e.g. "I've noted that you took it" after `STEP=unknown_med`).
/// chat_flow.dart adds a second-line guard (retry on statement-shaped reply).
String augmentIfRecoverableFailure(String toolResult) {
  if (recoverableFailureStep(toolResult) == null) return toolResult;
  return '$toolResult\n\n'
      'FAILURE — the action did NOT succeed. Do not say "noted", "logged", '
      '"recorded", "marked", or "done". Either ask the patient a clarifying '
      'question (end with a question mark), or re-call the tool with the '
      'corrected argument.';
}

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

/// Hard cap on tool result size. KV cache pressure from a runaway tool reply
/// (caregiver typo producing 100 duplicate med rows, noisy `lookup` topic)
/// can crash the LiteRT executor mid-stream. 2 KB ≈ 500 tokens.
const int _maxToolResultChars = 2000;

String sanitizeToolResult(String text) {
  var result = text.replaceAll(_kgToxicPattern, '[redacted]');
  if (result.length > _maxToolResultChars) {
    result = '${result.substring(0, _maxToolResultChars)}\n…(truncated)';
  }
  return result;
}
