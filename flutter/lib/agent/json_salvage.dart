import 'dart:convert';

final _jsonBlockRe = RegExp(r'```(?:json)?\s*([\s\S]*?)```');
final _jsonBlockOpenRe = RegExp(r'```(?:json)?\s*([\s\S]*)');

/// Parse JSON from raw LLM output, handling markdown fences and truncation.
///
/// Handles: clean JSON, fenced blocks, unclosed fences, truncated JSON
/// (missing closing braces/brackets).
///
/// Throws [FormatException] if no valid JSON can be extracted.
Map<String, dynamic> salvageJson(String raw) {
  raw = raw.trim();
  if (raw.isEmpty) throw const FormatException('Empty response');

  // Try direct parse first
  try {
    final result = jsonDecode(raw);
    if (result is Map<String, dynamic>) return result;
  } on FormatException {
    // Fall through to salvage
  }

  return _salvage(raw);
}

Map<String, dynamic> _salvage(String raw) {
  // Closed fence
  final closedMatch = _jsonBlockRe.firstMatch(raw);
  if (closedMatch != null) {
    final result = jsonDecode(closedMatch.group(1)!.trim());
    if (result is Map<String, dynamic>) return result;
  }

  // Open fence (truncated)
  String? fragment;
  final openMatch = _jsonBlockOpenRe.firstMatch(raw);
  if (openMatch != null) {
    fragment = openMatch.group(1)!.trim();
  }

  // No fence — find first {
  if (fragment == null) {
    final idx = raw.indexOf('{');
    if (idx != -1) fragment = raw.substring(idx);
  }

  // Try repairing truncated JSON
  if (fragment != null) {
    for (final suffix in ['', ']}', '}', ']}']) {
      try {
        final result = jsonDecode(fragment + suffix);
        if (result is Map<String, dynamic>) return result;
      } on FormatException {
        continue;
      }
    }
  }

  throw FormatException('Cannot salvage JSON from: ${raw.substring(0, raw.length.clamp(0, 200))}');
}
