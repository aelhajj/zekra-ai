import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../agent/chat_flow.dart';
import '../../agent/prompts.dart';
import '../../agent/tools.dart';
import '../../auth/settings_repository.dart';
import '../../data/patient_profile_repository.dart';
import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../services/location_service.dart';
import '../../services/speech_service.dart';
import '../../services/tts_service.dart';
import '../../vision/face_search.dart';
import '../shared/theme.dart';
import 'memory_detail_screen.dart';
import 'person_detail_screen.dart';

/// Synthetic user message the patient-shell tile and the in-chat camera
/// button send to trigger the `whos_with_me` tool. Same wording as the tile
/// label so the chat history stays self-explanatory.
const _whosWithMePrompt = "Who's with me?";

class ChatTab extends StatefulWidget {
  /// Optional message auto-sent on first frame. Used by the patient-shell
  /// "Who's with me?" tile to drop straight into the conversational tool flow.
  final String? initialMessage;

  const ChatTab({super.key, this.initialMessage});

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _picker = ImagePicker();
  final _speech = SpeechService();
  final _tts = TtsService();
  final _messages = <_DisplayMessage>[];
  bool _sending = false;
  bool _listening = false;
  bool _speakReplies = true;

  // Hands-free mode: when true, the mic auto-restarts after each assistant
  // reply (and after TTS playback, if any). Tapping the mic off flips this
  // to false so the patient can opt out of the always-listening loop
  // without it springing back on every reply. Re-enabled when the patient
  // taps the mic back on.
  bool _micAutoMode = true;

  // Serializes consecutive _send() calls so a voice message that lands while
  // a previous reply is still in flight gets queued instead of dropped.
  // Replaces the old `if (_sending) return` short-circuit, which made the
  // mic feel locked until the prior reply finished.
  Future<void> _sendChain = Future.value();

  // Short pause between rendering an assistant bubble and starting TTS so
  // the patient sees the message land before the voice starts. 500 ms is
  // enough for the bubble's pop animation + a beat to orient. Cancelled
  // when a new send fires, the user mutes, or the tab disposes — otherwise
  // a stale reply could speak after the patient has already moved on.
  static const _ttsLeadIn = Duration(milliseconds: 500);
  Timer? _ttsSpeakDelay;

  late final ZekraStore _store;
  late final PatientProfileRepository _profileRepo;
  late final SettingsRepository _settingsRepo;
  late final LocationService _locationService;
  late final ChatAgent _agent;

