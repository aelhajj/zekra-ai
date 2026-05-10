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
    // Stop any ongoing utterance and yield one event-loop tick so Android's
    // engine fully releases before we hand it the next utterance. Without
    // the yield, back-to-back stop+speak races on Pixel and the second
    // speak() returns success but produces no audio.
    await _tts.stop();
    await Future<void>.delayed(Duration.zero);
    final result = await _tts.speak(trimmed);
    debugPrint('TtsService: speak() returned $result for "${_preview(trimmed)}"');
  }

  /// Cancel the current utterance. Call from UI when the patient toggles
  /// the speaker off mid-sentence or the screen is disposed.
  Future<void> stop() async {
    if (!_configured) return;
    await _tts.stop();
  }

  /// Pre-load the platform engine so the first user-visible speak() doesn't
  /// pay the ~500-1000ms cold cost. Safe to call at any time; no-op after
  /// the first invocation. Called when the patient toggles the speaker on
  /// so the next reply reads aloud immediately.
  Future<void> warmUp() => _ensureConfigured();

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    _configured = true;
    _tts.setStartHandler(() => debugPrint('TtsService: start'));
    _tts.setCompletionHandler(() => debugPrint('TtsService: completion'));
    _tts.setErrorHandler((message) => debugPrint('TtsService: error $message'));
    _tts.setCancelHandler(() => debugPrint('TtsService: cancel'));
    try {
      // Don't enable awaitSpeakCompletion: we explicitly stop+speak per turn
      // to interrupt the previous utterance, and awaitSpeakCompletion + an
      // explicit stop() race on Android's TTS, occasionally swallowing the
      // next speak(). Fire-and-forget speak() is the right model when we own
      // cancellation upstream.
      if (Platform.isAndroid) {
        // Force Google TTS when present — Samsung's default ships without an
        // English voice pack on some Pixels, which makes speak() silently
        // succeed with zero audio.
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

  String _preview(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 40)}…';

  /// `flutter_tts` returns `dynamic` from its platform-channel calls; coerce
  /// to a string list defensively so a platform that returns `null` or a
  /// surprise type doesn't crash the warm-up path.
  List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [for (final item in raw) if (item is String) item];
  }
}
