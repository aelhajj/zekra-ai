import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Speaks Zekra's replies aloud via the platform synthesizer
/// (Android `TextToSpeech` / iOS `AVSpeechSynthesizer`).
///
/// Not Gemma — `flutter_gemma` doesn't expose audio tokens, and the platform
/// engine is free, on-device, and locale-aware. This is the baseline voice
/// path; the Chirp 3 cloned-voice flow (Phase 10 stretch) will swap in behind
/// the same `speak`/`stop` interface once allow-list access lands.
///
/// Lifecycle: lazy `_ensureConfigured()` on first `speak()` so TTS startup
/// only pays its cost when the patient turns the speaker on. Single instance
/// per chat tab.
class TtsService {
  final FlutterTts _tts;
  bool _configured = false;

  TtsService({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  /// Speak [text] using the configured voice. Cancels any in-flight
  /// utterance first so the latest reply is what the patient hears, not
  /// a backlog. No-ops on empty input.
  Future<void> speak(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await _ensureConfigured();
    await _tts.stop();
    final result = await _tts.speak(trimmed);
    debugPrint('TtsService: speak() returned $result for "${_preview(trimmed)}"');
  }

  /// Cancel the current utterance. Call from UI when the patient toggles
  /// the speaker off mid-sentence or the screen is disposed.
  Future<void> stop() async {
    if (!_configured) return;
    await _tts.stop();
  }

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    _configured = true;
    _tts.setStartHandler(() => debugPrint('TtsService: start'));
    _tts.setCompletionHandler(() => debugPrint('TtsService: completion'));
    _tts.setErrorHandler((message) => debugPrint('TtsService: error $message'));
    _tts.setCancelHandler(() => debugPrint('TtsService: cancel'));
    try {
      // Order matters on Android: awaitSpeakCompletion before language/rate
      // so the engine init future the plugin awaits internally is bound to
      // the configured voice, not the default one.
      await _tts.awaitSpeakCompletion(true);
      if (Platform.isAndroid) {
        // Force Google TTS when present — Samsung's default ships without an
        // English voice pack on some Pixels, which makes speak() silently
        // succeed with zero audio.
        final engines = (await _tts.getEngines) as List?;
        debugPrint('TtsService: engines=$engines');
        if (engines != null && engines.contains('com.google.android.tts')) {
          await _tts.setEngine('com.google.android.tts');
        }
      }
      final languages = (await _tts.getLanguages) as List?;
      debugPrint('TtsService: languages=$languages');
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(0.45);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
    } catch (e) {
      debugPrint('TtsService: configure threw: $e');
    }
  }

  String _preview(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 40)}…';
}