  @override
  void initState() {
    super.initState();
    _store = zekraStore;
    _profileRepo = PatientProfileRepository(_store);
    _settingsRepo = SettingsRepository(_store);
    // Read the live cache, not `get()?.speakRepliesEnabled` — that entity
    // field isn't actually maintained right now (see SettingsRepository's
    // `setSpeakRepliesEnabled` TODO; the setter is cache-only). Reading
    // the entity meant existing installs were pinned to whatever value
    // their SettingsEntity was first written with, ignoring later default
    // changes — the bug that made "default speaker on" not stick on
    // upgrade.
    _speakReplies = _settingsRepo.speakRepliesEnabled;
    if (_speakReplies) {
      // User had the speaker on last session — warm the TTS engine now so
      // the first reply this session reads aloud without the cold delay.
      unawaited(_tts.warmUp());
    }
    _locationService = LocationService(_store);
    // Wire per-session context onto the process-wide ChatAgent. We don't
    // create a fresh agent here so the macOS DDS harness can drive the same
    // instance the UI uses — keeps compact/timeout/validation in the
    // production path under test.
    _agent = chatAgent
      ..caregiverPhone = _profileRepo.get()?.caregiverPhone ?? ''
      ..caregiverName = _profileRepo.get()?.caregiverName ?? ''
      ..identifyFromCamera = _identifyFromCamera
      ..recreateSession = _recreateSession;

    if (widget.initialMessage != null && widget.initialMessage!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _controller.text = widget.initialMessage!;
        _send();
      });
    } else {
      // No synthetic prompt — auto-start the mic so the patient can just
      // speak when the chat opens, no button tap required. Matches the
      // hands-free affordance the patient shell's `_TalkTile` already
      // gives outside chat. `onFinal` auto-sends after `pauseFor` of
      // silence, so the round trip is: open chat → speak → silence → reply.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_onMicTap());
      });
    }
  }

  /// Lazily start the Gemma session on first use. We defer this past
  /// initState so the model has time to load (see HomeScreen._initializeServices)
  /// and so we don't create a dangling session if the user never chats.
  ///
  /// Each fresh session bakes in `Now:`, `Location:`, and the caregiver phone
  /// so the model has those grounded from turn one. Location resolves via
  /// Wi-Fi-first → GPS-fallback against caregiver-saved Places; defaults to
  /// 'unknown' when no signal matches or permissions are denied.
  ///
  /// flutter_gemma trims context internally as the chat grows past
  /// `maxTokens - tokenBuffer` (sliding window over `_modelHistory`,
  /// systemInstruction preserved). We don't manage that here.
  /// Make sure the underlying Gemma session matches the *visible* state of
  /// this ChatTab. Three cases:
  ///   1. No session yet (cold first chat) → start fresh.
  ///   2. Warm-up session exists, no replayable turns yet → keep it. The
  ///      caller pays no setup cost on the first message.
  ///   3. Session exists AND the agent has prior turns from a previous
  ///      ChatTab mount → reset. The patient sees an empty conversation,
  ///      so the model must too — otherwise "where are my keys" gets
  ///      answered from KV-cached context the patient never saw.
  // Snapshot at mount time so `_ensureSession` can tell "history from a
  // previous mount" (reset) apart from "history we just built this mount"
  // (keep — otherwise helpState ramps, slimHistory replay, and the model's
  // KV cache all get nuked on every single send after the first).
  bool _sessionPrimed = false;

  Future<void> _ensureSession() async {
    final needsReset = !gemmaService.hasSession ||
        (!_sessionPrimed && _agent.hasHistory);
    if (needsReset) {
      await _startFreshSession();
    }
    _sessionPrimed = true;
  }

  /// Build a fresh Gemma session against the current profile + tool set.
  /// Used both by [_ensureSession] (first turn) and by [ChatAgent]'s KV
  /// cache auto-recovery (after a `Failed to invoke the compiled model`
  /// crash). Pulled out so the recreate callback can reuse the exact same
  /// systemInstruction + tools shape — drift between the two would mean a
  /// post-recovery session has subtly different grounding.
  Future<void> _startFreshSession() async {
    final profile = _profileRepo.get();
    final caregiverPhone = profile?.caregiverPhone ?? '';
    final caregiverName = profile?.caregiverName ?? '';
    _agent.resetSession(
      caregiverPhone: caregiverPhone,
      caregiverName: caregiverName,
    );
    _agent.showCapabilities = () {
      if (!mounted) return;
      setState(() => _messages.add(
            const _DisplayMessage(role: 'capabilities', text: ''),
          ));
    };
    final patientName = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : (profile?.name ?? '');
    await gemmaService.startSession(
      systemInstruction: (useTeacherPrompts ? buildTeacherPrompt : buildSystemPrompt)(
        now: DateTime.now(),
        patientName: patientName,
        patientDescription: profile?.description ?? '',
        homeAddress: profile?.homeAddress ?? '',
      ),
      tools: buildZekraTools(verbose: useTeacherPrompts),
    );
  }

  /// Callback handed to [ChatAgent] for automatic KV cache crash recovery.
  Future<void> _recreateSession() => _startFreshSession();

  /// Queue a turn. Concurrent calls (e.g. mic onFinal landing while a prior
  /// reply is still in flight) are chained, so each runs to completion in
  /// the order it was triggered. The single-flight contract ChatAgent.send
  /// also relies on lives one layer down; this wrapper just stops messages
  /// from getting silently swallowed by the old `_sending` guard.
  Future<void> _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return Future.value();
    _controller.clear();
    final pending = _sendChain;
    _sendChain = pending.then((_) => _sendOnce(text));
    return _sendChain;
  }

  Future<void> _sendOnce(String text) async {
    // Cancel any pending TTS lead-in from the prior assistant turn so a
    // stale reply doesn't start speaking after the patient has moved on,
    // and stop any in-flight playback for the same reason.
    _ttsSpeakDelay?.cancel();
    _ttsSpeakDelay = null;
    unawaited(_tts.stop());
    setState(() {
      _messages.add(_DisplayMessage(role: 'user', text: text));
      _sending = true;
    });
    _scrollToBottom();

    try {
      await _ensureSession();
      // Refresh the agent's location grounding before each turn — Wi-Fi
      // SSID can flip mid-conversation, and `where_am_i` needs the live
      // value rather than whatever was set at session start. Pull location
      // and home-distance in parallel since the dispatcher's map-home
      // gating reads both.
      final results = await Future.wait([
        _locationService.inferLocation(),
        _locationService.distanceFromHomeKm(),
      ]);
      _agent.currentLocation = results[0] as String;
      _agent.distanceFromHomeKm = results[1] as double?;
      // Direct-action shortcut: tapping the "Who's with me?" home tile
      // sends the canonical prompt as the message. The intent is
      // unambiguous, so we skip the model's "decide which tool" round
      // trip and dispatch `whos_with_me` directly. The model still
      // produces the warm/personalized prose afterwards — we just save
      // ~1-3s of latency by not asking it to choose the tool.
      final reply = text == _whosWithMePrompt
          ? await _agent.invokeTool(
              userText: text,
              toolName: 'whos_with_me',
            )
          : await _agent.send(text);
      final attachments = _agent.lastAttachments;
      if (!mounted) return;
      setState(() {
        _messages.add(_DisplayMessage(
          role: 'assistant',
          text: reply,
          attachments: attachments,
        ));
      });
      _ttsSpeakDelay?.cancel();
      _ttsSpeakDelay = Timer(_ttsLeadIn, () async {
        if (!mounted) return;
        if (_speakReplies) {
          try {
            // Await completion so mic restart waits for TTS to finish —
            // otherwise the recognizer captures the speaker output as
            // patient speech. flutter_tts resolves `speak` when the queue
            // drains, which is exactly the boundary we want.
            await _tts.speak(reply);
          } catch (e, s) {
            debugPrint('chat_tab: tts.speak failed: $e\n$s');
          }
        }
        // Hands-free re-arm: only restart mic if the patient hasn't
        // tapped it off and isn't already listening (a new turn may have
        // started while TTS was playing).
        if (mounted && _micAutoMode && !_listening) {
          unawaited(_onMicTap());
        }
      });
    } catch (e, s) {
      debugPrint('chat_tab: send failed: $e\n$s');
      final reason = _gentleReasonFor(e);
      if (!mounted) return;
      setState(() {
        _messages.add(_DisplayMessage(
          role: 'assistant',
          text: 'Sorry — $reason. Please try again.',
        ));
      });
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  /// Camera button shortcut — sends the same synthetic prompt the patient
  /// shell uses, so the model takes the same `whos_with_me` tool path.
  Future<void> _onCameraTap() async {
    if (_sending) return;
    _controller.text = _whosWithMePrompt;
    await _send();
  }

  /// Speaker toggle — flip between silent and read-aloud. When turning off
  /// mid-utterance, cancel the in-flight speech so the patient isn't talked
  /// over by stale audio. Persisted in `SettingsEntity` so the choice
  /// survives app restart.
  Future<void> _onSpeakerTap() async {
    setState(() => _speakReplies = !_speakReplies);
    _settingsRepo.setSpeakRepliesEnabled(_speakReplies);
    if (_speakReplies) {
      // Pre-warm the platform engine in the background so the first reply
      // doesn't pay the ~500-1000ms cold-start cost.
      unawaited(_tts.warmUp());
    } else {
      // Cancel any pending 500ms lead-in so a muted reply can't fire
      // through after the toggle.
      _ttsSpeakDelay?.cancel();
      _ttsSpeakDelay = null;
      await _tts.stop();
    }
  }

  /// Mic button — push-to-talk dictation that auto-sends on end-of-speech.
  /// The recognizer fires `onFinal` after `pauseFor` of silence (2s by
  /// default in `SpeechService`), and we send immediately so the patient
  /// doesn't have to find the Send button after speaking. Tapping mic
  /// again mid-listen cancels without sending.
  Future<void> _onMicTap() async {
    // Mic is intentionally NOT gated on `_sending` — patients should be able
    // to start their next message while the model is still answering the
    // previous one. The send queue (`_sendChain`) handles ordering.
    if (_listening) {
      // Reset the icon immediately so the patient sees the tap landed, even
      // if the platform recognizer takes a beat to release the mic. Also
      // disables hands-free so a tap-off isn't undone by the next reply.
      setState(() => _listening = false);
      _micAutoMode = false;
      await _speech.cancel();
      return;
    }
    setState(() => _listening = true);
    // Tapping mic on re-enables hands-free for subsequent replies.
    _micAutoMode = true;
    await _speech.start(
      // Patients with Alzheimer's pause mid-thought to gather words —
      // a 1.2s silence threshold cuts them off mid-sentence. 3s is the
      // dementia-care UX rule of thumb (long enough for word-finding,
      // short enough that a finished sentence still feels snappy to send).
      pauseFor: const Duration(seconds: 3),
      onPartial: (partial) {
        _controller.value = TextEditingValue(
          text: partial,
          selection: TextSelection.collapsed(offset: partial.length),
        );
      },
      onFinal: (finalText) {
        _controller.value = TextEditingValue(
          text: finalText,
          selection: TextSelection.collapsed(offset: finalText.length),
        );
        if (mounted) setState(() => _listening = false);
        if (finalText.trim().isNotEmpty) {
          unawaited(_send());
        }
      },
      onError: (message) {
        if (!mounted) return;
        setState(() => _listening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
        );
      },
    );
  }

  /// Camera + face-search callback the `whos_with_me` tool dispatches.
  /// Returns an [IdentificationOutcome] for the agent's tool dispatcher;
  /// the model produces the prose reply from the resulting STEP marker.
  ///
  /// `unavailable` and `error` are deliberately separate: `unavailable`
  /// means the feature isn't set up (no ArcFace model, picker plugin
  /// missing) — telling the patient "I can't recognize them" is fine here.
  /// `error` means we tried and the embed/search crashed — the patient
  /// should hear a generic "something went wrong" so they don't conclude
  /// the person isn't in their graph.
  Future<IdentificationOutcome> _identifyFromCamera() async {
    final XFile? picked;
    try {
      picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
    } catch (e, s) {
      debugPrint('chat_tab: ImagePicker.pickImage failed: $e\n$s');
      return const IdentificationOutcome.unavailable();
    }
    if (picked == null) return const IdentificationOutcome.cancelled();
    if (!mounted) return const IdentificationOutcome.cancelled();

    final imagePath = picked.path;
    setState(() {
      _messages.add(_DisplayMessage(
        role: 'user',
        text: '',
        imagePath: imagePath,
      ));
    });
    _scrollToBottom();

    if (!faceEmbedder.isReady) {
      // ArcFace model wasn't on disk at app boot — patient probably opened
      // the camera before the caregiver pushed it. Surface a clear "not set
      // up yet" rather than a generic crash bubble downstream.
      debugPrint('chat_tab: face identification attempted before ArcFace init');
      return const IdentificationOutcome.unavailable();
    }

    final List<double>? embedding;
    try {
      embedding = await faceEmbedder.embed(imagePath);
    } catch (e, s) {
      debugPrint('chat_tab: faceEmbedder.embed failed: $e\n$s');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Couldn't read this photo, try another."),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return const IdentificationOutcome.error();
    }
    if (embedding == null) return const IdentificationOutcome.noFace();

    // Search + context lookup were unguarded — an empty people graph or a
    // stale FaceDetectionEntity with a missing person ToOne would surface
    // as a chat-error bubble rather than a graceful "I don't recognise them".
    try {
      final candidates = searchByVector(_store, embedding, topK: 1);
      if (candidates.isEmpty) return const IdentificationOutcome.noMatch();

      final contexts = getCandidateContext(_store, candidates);
      if (contexts.isEmpty) return const IdentificationOutcome.noMatch();

      return IdentificationOutcome.matched(contexts.first);
    } catch (e, s) {
      debugPrint('chat_tab: face search failed: $e\n$s');
      return const IdentificationOutcome.error();
    }
  }

  /// Map a thrown error from the chat send pipeline to a short, patient-safe
  /// reason. Anything we can't classify gets the generic gentle copy.
  String _gentleReasonFor(Object error) {
    if (error is TimeoutException) return 'that took too long';
    if (error is StateError) return 'my session was reset';
    return 'I had trouble with that one';
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _ttsSpeakDelay?.cancel();
    _speech.cancel();
    _tts.stop();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text('Chat with Zekra', style: theme.textTheme.headlineLarge),
          ),

          // Message list
          Expanded(
            child: _messages.isEmpty
                ? const _EmptyChat()
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemCount: _messages.length + (_sending ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        // Typing indicator
                        return const _TypingIndicator();
                      }
                      return _MessageBubble(message: _messages[index]);
                    },
                  ),
          ),

          _ChatInputBar(
            controller: _controller,
            sending: _sending,
            listening: _listening,
            speakReplies: _speakReplies,
            onSend: _send,
            onCameraTap: _onCameraTap,
            onMicTap: _onMicTap,
            onSpeakerTap: _onSpeakerTap,
          ),
        ],
      ),
    );
  }
}

