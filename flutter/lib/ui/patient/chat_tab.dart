import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../agent/chat_flow.dart';
import '../../agent/prompts.dart';
import '../../agent/tools.dart';
import '../../data/patient_profile_repository.dart';
import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../services/location_service.dart';
import '../../vision/face_search.dart';
import '../shared/theme.dart';

class ChatTab extends StatefulWidget {
  const ChatTab({super.key});

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _picker = ImagePicker();
  final _messages = <_DisplayMessage>[];
  bool _sending = false;

  late final ZekraStore _store;
  late final PatientProfileRepository _profileRepo;
  late final LocationService _locationService;
  late final ChatAgent _agent;

  @override
  void initState() {
    super.initState();
    _store = ZekraStore(objectboxStore);
    _profileRepo = PatientProfileRepository(_store);
    _locationService = LocationService(_store);
    _agent = ChatAgent(
      store: _store,
      gemma: gemmaService,
      caregiverPhone: _profileRepo.get()?.caregiverPhone ?? '',
    );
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
  Future<void> _ensureSession() async {
    if (gemmaService.hasSession) return;
    final profile = _profileRepo.get();
    final caregiverPhone = profile?.caregiverPhone ?? '';
    _agent.resetSession(caregiverPhone: caregiverPhone);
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

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;

    _controller.clear();
    setState(() {
      _messages.add(_DisplayMessage(role: 'user', text: text));
      _sending = true;
    });
    _scrollToBottom();

    try {
      await _ensureSession();
      // Refresh the agent's location grounding before each turn — Wi-Fi
      // SSID can flip mid-conversation, and `where_am_i` needs the live
      // value rather than whatever was set at session start.
      _agent.currentLocation = await _locationService.inferLocation();
      final reply = await _agent.send(text);
      setState(() {
        _messages.add(_DisplayMessage(role: 'assistant', text: reply));
      });
    } catch (e) {
      setState(() {
        _messages.add(const _DisplayMessage(
          role: 'assistant',
          text: 'Sorry, something went wrong. Please try again.',
        ));
      });
    } finally {
      setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  /// Take a photo and identify the person, injecting results into chat.
  Future<void> _identifyFromCamera() async {
    final picked = await _picker.pickImage(source: ImageSource.camera, imageQuality: 85);
    if (picked == null) return;

    setState(() {
      _messages.add(_DisplayMessage(
        role: 'user',
        text: 'Who is this person?',
        imagePath: picked.path,
      ));
      _sending = true;
    });
    _scrollToBottom();

    try {
      // Try real face embedding first
      final embedding = await faceEmbedder.embed(picked.path);

      String replyText;

      if (embedding != null) {
        // Search HNSW for matches
        final candidates = searchByVector(_store, embedding, topK: 1);
        if (candidates.isEmpty) {
          replyText = 'I don\'t recognize this person yet. '
              'Ask your caregiver to add their photos.';
        } else {
          final match = candidates.first;
          final person = _store.getPersonByUid(match.personId);
          if (person == null) {
            replyText = 'I found a match but couldn\'t load their profile.';
          } else {
            final memories = _store.memoriesForPerson(person.uid);
            final memoryLines = memories
                .take(3)
                .map((m) => '• ${m.title}: ${m.description}')
                .join('\n');

            final paragraphs = <String>[
              'This looks like ${person.name} — your ${person.relationship}.',
              if ((person.description ?? '').isNotEmpty) person.description!,
              if (memoryLines.isNotEmpty) 'Some memories you share:\n$memoryLines',
            ];
            replyText = paragraphs.join('\n\n');
          }
        }
      } else {
        // Fallback: face model not loaded, show first person as demo
        final people = _store.listPeople();
        if (people.isEmpty) {
          replyText = 'I don\'t recognize anyone yet. '
              'Ask your caregiver to add family members first.';
        } else {
          final person = people.first;
          replyText = 'Face model not loaded — in demo mode.\n\n'
              'This could be ${person.name} (${person.relationship}).';
        }
      }

      setState(() {
        _messages.add(_DisplayMessage(role: 'assistant', text: replyText));
      });
    } catch (e) {
      setState(() {
        _messages.add(const _DisplayMessage(
          role: 'assistant',
          text: 'I couldn\'t identify this person. Please try again with a clearer photo.',
        ));
      });
    } finally {
      setState(() => _sending = false);
      _scrollToBottom();
    }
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
            onSend: _send,
            onCameraTap: _identifyFromCamera,
          ),
        ],
      ),
    );
  }
}

class _ChatInputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool sending;
  final Future<void> Function() onSend;
  final Future<void> Function() onCameraTap;

  const _ChatInputBar({
    required this.controller,
    required this.sending,
    required this.onSend,
    required this.onCameraTap,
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
            label: 'Voice input',
            child: IconButton(
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Voice input will be available soon'),
                    duration: Duration(seconds: 3),
                  ),
                );
              },
              icon: Icon(Icons.mic, size: 28, color: colors.primary),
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
class _DisplayMessage {
  final String role;
  final String text;
  final String? imagePath;

  const _DisplayMessage({required this.role, required this.text, this.imagePath});
}

class _MessageBubble extends StatelessWidget {
  final _DisplayMessage message;
  const _MessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isUser = message.role == 'user';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: Semantics(
          label: '${isUser ? "You" : "Zekra"} said: ${message.text}',
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.8,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: isUser ? colors.primaryContainer : colors.surfaceContainerHighest,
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
                // Show image if attached (camera identify)
                if (message.imagePath != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(message.imagePath!),
                      height: 160,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  message.text,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: isUser ? colors.onPrimaryContainer : colors.onSurface,
                  ),
                ),
              ],
            ),
          ),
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
