import '../../models/entities.dart';
import '../../vision/face_search.dart';
import '../tool_attachments.dart';
import '../tool_state.dart';

/// Cap on memories surfaced inside a `whos_with_me` identified card —
/// keeps the tool reply digestible for the model's reply layer.
const int _maxMemoriesSurfaced = 10;

/// Window where surfacing the map-home button is more useful than verbal
/// presence. Below 0.1 km the patient is essentially at home (map is silly,
/// and GPS jitter at this scale is unreliable); at or above 5 km the map
/// is still useful but the verbal ramp / caregiver flow runs in parallel
/// (`get_help` advances through presence → reflect → caregiver across
/// turns regardless of distance). Beyond 5 km we drop the map and go
/// straight to caregiver-first since walking isn't realistic.
const mapHomeMinKm = 0.1;
const mapHomeMaxKm = 5.0;

/// Pure dispatcher for `where_am_i`. `currentLocation` is the live result of
/// `LocationService.inferLocation()` — a saved `PlaceEntity.label` ("Home",
/// "Doctor's Office") on a Wi-Fi or GPS hit, otherwise `'unknown'` (or null
/// if the agent hasn't refreshed location yet).
///
/// When location is unknown but [distanceFromHomeKm] falls inside the
/// map-home window, returns `STEP=unknown_can_walk_home` instead of plain
/// `STEP=unknown`. This avoids the dead-end UX where the patient asks
/// "where am I", we don't know the place name, and the reply is just
/// "I'm not sure where you are right now." — the model can now offer the
/// map button on the next sentence and the UI surfaces it on this turn.
///
/// [nearbyEvents] is a pre-filtered list of events within ±1h of Now (queried
/// in dispatchTool). When the place is known, the nearest event is appended
/// so the model can explain WHY the patient is there: "You're at the clinic
/// for your 2pm check-up."
String whereAmIStep(
  String? currentLocation, {
  double? distanceFromHomeKm,
  String? homeAddress,
  List<EventEntity>? nearbyEvents,
  ToolAttachmentSink? attachments,
}) {
  final hasPlace = currentLocation != null &&
      currentLocation.isNotEmpty &&
      currentLocation != 'unknown';

  final String step;
  if (hasPlace) {
    step = 'at_known_place';
  } else if (distanceFromHomeKm != null &&
      distanceFromHomeKm > mapHomeMinKm &&
      distanceFromHomeKm < mapHomeMaxKm) {
    step = 'unknown_can_walk_home';
    if (homeAddress != null && homeAddress.isNotEmpty) {
      attachments?.add(MapHomeAttachment(
        homeAddress: homeAddress,
        distanceKm: distanceFromHomeKm,
      ));
    }
  } else {
    step = 'unknown';
  }

  final lines = ['STEP=$step'];
  if (hasPlace) lines.add('place: $currentLocation');
  if (distanceFromHomeKm != null) {
    lines.add('distance_from_home_km: ${distanceFromHomeKm.toStringAsFixed(2)}');
  }
  final event = nearbyEvents?.isNotEmpty == true ? nearbyEvents!.first : null;
  if (event != null) {
    lines.add('event: ${event.title}');
    final eventLocation = event.location?.trim();
    if (eventLocation != null && eventLocation.isNotEmpty) {
      lines.add('event_location: $eventLocation');
    }
    final details = event.description?.trim();
    if (details != null && details.isNotEmpty) {
      lines.add('event_details: $details');
    }
  }
  return lines.join('\n');
}