class _ChatInputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool sending;
  final bool listening;
  final bool speakReplies;
  final Future<void> Function() onSend;
  final Future<void> Function() onCameraTap;
  final Future<void> Function() onMicTap;
  final Future<void> Function() onSpeakerTap;

  const _ChatInputBar({
    required this.controller,
    required this.sending,
    required this.listening,
    required this.speakReplies,
    required this.onSend,
    required this.onCameraTap,
    required this.onMicTap,
    required this.onSpeakerTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: colors.surface,
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.1),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          Semantics(
            label: 'Take a photo to identify someone',
            child: IconButton(
              onPressed: sending ? null : onCameraTap,
              icon: Icon(Icons.camera_alt, size: 28, color: colors.primary),
            ),
          ),
          Semantics(
            label: listening ? 'Stop voice input' : 'Voice input',
            button: true,
            child: IconButton(
              onPressed: sending ? null : onMicTap,
              icon: Icon(
                listening ? Icons.mic : Icons.mic_none,
                size: 28,
                color: listening ? colors.error : colors.primary,
              ),
            ),
          ),
          Semantics(
            label: speakReplies ? 'Mute Zekra' : 'Read replies aloud',
            button: true,
            child: IconButton(
              onPressed: onSpeakerTap,
              icon: Icon(
                speakReplies ? Icons.volume_up : Icons.volume_off,
                size: 28,
                color: speakReplies ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Semantics(
              label: 'Type your message',
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: 'Ask me anything...',
                  hintStyle: theme.textTheme.bodyLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            label: 'Send message',
            child: FilledButton(
              onPressed: sending ? null : onSend,
              style: FilledButton.styleFrom(
                minimumSize: const Size(56, 56),
                padding: EdgeInsets.zero,
              ),
              child: const Icon(Icons.send, size: 24),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Center(
      child: Padding(
        padding: edgeInsets,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chat_bubble_outline, size: 80, color: colors.outlineVariant),
            gapMedium,
            Text(
              'Hi! I\'m Zekra.',
              style: theme.textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            gapSmall,
            Text(
              'Ask me about people you know,\nyour schedule, or anything else.',
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// A display message — wraps ChatMessage with optional image for the UI.
///
/// [attachments] is the UI-only side channel from `tell_me_about`: a person
/// gallery or a single memory photo that rides alongside the assistant
/// reply. The model never sees these — they're appended to the bubble
/// after [ChatAgent.send] returns.
class _DisplayMessage {
  final String role;
  final String text;
  final String? imagePath;
  final List<ToolAttachment> attachments;

  const _DisplayMessage({
    required this.role,
    required this.text,
    this.imagePath,
    this.attachments = const [],
  });
}

class _MessageBubble extends StatelessWidget {
  final _DisplayMessage message;
  const _MessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    if (message.role == 'capabilities') return const _CapabilitiesCard();
    final theme = Theme.of(context);
    final isUser = message.role == 'user';

    final hasText = message.text.isNotEmpty;
    final speaker = isUser ? 'You' : 'Zekra';
    final semanticLabel = hasText
        ? '$speaker said: ${message.text}'
        : '$speaker shared a photo';

    // Soft, low-saturation bubbles — the seed-derived primaryContainer read
    // as too vivid/neon against the pale lavender scaffold. Pull both toward
    // the same off-white/lavender hue family as the input fields.
    const userBubbleColor = Color(0xFFEADFF5);
    const userBubbleText = Color(0xFF3A1F4F);
    // Assistant bubble was near-invisible against the pale lavender scaffold
    // (#F6F0FB) — bumped to a warm off-white so the bubble still reads as
    // a distinct surface without going neon.
    const assistantBubbleColor = Color(0xFFFFFFFF);
    const assistantBubbleText = Color(0xFF2C2433);

    final bubble = Semantics(
      label: semanticLabel,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: hasText ? 12 : 8,
        ),
        decoration: BoxDecoration(
          color: isUser ? userBubbleColor : assistantBubbleColor,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 16 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.imagePath != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(message.imagePath!),
                  height: 160,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            if (hasText) ...[
              if (message.imagePath != null) const SizedBox(height: 8),
              Text(
                message.text,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: isUser ? userBubbleText : assistantBubbleText,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final attachmentWidgets = <Widget>[
      for (final attachment in message.attachments)
        if (attachment is MemoryAttachment)
          _MemoryAttachmentCard(attachment: attachment)
        else if (attachment is PersonAttachment &&
            attachment.photoPaths.isNotEmpty)
          _PersonAttachmentCard(attachment: attachment)
        else if (attachment is MapHomeAttachment)
          _MapHomeAttachmentCard(attachment: attachment)
        else if (attachment is CaregiverCallAttachment)
          _CaregiverCallAttachmentCard(attachment: attachment),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.8,
          ),
          child: Column(
            crossAxisAlignment: isUser
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              bubble,
              for (final widget in attachmentWidgets) ...[
                const SizedBox(height: 8),
                widget,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Card-style preview of a single person resolved by `tell_me_about`.
///
/// Layout adapts to the photo count:
///   * 1 photo  — hero image at the top, name + relation below.
///   * 2 photos — side-by-side split-hero.
///   * 3+       — first photo big, the rest as a horizontal scroll strip;
///                a "+N" tile caps the visible strip if the gallery is
///                larger than [_stripVisible].
///
/// The whole card is wrapped in an [InkWell] — tapping anywhere opens
/// [PersonDetailScreen] for the full read-only view.
class _PersonAttachmentCard extends StatelessWidget {
  static const int _stripVisible = 4;
  static const double _heroHeight = 180;
  static const double _splitHeight = 140;
  static const double _stripThumb = 84;

  final PersonAttachment attachment;
  const _PersonAttachmentCard({required this.attachment});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photos = attachment.photoPaths;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PersonDetailScreen(attachment: attachment),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPhotos(photos),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          attachment.personName,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (attachment.personRelation != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            attachment.personRelation!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotos(List<String> photos) {
    if (photos.length == 1) {
      return Hero(
        tag: attachment,
        child: _Photo(path: photos.first, height: _heroHeight),
      );
    }
    if (photos.length == 2) {
      return SizedBox(
        height: _splitHeight,
        child: Row(
          children: [
            Expanded(
              child: Hero(
                tag: attachment,
                child: _Photo(path: photos[0], height: _splitHeight),
              ),
            ),
            const SizedBox(width: 2),
            Expanded(child: _Photo(path: photos[1], height: _splitHeight)),
          ],
        ),
      );
    }
    final visible = photos.take(_stripVisible).toList();
    final overflow = photos.length - visible.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: SizedBox(
        height: _stripThumb,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: visible.length + (overflow > 0 ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            if (index < visible.length) {
              final photo = _Photo(
                path: visible[index],
                width: _stripThumb,
                height: _stripThumb,
              );
              // Only the first thumbnail Heroes — Flutter requires one source
              // per tag per route, and the detail screen Hero anchors on the
              // first photo (which becomes the 280px hero up top).
              return index == 0 ? Hero(tag: attachment, child: photo) : photo;
            }
            return _OverflowTile(count: overflow);
          },
        ),
      ),
    );
  }
}

/// Card-style preview of a single memory resolved by `tell_me_about`.
///
/// Hero photo on top (or skipped when the memory has none) with title +
/// optional date in the footer row. Tapping the card opens
/// [MemoryDetailScreen].
class _MemoryAttachmentCard extends StatelessWidget {
  static const double _heroHeight = 180;

  final MemoryAttachment attachment;
  const _MemoryAttachmentCard({required this.attachment});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MemoryDetailScreen(attachment: attachment),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (attachment.photoPath != null)
              Hero(
                tag: attachment,
                child: _Photo(path: attachment.photoPath!, height: _heroHeight),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  Icon(Icons.auto_stories, color: colors.primary, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          attachment.memoryTitle,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (attachment.memoryDate != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            attachment.memoryDate!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Take me home" CTA bubble. Shows when `where_am_i` returns
/// `STEP=get_home`. Tap → opens the platform Maps app navigated to the saved
/// home address (Apple Maps on iOS, Google Maps navigation intent on
/// Android). Same URL pattern as the today_tab "directions home" tile.
class _MapHomeAttachmentCard extends StatelessWidget {
  final MapHomeAttachment attachment;
  const _MapHomeAttachmentCard({required this.attachment});

  Future<void> _openMaps(BuildContext context) async {
    final encoded = Uri.encodeComponent(attachment.homeAddress);
    final uri = Platform.isIOS
        ? Uri.parse('http://maps.apple.com/?daddr=$encoded&dirflg=w')
        : Uri.parse('google.navigation:q=$encoded&mode=w');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't open the map app — try again.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final distance = attachment.distanceKm;
    final distanceLine = distance == null
        ? 'Tap to open the map home'
        : 'Home is about ${distance.toStringAsFixed(1)} km away — tap for the map';

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.primaryContainer,
      child: InkWell(
        onTap: () => _openMaps(context),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.home_outlined, color: colors.onPrimaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Take me home',
                        style: theme.textTheme.titleMedium
                            ?.copyWith(color: colors.onPrimaryContainer)),
                    const SizedBox(height: 4),
                    Text(distanceLine,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: colors.onPrimaryContainer)),
                  ],
                ),
              ),
              Icon(Icons.map_outlined, color: colors.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

class _CaregiverCallAttachmentCard extends StatelessWidget {
  final CaregiverCallAttachment attachment;
  const _CaregiverCallAttachmentCard({required this.attachment});

  Future<void> _placeCall(BuildContext context) async {
    // Strip everything that's not digits or '+' so the tel: URI parses
    // cleanly even if the caregiver typed parens/dashes/spaces at onboarding.
    final cleaned = attachment.phone.replaceAll(RegExp(r'[^\d+]'), '');
    if (cleaned.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('The saved caregiver number looks empty.')),
        );
      }
      return;
    }
    final uri = Uri(scheme: 'tel', path: cleaned);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Couldn't open the dialler — try $cleaned manually.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = attachment.caregiverName?.trim();
    final hasName = name != null && name.isNotEmpty;
    final title = hasName ? 'Call $name' : 'Call your caregiver';

    // Reassuring lavender container (the app's primary tone) instead of the
    // alarm-red `errorContainer`. The point of this card is "you have a
    // person to reach out to" — should feel like an option, not a fire
    // alarm. Plain `phone` outline icon for the same reason.
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.primaryContainer,
      child: InkWell(
        onTap: () => _placeCall(context),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.phone_outlined, color: colors.onPrimaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(color: colors.onPrimaryContainer)),
                    const SizedBox(height: 4),
                    Text(attachment.phone,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: colors.onPrimaryContainer)),
                  ],
                ),
              ),
              Icon(Icons.arrow_forward_ios,
                  size: 16, color: colors.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

class _CapabilitiesCard extends StatelessWidget {
  const _CapabilitiesCard();

  static const _items = [
    (Icons.person_search, 'Recognise someone nearby'),
    (Icons.medical_services, 'Check or log your medication'),
    (Icons.alarm, 'Mark a reminder done'),
    (Icons.calendar_today, "What's on today"),
    (Icons.edit_note, 'Remember something for you'),
    (Icons.info_outline, 'Tell you about someone you know'),
    (Icons.home, 'Help you find your way home'),
    (Icons.phone_in_talk, 'Contact your caregiver'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Here\'s what I can help with:',
                  style: theme.textTheme.titleSmall
                      ?.copyWith(color: colors.onSurface)),
              const SizedBox(height: 12),
              for (final (icon, label) in _items) ...[
                Row(
                  children: [
                    Icon(icon, size: 18, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(label,
                            style: theme.textTheme.bodyMedium
                                ?.copyWith(color: colors.onSurface))),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  final String path;
  final double? width;
  final double? height;
  const _Photo({required this.path, this.width, this.height});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.file(
        File(path),
        width: width ?? double.infinity,
        height: height,
        fit: BoxFit.cover,
      ),
    );
  }
}

class _OverflowTile extends StatelessWidget {
  final int count;
  const _OverflowTile({required this.count});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: _PersonAttachmentCard._stripThumb,
      height: _PersonAttachmentCard._stripThumb,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      alignment: Alignment.center,
      child: Text(
        '+$count',
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _TypingIndicator extends StatelessWidget {
  const _TypingIndicator();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 20, height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Text('Thinking...', style: TextStyle(color: colors.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

