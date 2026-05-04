import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Push-to-talk speech-to-text wrapper.
///
/// Uses the platform recognizer (Android `SpeechRecognizer` / iOS `Speech`)
/// via the `speech_to_text` plugin. Not Gemma — `flutter_gemma` doesn't
/// expose Gemma's audio tokens, and platform STT is faster, locale-aware,
/// and battery-friendly. We only need a voice path *into* the existing
/// text-in / text-out chat pipeline; voice output is a separate Phase 10.
///
/// Lifecycle: lazy `initialize()` on first `start()` so the mic permission
/// prompt fires only when the patient actually taps the mic, not at app
/// boot. Single instance per chat tab; reusing across taps avoids paying
/// the recognizer warm-up cost more than once.
class SpeechService {
  final SpeechToText _speech;
  bool _initialized = false;
  bool _available = false;

  SpeechService({SpeechToText? speech}) : _speech = speech ?? SpeechToText();

  /// True when the recognizer is currently capturing audio. Mirrors
  /// `SpeechToText.isListening` so callers don't import the plugin type.
  bool get isListening => _speech.isListening;

  /// True when the platform recognizer is installed and the user has
  /// granted mic permission. Set during the first `_ensureInitialized()`.
  bool get isAvailable => _available;

  /// Begin push-to-talk capture.
  ///
  /// [onPartial] fires on every interim recognition update — wire it to a
  /// live transcript in the input field. [onFinal] fires once on stop with
  /// the final text. [onError] is invoked when the recognizer errors out
  /// (no permission, no network for cloud-backed locales, etc.); listening
  /// is already cancelled by the time it fires.
  ///
  /// [pauseFor] auto-stops after that much silence so the patient doesn't
  /// have to tap stop. [listenFor] is a hard ceiling so a stuck session
  /// can't drain the mic forever.
  Future<void> start({
    required void Function(String partial) onPartial,
    required void Function(String finalText) onFinal,
    required void Function(String message) onError,
    String localeId = 'en_US',
    Duration pauseFor = const Duration(seconds: 2),
    Duration listenFor = const Duration(seconds: 30),
  }) async {
    final ready = await _ensureInitialized(onError: onError);
    if (!ready) return;
    if (_speech.isListening) return;

    await _speech.listen(
      localeId: localeId,
      pauseFor: pauseFor,
      listenFor: listenFor,
      onResult: (SpeechRecognitionResult result) {
        if (result.finalResult) {
          onFinal(result.recognizedWords);
        } else {
          onPartial(result.recognizedWords);
        }
      },
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation,
      ),
    );
  }

  /// Stop listening and let the recognizer emit one last final result.
  /// Use after a deliberate user tap on the mic. Use [cancel] to drop the
  /// in-flight transcript instead.
  Future<void> stop() async {
    if (!_speech.isListening) return;
    await _speech.stop();
  }

  /// Drop the in-flight transcript without emitting a final result.
  Future<void> cancel() async {
    if (!_speech.isListening) return;
    await _speech.cancel();
  }

  Future<bool> _ensureInitialized({
    required void Function(String message) onError,
  }) async {
    if (_initialized) return _available;
    _initialized = true;
    try {
      _available = await _speech.initialize(
        onError: (SpeechRecognitionError e) {
          onError(e.errorMsg);
        },
        onStatus: (status) {
          debugPrint('SpeechService: status=$status');
        },
      );
    } catch (e) {
      debugPrint('SpeechService: initialize threw: $e');
      _available = false;
    }
    if (!_available) {
      onError('Voice input is not available on this device.');
    }
    return _available;
  }
}
