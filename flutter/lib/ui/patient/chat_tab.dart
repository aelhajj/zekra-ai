import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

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
import 'chat_tab/chat_input_bar.dart';
import 'chat_tab/display_message.dart';
import 'chat_tab/empty_chat.dart';
import 'chat_tab/message_bubble.dart';

const _whosWithMePrompt = "Who's with me?";

class ChatTab extends StatefulWidget {
  final String? initialMessage;
  final bool startListening;

  const ChatTab({
    super.key,
    this.initialMessage,
    this.startListening = false,
  });

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  late final ImagePicker _picker;
  late final SpeechService _speech;
  late final TtsService _tts;
  final _messages = <DisplayMessage>[];
  bool _sending = false;
  bool _listening = false;
  bool _speakReplies = false;

  // Serializes _send() calls so a voice message landing during an in-flight
  // reply is queued, not dropped.
  Future<void> _sendChain = Future.value();

  late final ZekraStore _store;
  late final PatientProfileRepository _profileRepo;
  late final SettingsRepository _settingsRepo;
  late final LocationService _locationService;
  late final ChatAgent _agent;

  @override
  void initState() {
    super.initState();
    _picker = ImagePicker();
    _speech = SpeechService();
    _tts = TtsService();
    _store = zekraStore;
    _profileRepo = PatientProfileRepository(_store);
    _settingsRepo = SettingsRepository(_store);
    _speakReplies = _settingsRepo.get()?.speakRepliesEnabled ?? false;
    if (_speakReplies) {
      unawaited(_tts.warmUp());
    }
    _locationService = LocationService(_store);
    // Reuse the process-wide ChatAgent so the macOS DDS harness drives the
    // same instance the UI uses.
    _agent = chatAgent
      ..caregiverPhone = _profileRepo.get()?.caregiverPhone ?? ''
      ..caregiverName = _profileRepo.get()?.caregiverName ?? ''
      ..identifyFromCamera = _identifyFromCamera
      ..recreateSession = _recreateSession
      ..showCapabilities = _showCapabilities;

    if (widget.initialMessage != null && widget.initialMessage!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _controller.text = widget.initialMessage!;
        _send();
      });
    } else if (widget.startListening) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onMicTap();
      });
    }
  }

  // Always start fresh on chat mount. Smaller, focused conversations beat one
  // long-running session — KV cache stays trimmed, persona/tool routing stays
  // crisp, and the patient gets a clean slate every time they tap to talk.
  Future<void> _ensureSession() async {
    await _startFreshSession();
  }

  Future<void> _startFreshSession() async {
    final profile = _profileRepo.get();
    final caregiverPhone = profile?.caregiverPhone ?? '';
    final caregiverName = profile?.caregiverName ?? '';
    _agent.resetSession(
      caregiverPhone: caregiverPhone,
      caregiverName: caregiverName,
    );
    final patientName = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : (profile?.name ?? '');
    await gemmaService.startSession(
      systemInstruction: buildSystemPrompt(
        now: DateTime.now(),
        patientName: patientName,
        patientDescription: profile?.description ?? '',
        homeAddress: profile?.homeAddress ?? '',
      ),
      tools: buildZekraTools(),
    );
  }

  Future<void> _recreateSession() => _startFreshSession();

  void _showCapabilities() {
    if (!mounted) return;
    setState(
      () =>
          _messages.add(const DisplayMessage(role: 'capabilities', text: '')),
    );
  }

  Future<void> _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return Future.value();
    _controller.clear();
    final pending = _sendChain;
    _sendChain = pending.then((_) => _sendOnce(text));
    return _sendChain;
  }

  Future<void> _sendOnce(String text) async {
    setState(() {
      _messages.add(DisplayMessage(role: 'user', text: text));
      _sending = true;
    });
    _scrollToBottom();

    try {
      await _ensureSession();
      // Refresh location grounding before each turn — Wi-Fi SSID can flip
      // mid-conversation.
      final (location, distanceKm) = await (
        _locationService.inferLocation(),
        _locationService.distanceFromHomeKm(),
      ).wait;
      _agent.currentLocation = location;
      _agent.distanceFromHomeKm = distanceKm;
      final reply = await _agent.send(text);
      final attachments = _agent.lastAttachments;
      if (!mounted) return;
      setState(() {
        _messages.add(
          DisplayMessage(
            role: 'assistant',
            text: reply,
            attachments: attachments,
          ),
        );
      });
      if (_speakReplies) {
        unawaited(
          _tts
              .speak(reply)
              .catchError(
                (Object e, StackTrace s) =>
                    debugPrint('chat_tab: tts.speak failed: $e\n$s'),
              ),
        );
      }
    } catch (e, s) {
      debugPrint('chat_tab: send failed: $e\n$s');
      final reason = _gentleReasonFor(e);
      if (!mounted) return;
      setState(() {
        _messages.add(
          DisplayMessage(
            role: 'assistant',
            text: 'Sorry — $reason. Please try again.',
          ),
        );
      });
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  Future<void> _onCameraTap() async {
    if (_sending) return;
    _controller.text = _whosWithMePrompt;
    await _send();
  }

  Future<void> _onSpeakerTap() async {
    setState(() => _speakReplies = !_speakReplies);
    _settingsRepo.setSpeakRepliesEnabled(_speakReplies);
    if (_speakReplies) {
      unawaited(_tts.warmUp());
    } else {
      await _tts.stop();
    }
  }

  // Mic is intentionally NOT gated on `_sending` — patients can start their
  // next message while the model is still answering.
  Future<void> _onMicTap() async {
    if (_listening) {
      setState(() => _listening = false);
      await _speech.cancel();
      return;
    }
    setState(() => _listening = true);
    await _speech.start(
      // 3s silence is the dementia-care UX rule of thumb: long enough for
      // word-finding, short enough that a finished sentence still feels snappy.
      pauseFor: const Duration(seconds: 3),
      onPartial: (partial) {
        if (!mounted) return;
        _controller.value = TextEditingValue(
          text: partial,
          selection: TextSelection.collapsed(offset: partial.length),
        );
      },
      onFinal: (finalText) {
        if (!mounted) return;
        _controller.value = TextEditingValue(
          text: finalText,
          selection: TextSelection.collapsed(offset: finalText.length),
        );
        setState(() => _listening = false);
        if (finalText.trim().isNotEmpty) {
          unawaited(_send());
        }
      },
      onError: (message) {
        if (!mounted) return;
        setState(() => _listening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 3),
          ),
        );
      },
    );
  }

  // `unavailable` vs `error` is load-bearing: unavailable surfaces a
  // "not set up yet" message, error stays generic so the patient doesn't
  // conclude the person isn't in their graph.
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
      _messages.add(
        DisplayMessage(role: 'user', text: '', imagePath: imagePath),
      );
    });
    _scrollToBottom();

    if (!faceEmbedder.isReady) {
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
    // Cancel speech + TTS FIRST so late platform callbacks land after
    // `mounted` is false and skip the disposed controllers.
    _speech.cancel();
    _tts.stop();
    // Null the shared-agent callbacks we wired in initState so a later
    // ChatTab incarnation doesn't fire `setState` on a disposed state.
    _agent.identifyFromCamera = null;
    _agent.recreateSession = null;
    _agent.showCapabilities = null;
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Chat with Zekra',
              style: theme.textTheme.headlineLarge,
            ),
          ),

          Expanded(
            child: _messages.isEmpty
                ? const EmptyChat()
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    itemCount: _messages.length + (_sending ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        return const TypingIndicator();
                      }
                      return MessageBubble(message: _messages[index]);
                    },
                  ),
          ),

          ChatInputBar(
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
