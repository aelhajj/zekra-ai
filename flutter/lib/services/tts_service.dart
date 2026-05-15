import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Platform TTS wrapper. Lazy configure on first speak().
class TtsService {
  final FlutterTts _tts;
  bool _configured = false;

  /// Bound to flutter_tts's completion/error/cancel handlers so callers can
  /// `await speak(...)` and trust playback is done — raw `_tts.speak()`
  /// resolves the moment the platform queues the request, not at end of audio.
  Completer<void>? _currentUtteranceDone;

  TtsService({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  /// Returns when the synthesizer reports done/errored/cancelled. The
  /// hands-free chat loop relies on this being a true "playback finished"
  /// boundary — otherwise mic restart captures the speaker as the next turn.
  Future<void> speak(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await _ensureConfigured();
    // Yield one tick after stop() so Android's engine fully releases —
    // back-to-back stop+speak races on Pixel and the second speak() returns
    // success with zero audio. Also lets the cancel handler resolve the
    // prior completer before we install the new one.
    await _tts.stop();
    await Future<void>.delayed(Duration.zero);
    final completer = Completer<void>();
    _currentUtteranceDone = completer;
    final result = await _tts.speak(trimmed);
    debugPrint('TtsService: speak() returned $result for "${_preview(trimmed)}"');
    // result != 1 on Android = platform rejected; no callback will fire, so
    // resolve eagerly to avoid deadlocking awaiters.
    if (result != 1 && !completer.isCompleted) {
      completer.complete();
      if (identical(_currentUtteranceDone, completer)) {
        _currentUtteranceDone = null;
      }
    }
    return completer.future;
  }

  Future<void> stop() async {
    if (!_configured) return;
    await _tts.stop();
  }

  Future<void> warmUp() => _ensureConfigured();

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    _configured = true;
    _tts.setStartHandler(() => debugPrint('TtsService: start'));
    _tts.setCompletionHandler(() {
      debugPrint('TtsService: completion');
      _resolveCurrentUtterance();
    });
    _tts.setErrorHandler((message) {
      debugPrint('TtsService: error $message');
      _resolveCurrentUtterance();
    });
    _tts.setCancelHandler(() {
      debugPrint('TtsService: cancel');
      _resolveCurrentUtterance();
    });
    try {
      // Don't enable awaitSpeakCompletion: it races with our explicit
      // stop+speak per turn on Android and occasionally swallows speak().
      if (Platform.isAndroid) {
        // Force Google TTS when present — Samsung's default ships without an
        // English voice pack on some Pixels, making speak() silently produce
        // zero audio.
        final engines = _stringList(await _tts.getEngines);
        debugPrint('TtsService: engines=$engines');
        if (engines.contains('com.google.android.tts')) {
          await _tts.setEngine('com.google.android.tts');
        }
      }
      final languages = _stringList(await _tts.getLanguages);
      debugPrint('TtsService: languages=$languages');
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(0.45);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
    } catch (e) {
      debugPrint('TtsService: configure threw: $e');
    }
  }

  /// flutter_tts can fire completion + cancel back-to-back on some Android
  /// engines; guard with isCompleted to keep it idempotent.
  void _resolveCurrentUtterance() {
    final completer = _currentUtteranceDone;
    if (completer == null) return;
    _currentUtteranceDone = null;
    if (!completer.isCompleted) completer.complete();
  }

  String _preview(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 40)}…';

  List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [for (final item in raw) if (item is String) item];
  }
}
