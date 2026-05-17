import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Push-to-talk STT wrapper over the platform recognizer. Lazy initialize
/// so the mic permission prompt only fires on the first user tap.
class SpeechService {
  final SpeechToText _speech;
  bool _initialized = false;
  bool _available = false;

  // Re-armed on Pixel's premature `error_no_match` / `error_speech_timeout`
  // (recognizer bails after ~1-2s of silence).
  _SpeechSession? _session;

  // Bumped on every start/stop/cancel so a start() suspended on an await can
  // detect that stop()/cancel() ran while suspended and bail. Without this,
  // press-and-hold tiles race: pointerDown→start awaits, pointerUp→stop
  // no-ops (isListening still false), then start resumes after release.
  int _generation = 0;

  static const _maxRearms = 4;
  int _rearmCount = 0;

  SpeechService({SpeechToText? speech}) : _speech = speech ?? SpeechToText();

  bool get isListening => _speech.isListening;
  bool get isAvailable => _available;

  /// Pre-load the platform plugin so the first `start()` skips the one-time
  /// initialize cost. Permission is only prompted on the first real `start()`.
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
    _rearmCount = 0;
    final ready = await _ensureInitialized();
    if (myGen != _generation) return; // raced with stop()/cancel()
    if (!ready) {
      onError('Voice input is not available on this device.');
      return;
    }

    // Drop any lingering recognizer state — cancel()/stop() can resolve
    // before the underlying recognizer releases the mic.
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
      debugPrint('SpeechService: listen() threw: $e');
      if (_session == session) _session = null;
      onError("I couldn't start the mic — try again.");
    }
  }

  /// Stops and lets the recognizer emit one last final result. Use [cancel]
  /// to drop the in-flight transcript instead.
  Future<void> stop() async {
    ++_generation;
    _session = null;
    // Don't gate on `isListening` — press-and-hold UX races with platform
    // status callbacks; an early stop() would no-op while start() proceeds.
    try {
      await _speech.stop();
    } catch (e) {
      debugPrint('SpeechService: stop() threw: $e');
    }
  }

  Future<void> cancel() async {
    ++_generation;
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

  // Plugin can emit "listening" multiple times across silent re-arms; only
  // the first should flip the UI.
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

    // Pixel's initial-silence threshold is ~1-2s; patients pausing before
    // speaking trip these. Re-arm silently within the listenFor budget.
    if (!e.permanent &&
        (e.errorMsg == 'error_no_match' ||
            e.errorMsg == 'error_speech_timeout')) {
      if (DateTime.now().isBefore(session.deadline) &&
          _rearmCount < _maxRearms) {
        _rearmCount += 1;
        unawaited(_listen().catchError(
          (Object err) => debugPrint('Zekra: re-arm failed: $err'),
        ));
        return;
      }
    }

    _session = null;
    session.onError(_friendly(e.errorMsg));
  }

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
