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

  // Active session — kept so we can transparently re-arm `_speech.listen()`
  // on the platform's premature `error_no_match` / `error_speech_timeout`
  // (Pixel's recognizer bails after ~1-2s of silence, well before a patient
  // tapping the mic has begun to speak).
  _SpeechSession? _session;

  // Bumped on every start / stop / cancel so a start() that's still awaiting
  // initialization or a stale-cancel can detect that a stop()/cancel() came
  // in while it was suspended, and bail before actually firing the recorder.
  // Without this, press-and-hold tiles race: pointerDown→start (suspended on
  // an await), pointerUp→stop (no-op because plugin.isListening is still
  // false), then start resumes and the recorder turns on after release.
  int _generation = 0;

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
  /// have to tap stop. [listenFor] is a hard ceiling on the *whole* session
  /// (across silent re-arms) so a stuck session can't drain the mic forever.
  /// Pre-load the platform speech plugin so the first `start()` skips the
  /// one-time initialize cost. Call once from app startup. Permission is
  /// only prompted on the first actual `start()` though — initialize itself
  /// doesn't pop the prompt on Android.
  Future<void> prewarm() => _ensureInitialized();

  Future<void> start({
    required void Function(String partial) onPartial,
    required void Function(String finalText) onFinal,
    required void Function(String message) onError,
    void Function()? onReady,
    String localeId = 'en_US',
    Duration pauseFor = const Duration(milliseconds: 1200),
    Duration listenFor = const Duration(seconds: 30),
  }) async {
    final myGen = ++_generation;
    final ready = await _ensureInitialized();
    if (myGen != _generation) return; // raced with stop()/cancel()
    if (!ready) {
      onError('Voice input is not available on this device.');
      return;
    }

    // Proactively drop any lingering recognizer state. After a few taps the
    // platform plugin can leave `isListening=true` because cancel()/stop()
    // resolves before the underlying recognizer fully releases the mic. The
    // old guard (`if (isListening) return;`) silently no-op'd here, leaving
    // the caller's UI stuck in "listening" forever waiting for callbacks
    // that no session could fire.
    _session = null;
    if (_speech.isListening) {
      try {
        await _speech.cancel();
      } catch (e) {
        debugPrint('SpeechService: stale-cancel threw: $e');
      }
      if (myGen != _generation) return; // raced
    }

    final session = _SpeechSession(
      onPartial: onPartial,
      onFinal: onFinal,
      onError: onError,
      onReady: onReady,
      localeId: localeId,
      pauseFor: pauseFor,
      deadline: DateTime.now().add(listenFor),
    );
    _session = session;
    _readyFired = false;
    try {
      await _listen();
    } catch (e) {
      // Same contract as a platform error: clear the session so the next tap
      // starts clean, and surface a friendly message so the caller's mic
      // state doesn't stay frozen.
      debugPrint('SpeechService: listen() threw: $e');
      if (_session == session) _session = null;
      onError("I couldn't start the mic — try again.");
    }
  }

  /// Stop listening and let the recognizer emit one last final result.
  /// Use after a deliberate user tap on the mic. Use [cancel] to drop the
  /// in-flight transcript instead.
  Future<void> stop() async {
    ++_generation; // invalidate any in-flight start() that's still suspended
    _session = null;
    // Don't gate on `isListening` — the press-and-hold UX races with platform
    // status callbacks, and an early `stop()` would silently no-op while
    // `start()` quietly proceeds to engage the recognizer after release.
    // Calling `_speech.stop()` when nothing is listening is a safe no-op.
    try {
      await _speech.stop();
    } catch (e) {
      debugPrint('SpeechService: stop() threw: $e');
    }
  }

  /// Drop the in-flight transcript without emitting a final result.
  Future<void> cancel() async {
    ++_generation; // invalidate any in-flight start() that's still suspended
    _session = null;
    try {
      await _speech.cancel();
    } catch (e) {
      debugPrint('SpeechService: cancel() threw: $e');
    }
  }

  Future<void> _listen() async {
    final session = _session;
    if (session == null) return;
    final remaining = session.deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      _session = null;
      return;
    }
    await _speech.listen(
      localeId: session.localeId,
      pauseFor: session.pauseFor,
      listenFor: remaining,
      onResult: (SpeechRecognitionResult result) {
        if (_session != session) return;
        if (result.finalResult) {
          _session = null;
          session.onFinal(result.recognizedWords);
        } else {
          session.onPartial(result.recognizedWords);
        }
      },
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation,
      ),
    );
  }

  Future<bool> _ensureInitialized() async {
    if (_initialized) return _available;
    _initialized = true;
    try {
      _available = await _speech.initialize(
        onError: _onPlatformError,
        onStatus: _onPlatformStatus,
      );
    } catch (e) {
      debugPrint('SpeechService: initialize threw: $e');
      _available = false;
    }
    return _available;
  }

  // Tracks whether we've already fired `onReady` for the current session.
  // The plugin can emit "listening" multiple times across silent re-arms;
  // we only want the *first* one to flip the UI.
  bool _readyFired = false;

  void _onPlatformStatus(String status) {
    debugPrint('SpeechService: status=$status');
    final session = _session;
    if (session == null) return;
    if (status == 'listening' && !_readyFired) {
      _readyFired = true;
      session.onReady?.call();
    }
  }

  void _onPlatformError(SpeechRecognitionError e) {
    debugPrint('SpeechService: error code=${e.errorMsg} permanent=${e.permanent}');
    final session = _session;
    if (session == null) return;

    // The recognizer's internal initial-silence threshold is short on Pixel
    // (~1-2s); patients tapping the mic and then thinking before speaking
    // legitimately trip these. Re-arm silently while we're still inside the
    // session's listenFor budget.
    if (!e.permanent &&
        (e.errorMsg == 'error_no_match' ||
            e.errorMsg == 'error_speech_timeout')) {
      if (DateTime.now().isBefore(session.deadline)) {
        _listen();
        return;
      }
    }

    _session = null;
    session.onError(_friendly(e.errorMsg));
  }

  /// Map raw Android `SpeechRecognizer` codes to a sentence the patient can
  /// actually understand. Only fires for *terminal* failures — transient
  /// no_match / speech_timeout cases are swallowed by the auto-rearm path.
  String _friendly(String errorCode) {
    switch (errorCode) {
      case 'error_no_match':
      case 'error_speech_timeout':
        return "I didn't catch that — tap the mic and try again.";
      case 'error_network':
      case 'error_network_timeout':
        return 'Voice input needs a connection right now. Try again in a moment.';
      case 'error_audio':
        return "I couldn't hear the microphone. Check it's not blocked and try again.";
      case 'error_busy':
        return 'The mic is busy — give it a second and try again.';
      case 'error_insufficient_permissions':
        return 'Microphone permission is off. Turn it on in Settings.';
      default:
        return "I didn't catch that — tap the mic and try again.";
    }
  }
}

class _SpeechSession {
  final void Function(String partial) onPartial;
  final void Function(String finalText) onFinal;
  final void Function(String message) onError;
  final void Function()? onReady;
  final String localeId;
  final Duration pauseFor;
  final DateTime deadline;

  _SpeechSession({
    required this.onPartial,
    required this.onFinal,
    required this.onError,
    this.onReady,
    required this.localeId,
    required this.pauseFor,
    required this.deadline,
  });
}
