/// UI-only side channel from tools to the chat bubble.
///
/// Tools push attachments into a per-turn [ToolAttachmentSink] so the chat
/// UI can render a gallery alongside the assistant bubble without those
/// images ever entering the model's KV cache. The model receives the same
/// `STEP=…` string it always has; the attachments ride on a parallel rail
/// that the dispatcher and the UI both know about but the LM never sees.
///
/// Only [tellMeAbout] populates this today, and only on single-match
/// branches (`STEP=person`, `STEP=memory`). Ambiguous and empty branches
/// stay text-only — they're already the dispatcher asking the patient to
/// clarify, and thumb-clutter would compete with that.
library;

sealed class ToolAttachment {
  const ToolAttachment();
}

/// A single person resolved by `tell_me_about`. The bubble shows a card
/// with [photoPaths] + name + relation; tapping it opens a full detail
/// screen that re-queries the store via [personUid] for memories and
/// extended context. Carrying name/relation/description directly lets the
/// preview card paint without an ObjectBox round-trip per frame.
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

/// "Take me home" CTA attached to a tool result that decided the patient
/// needs route guidance — `where_am_i` returning `STEP=unknown_can_walk_home`
/// or `get_help` returning `STEP=map_home`. The chat bubble renders a tap
/// target that opens the device's maps app navigated to [homeAddress].
///
/// [distanceKm] is the same distance the dispatcher used to gate the
/// branch — surfaced so the bubble can read "home is just 0.8 km away,
/// tap to open the map" instead of a context-free button. Null when the
/// dispatcher couldn't compute it (rare — the gating already requires a
/// numeric distance, but the sink is permissive so future call sites
/// don't have to fake a value).
class MapHomeAttachment extends ToolAttachment {
  final String homeAddress;
  final double? distanceKm;

  const MapHomeAttachment({
    required this.homeAddress,
    this.distanceKm,
  });
}

/// Tap-to-call CTA emitted when `get_help` returns `STEP=caregiver` AND a
/// caregiver phone is saved in the patient profile. The chat bubble renders
/// a button that launches a `tel:` URL via `url_launcher`. Without this
/// attachment the patient has no way to actually dial — the model can only
/// describe what to do.
///
/// [phone] is the raw number from `PatientProfileEntity.caregiverPhone`;
/// the card encodes it for the `tel:` URI at launch. [caregiverName] is
/// optional (the profile may have a phone but no name); the card falls
/// back to "your caregiver" when null/empty so the button still reads.
class CaregiverCallAttachment extends ToolAttachment {
  final String phone;
  final String? caregiverName;

  const CaregiverCallAttachment({
    required this.phone,
    this.caregiverName,
  });
}

/// A single memory resolved by `tell_me_about`. The memory→photo edge is
/// 1:1 in the data model, so [photoPath] is null when the caregiver saved
/// the memory without an image. The detail screen re-queries the people
/// connected to the memory via [memoryUid].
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

/// Per-turn collector. Created once by [ChatAgent], reset on every `send()`,
/// passed by reference into the tool dispatcher. Tools call [add]; the UI
/// reads [items] after the turn settles.
class ToolAttachmentSink {
  final List<ToolAttachment> _items = [];

  List<ToolAttachment> get items => List.unmodifiable(_items);

  void add(ToolAttachment item) => _items.add(item);

  void clear() => _items.clear();
}
