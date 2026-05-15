import 'dart:convert';

import 'package:flutter/services.dart';

const _promptsDir = 'assets/prompts/';
const _toolsDir = 'assets/tools/';

final _placeholderPattern = RegExp(r'\{\{(\w+)\}\}');

class PromptLoader {
  PromptLoader._();

  static final PromptLoader instance = PromptLoader._();

  final Map<String, String> _prompts = {};
  final Map<String, Map<String, dynamic>> _tools = {};
  bool _warmedUp = false;

  bool get isReady => _warmedUp;

  Future<void> warmUp({AssetBundle? bundle}) async {
    if (_warmedUp) return;
    final assetBundle = bundle ?? rootBundle;
    // Modern API — works with the binary AssetManifest.bin that Flutter 3.10+
    // emits (AssetManifest.json is no longer generated).
    final manifest = await AssetManifest.loadFromAssetBundle(assetBundle);

    for (final key in manifest.listAssets()) {
      if (key.startsWith(_promptsDir) && key.endsWith('.md')) {
        final name = key.substring(_promptsDir.length, key.length - 3);
        _prompts[name] = await assetBundle.loadString(key);
      } else if (key.startsWith(_toolsDir) && key.endsWith('.json')) {
        final name = key.substring(_toolsDir.length, key.length - 5);
        final raw = await assetBundle.loadString(key);
        _tools[name] = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      }
    }

    if (_prompts.isEmpty) {
      throw StateError(
        'PromptLoader: no prompts found under $_promptsDir in AssetManifest. '
        'Did pubspec.yaml declare the directory?',
      );
    }
    if (_tools.isEmpty) {
      throw StateError(
        'PromptLoader: no tool schemas found under $_toolsDir in AssetManifest. '
        'Did pubspec.yaml declare the directory?',
      );
    }
    _warmedUp = true;
  }

  String prompt(String name, {Map<String, String> vars = const {}}) {
    _ensureReady();
    final template = _prompts[name];
    if (template == null) {
      throw StateError(
        'PromptLoader: unknown prompt "$name". Available: ${_prompts.keys.toList()}',
      );
    }
    return template.replaceAllMapped(_placeholderPattern, (match) {
      final key = match.group(1)!;
      final value = vars[key];
      if (value == null) {
        throw StateError(
          'PromptLoader: prompt "$name" references {{$key}} but no value '
          'was supplied. Provided keys: ${vars.keys.toList()}',
        );
      }
      return value;
    });
  }

  Map<String, dynamic> toolSchema(String name) {
    _ensureReady();
    final schema = _tools[name];
    if (schema == null) {
      throw StateError(
        'PromptLoader: unknown tool "$name". Available: ${_tools.keys.toList()}',
      );
    }
    return schema;
  }

  List<Map<String, dynamic>> allToolSchemas() {
    _ensureReady();
    return _tools.values.toList(growable: false);
  }

  /// Returns each tool schema projected to a single `description` per
  /// field, picking the lean (`verbose: false`) or teacher
  /// (`verbose: true`) text. The verbose variants live as
  /// `description_verbose` siblings in the source JSON.
  List<Map<String, dynamic>> projectedToolSchemas({bool verbose = false}) {
    _ensureReady();
    return _tools.values
        .map((schema) => _projectVerbosity(schema, verbose: verbose))
        .toList(growable: false);
  }

  Map<String, dynamic> projectedToolSchema(String name, {bool verbose = false}) {
    return _projectVerbosity(toolSchema(name), verbose: verbose);
  }

  Map<String, dynamic> _projectVerbosity(
    Map<String, dynamic> schema, {
    required bool verbose,
  }) {
    final out = <String, dynamic>{};
    schema.forEach((key, value) {
      if (key == 'description_verbose') return;
      if (key == 'description' && verbose && schema.containsKey('description_verbose')) {
        out['description'] = schema['description_verbose'];
        return;
      }
      if (value is Map) {
        out[key] = _projectVerbosityMap(
          Map<String, dynamic>.from(value),
          verbose: verbose,
        );
      } else {
        out[key] = value;
      }
    });
    return out;
  }

  Map<String, dynamic> _projectVerbosityMap(
    Map<String, dynamic> map, {
    required bool verbose,
  }) {
    final out = <String, dynamic>{};
    map.forEach((key, value) {
      if (key == 'description_verbose') return;
      if (key == 'description' && verbose && map.containsKey('description_verbose')) {
        out['description'] = map['description_verbose'];
        return;
      }
      if (value is Map) {
        out[key] = _projectVerbosityMap(
          Map<String, dynamic>.from(value),
          verbose: verbose,
        );
      } else {
        out[key] = value;
      }
    });
    return out;
  }

  void _ensureReady() {
    if (!_warmedUp) {
      throw StateError(
        'PromptLoader: warmUp() must complete before reading prompts/tools.',
      );
    }
  }
}