/// Pure dispatcher for `whos_with_me`. Maps the [IdentificationOutcome] to a
/// STEP-prefixed string the model branches on. `matched` splits into
/// `identified` / `low_confidence` based on the cosine score crossing
/// [confidenceHigh] — `searchByVector` already drops anything below
/// [confidenceLow], so a `matched` outcome is guaranteed at least low-tier.
String whosWithMeStep(IdentificationOutcome outcome) {
  switch (outcome.status) {
    case IdentifyStatus.unavailable:
      return 'STEP=unavailable';
    case IdentifyStatus.error:
      // Hint the model toward a generic apology rather than "I don't know
      // them" — the failure is on our side, not the patient's, and an
      // unrecognised-person framing would be a fabrication here.
      return 'STEP=error\n'
          'note: photo identification failed — apologise briefly and ask the patient to try again';
    case IdentifyStatus.cancelled:
      return 'STEP=cancelled';
    case IdentifyStatus.noFace:
      return 'STEP=no_face';
    case IdentifyStatus.noMatch:
      return 'STEP=no_match';
    case IdentifyStatus.matched:
      final match = outcome.match!;
      final candidate = match.candidate;
      // `relationship: you` comes back when the matched face is the
      // patient's own profile (mirror selfie, photo of themselves). Tag a
      // dedicated step so the model can reply "That's you, <name>" instead
      // of treating it as a third-party identification. Compare loosely
      // (lowercase + trim) so a future formatting change in
      // `describeRelationToSelf` doesn't silently miss this branch.
      if (match.relationship.trim().toLowerCase() == 'you') {
        return 'STEP=self\nname: ${candidate.personName}';
      }
      final tier =
          candidate.score >= confidenceHigh ? 'identified' : 'low_confidence';
      final lines = <String>[
        'STEP=$tier',
        'name: ${candidate.personName}',
        'relationship: ${match.relationship}',
      ];
      if (match.description.isNotEmpty) {
        lines.add('description: ${match.description}');
      }
      if (match.memories.isNotEmpty) {
        lines.add('memories:');
        for (final memory in match.memories.take(_maxMemoriesSurfaced)) {
          final tail = memory.description.isNotEmpty ? ' — ${memory.description}' : '';
          lines.add('- ${memory.title}$tail');
        }
      }
      return lines.join('\n');
  }
}

/// Pure protocol logic for `get_help`. Public so it can be unit-tested
/// without spinning up a `ZekraStore`. Ramps presence → reflect →
/// caregiver across calls based on `state.nextStep`.
///
/// Map-home / "where am I" / orientation lives in `where_am_i` — this tool
/// is purely about emotional escalation. If the model passes
/// `requestedStep`, that step is driven directly; otherwise the call count
/// drives the ramp.
///
/// When the step resolves to `STEP=caregiver` AND a non-empty
/// [caregiverPhone] is available, a [CaregiverCallAttachment] is pushed
/// into [attachments] so the chat bubble can render a tap-to-call button.
/// The string return shape still includes `phone:` for the model's context;
/// the attachment is the user-facing affordance.
String getHelpStep(
  HelpProtocolState state,
  String? caregiverPhone, {
  String? requestedStep,
  String? caregiverName,
  ToolAttachmentSink? attachments,
}) {
  switch (requestedStep) {
    case 'presence':
      state.advance();
      return 'STEP=presence';
    case 'reflect':
      state.advance();
      return 'STEP=reflect';
    case 'caregiver':
      state.advance();
      return _caregiverStep(caregiverPhone, caregiverName, attachments);
    default:
      break;
  }

  final step = state.advance();
  switch (step) {
    case 0:
      return 'STEP=presence';
    case 1:
      return 'STEP=reflect';
    default:
      return _caregiverStep(caregiverPhone, caregiverName, attachments);
  }
}

String _caregiverStep(
  String? caregiverPhone,
  String? caregiverName,
  ToolAttachmentSink? attachments,
) {
  final trimmedPhone = caregiverPhone?.trim() ?? '';
  if (trimmedPhone.isEmpty) {
    return 'STEP=caregiver\nphone: no caregiver phone saved yet';
  }
  final trimmedName = caregiverName?.trim();
  attachments?.add(CaregiverCallAttachment(
    phone: trimmedPhone,
    caregiverName:
        (trimmedName == null || trimmedName.isEmpty) ? null : trimmedName,
  ));
  return 'STEP=caregiver\nphone: $trimmedPhone';
}
