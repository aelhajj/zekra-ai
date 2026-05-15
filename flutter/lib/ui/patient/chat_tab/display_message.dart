import '../../../agent/tools.dart';

/// A display message — wraps ChatMessage with optional image for the UI.
///
/// [attachments] is the UI-only side channel from `tell_me_about`: a person
/// gallery or a single memory photo that rides alongside the assistant
/// reply. The model never sees these — they're appended to the bubble
/// after [ChatAgent.send] returns.
class DisplayMessage {
  final String role;
  final String text;
  final String? imagePath;
  final List<ToolAttachment> attachments;

  const DisplayMessage({
    required this.role,
    required this.text,
    this.imagePath,
    this.attachments = const [],
  });
}
