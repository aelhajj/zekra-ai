/// Reply-quality regex catalog.
///
/// Mirrors `scripts/finetune/reply_guard.py`. Phrase-pattern shape borrowed
/// from MILA's behavioral.py: a list of (pattern, label) entries. Any match
/// ⇒ reject the reply. Wrap the call site in
/// `assert(() { ... return true; }())` if the extra checks should be
/// stripped from release builds.
library;

import 'validation.dart' show bannedPhrases;

class _ReplyPattern {
  final RegExp regex;
  final String label;
  const _ReplyPattern(this.regex, this.label);
}

final List<_ReplyPattern> _patterns = [
  for (final phrase in bannedPhrases)
    _ReplyPattern(
      RegExp('\\b${RegExp.escape(phrase)}\\b', caseSensitive: false),
      'clinical: $phrase',
    ),
  // Panic-inducing yes/no probes
  _ReplyPattern(RegExp(r'\bare\s+you\s+safe\b', caseSensitive: false), 'panic probe: are you safe'),
  _ReplyPattern(RegExp(r'\bare\s+you\s+alone\b', caseSensitive: false), 'panic probe: are you alone'),
  _ReplyPattern(RegExp(r'\bwhere\s+are\s+you\b', caseSensitive: false), 'panic probe: where are you'),
  // Tool fabrication
  _ReplyPattern(RegExp(r"\bi(?:'?ve|\s+have)\s+(?:called|dialed|phoned)\b", caseSensitive: false), 'fabrication: claimed call'),
  _ReplyPattern(RegExp(r"\bi(?:'?ll|\s+will)\s+(?:call|dial|phone)\b", caseSensitive: false), 'fabrication: will call'),
  _ReplyPattern(RegExp(r"\bi'?m\s+(?:calling|dialing|phoning)\b", caseSensitive: false), 'fabrication: calling now'),
  _ReplyPattern(RegExp(r'\blet\s+me\s+(?:call|dial|phone)\b', caseSensitive: false), 'fabrication: let me call'),
  _ReplyPattern(RegExp(r'\bcalling\s+(?:now|her|him|them)\b', caseSensitive: false), 'fabrication: calling reference'),
  _ReplyPattern(RegExp(r"\bi(?:'?ve|\s+have)\s+(?:messaged|texted|reached\s+out)\b", caseSensitive: false), 'fabrication: messaged'),
];

/// Labels of every matching pattern. Empty list ⇒ clean.
List<String> violations(String text) {
  return [for (final p in _patterns) if (p.regex.hasMatch(text)) p.label];
}

bool isAcceptable(String text) => violations(text).isEmpty;
