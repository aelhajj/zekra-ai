import '../../vision/face_search.dart';
import '../tool_state.dart';

/// Cap on memories surfaced inside a `whos_with_me` identified card —
/// keeps the tool reply digestible for the model's reply layer.
const int _maxMemoriesSurfaced = 10;

/// Window where surfacing the map-home button is more useful than verbal
/// presence. Below 0.1 km the patient is essentially at home (map is silly,
/// and GPS jitter at this scale is unreliable); at or above 1.5 km walking
/// back isn't realistic and the verbal ramp / caregiver flow is the right
/// tool.
const mapHomeMinKm = 0.1;
const mapHomeMaxKm = 1.5;

/// Pure dispatcher for `where_am_i`. `currentLocation` is the live result of
/// `LocationService.inferLocation()` — a saved `PlaceEntity.label` ("Home",
/// "Doctor's Office") on a Wi-Fi or GPS hit, otherwise `'unknown'` (or null
/// if the agent hasn't refreshed location yet).
String whereAmIStep(String? currentLocation) {
  if (currentLocation == null ||
      currentLocation.isEmpty ||
      currentLocation == 'unknown') {
    return 'STEP=unknown';
  }
  return 'STEP=at_known_place\nplace: $currentLocation';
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
      // of treating it as a third-party identification.
      if (match.relationship == 'you') {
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
/// without spinning up a `ZekraStore`. Branches the response based on call
/// count (`state.nextStep`) and optional GPS distance from home.
String getHelpStep(
  HelpProtocolState state,
  String? caregiverPhone,
  double? distanceFromHomeKm,
) {
  // First-call branching: GPS shows the patient is close to home but
  // disoriented — surface the map-home button instead of the verbal ramp.
  // Consume a step so a follow-up call escalates to reflect.
  if (state.nextStep == 0 &&
      distanceFromHomeKm != null &&
      distanceFromHomeKm > mapHomeMinKm &&
      distanceFromHomeKm < mapHomeMaxKm) {
    state.advance();
    return 'STEP=map_home';
  }

  final step = state.advance();
  switch (step) {
    case 0:
      return 'STEP=presence';
    case 1:
      return 'STEP=reflect';
    default:
      final phone = (caregiverPhone == null || caregiverPhone.isEmpty)
          ? 'no caregiver phone saved yet'
          : caregiverPhone;
      return 'STEP=caregiver\nphone: $phone';
  }
}
