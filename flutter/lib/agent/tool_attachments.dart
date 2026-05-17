/// UI-only side channel from tools to the chat bubble. Attachments ride a
/// parallel rail so images never enter the model's KV cache — the LM only
/// ever sees the `STEP=…` string.
library;

sealed class ToolAttachment {
  const ToolAttachment();
}

/// Name/relation/description carried directly so the preview card paints
/// without an ObjectBox round-trip per frame.
class PersonAttachment extends ToolAttachment {
  final String personUid;
  final String personName;
  final String? personRelation;
  final String? personDescription;
  final List<String> photoPaths;

  const PersonAttachment({
    required this.personUid,
    required this.personName,
    required this.personRelation,
    required this.personDescription,
    required this.photoPaths,
  });
}

/// Emitted by `where_am_i` STEP=get_home and `get_help` STEP=map_home.
/// [distanceKm] null → card uses a generic "Tap to open the map home" label.
class MapHomeAttachment extends ToolAttachment {
  final String homeAddress;
  final double? distanceKm;

  const MapHomeAttachment({
    required this.homeAddress,
    this.distanceKm,
  });
}

/// Tap-to-call button for `get_help` STEP=caregiver. Without this the model
/// can only describe what to do — the patient has no way to actually dial.
class CaregiverCallAttachment extends ToolAttachment {
  final String phone;
  final String? caregiverName;

  const CaregiverCallAttachment({
    required this.phone,
    this.caregiverName,
  });
}

/// Memory→photo is 1:1; [photoPath] null when the caregiver saved a memory
/// without an image.
class MemoryAttachment extends ToolAttachment {
  final String memoryUid;
  final String memoryTitle;
  final String? memoryDate;
  final String memoryDescription;
  final String? photoPath;

  const MemoryAttachment({
    required this.memoryUid,
    required this.memoryTitle,
    required this.memoryDate,
    required this.memoryDescription,
    required this.photoPath,
  });
}

/// Per-turn collector. Created once by [ChatAgent], reset on every `send()`.
///
/// Deduplicates by attachment kind on add: a turn that fires `get_help`
/// twice (e.g. the safety pre-router fires it, then the model re-emits the
/// envelope after seeing the patient's distress phrase) must only render
/// one tap-to-call button. The first attachment of each kind wins.
class ToolAttachmentSink {
  final List<ToolAttachment> _items = [];
  final Set<Type> _seenKinds = {};

  List<ToolAttachment> get items => List.unmodifiable(_items);

  void add(ToolAttachment item) {
    if (!_seenKinds.add(item.runtimeType)) return;
    _items.add(item);
  }

  void clear() {
    _items.clear();
    _seenKinds.clear();
  }
}
