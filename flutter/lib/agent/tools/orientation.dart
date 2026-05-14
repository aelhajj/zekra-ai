import '../../models/entities.dart';
import '../../vision/face_search.dart';
import '../tool_attachments.dart';
import '../tool_state.dart';

/// Cap on memories surfaced inside a `whos_with_me` identified card —
/// keeps the tool reply digestible for the model's reply layer.
const int _maxMemoriesSurfaced = 10;

/// Pure dispatcher for `where_am_i`. `currentLocation` is the live result of
/// `LocationService.inferLocation()` — a saved `PlaceEntity.label` ("Home",
/// "Doctor's Office") on a Wi-Fi or GPS hit, otherwise `'unknown'` (or null
/// if the agent hasn't refreshed location yet).
///
/// When location is unknown, returns `STEP=get_home` and emits
/// a [MapHomeAttachment] so the UI surfaces a tap-to-open-map button. Home
/// address is required at onboarding so it's always present here. Distance
/// is included when GPS has it; the attachment renders with or without it.
///
/// [nearbyEvents] is a pre-filtered list of events within ±1h of Now (queried
/// in dispatchTool). When the place is known, the nearest event is appended
/// so the model can explain WHY the patient is there: "You're at the clinic
/// for your 2pm check-up."
String whereAmIStep(
  String? currentLocation, {
  double? distanceFromHomeKm,
  required String homeAddress,
  List<EventEntity>? nearbyEvents,
  ToolAttachmentSink? attachments,
  // True only when the model decides the patient is asking for navigation
  // home (not just orientation). First "where am I" should answer the
  // location plainly; an escalation like "I want to go home" / "how do I
  // get home" / "take me home" is what flips this. Forces a map_home
  // attachment regardless of whether the current place is known.
  bool requestMap = false,
}) {
  final hasPlace = currentLocation != null &&
      currentLocation.isNotEmpty &&
      currentLocation != 'unknown';

  final String step;
  if (requestMap && homeAddress.trim().isNotEmpty) {
    // Explicit "I want to go home" — surface the map regardless of
    // current-location grounding. Same STEP as the unknown-location
    // path so the model's prose hint stays consistent.
    step = 'get_home';
    attachments?.add(MapHomeAttachment(
      homeAddress: homeAddress,
      distanceKm: distanceFromHomeKm,
    ));
  } else if (hasPlace) {
    step = 'at_known_place';
  } else {
    step = 'get_home';
    attachments?.add(MapHomeAttachment(
      homeAddress: homeAddress,
      distanceKm: distanceFromHomeKm,
    ));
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
  if (step == 'at_known_place') {
    lines.add(
      "hint: Tell the patient where they are in plain language. If there's "
      "a scheduled `event`, name it warmly ('You're at the clinic for your "
      "Dr. Khoury appointment.'). Do NOT offer a map unless they explicitly "
      "ask to go home — that's a separate two-step escalation.",
    );
  } else {
    lines.add(
      "hint: A map-home button is now on the screen. Offer it warmly — "
      "'I can show you the way home, would you like to see a map?' or "
      "'Here's a map to home.' If `distance_from_home_km` is present and "
      "small, you can reassure them it's close. Use natural language, not "
      "decimal kilometres.",
    );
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
      return 'STEP=unavailable\n'
          "hint: The camera could not start. Apologise briefly and suggest "
          "trying again — do NOT say 'I don't see anyone'; the camera never "
          "opened.";
    case IdentifyStatus.error:
      // Hint the model toward a generic apology rather than "I don't know
      // them" — the failure is on our side, not the patient's, and an
      // unrecognised-person framing would be a fabrication here.
      return 'STEP=error\n'
          'hint: Photo identification failed on our side. Apologise briefly '
          'and ask the patient to try again. Do NOT phrase this as "I don\'t '
          'know that person" — that\'s a different state.';
    case IdentifyStatus.cancelled:
      return 'STEP=cancelled\n'
          "hint: The patient closed the camera before a photo was taken. "
          "Acknowledge briefly and warmly — 'Alright, no problem' / 'OK, let "
          "me know if you want to try again.' Do NOT pretend you saw anyone.";
    case IdentifyStatus.noFace:
      return 'STEP=no_face\n'
          "hint: A photo was taken but no face was detected in it. Tell the "
          "patient gently that you couldn't quite see a face and offer to "
          "try again. Do NOT say 'I don't see anyone with you' — that "
          "implies you can see the scene; the truth is the photo just "
          "didn't catch a clear face.";
    case IdentifyStatus.noMatch:
      return 'STEP=no_match\n'
          "hint: A face was seen but it doesn't match anyone in the family "
          "graph. Phrase it as 'I'm sorry, I don't know that person.' or "
          "'I don't recognise them, sorry.' — warm, apologetic, brief. "
          "Optionally suggest the caregiver could add them so you remember "
          "next time. Do NOT say 'I don't see anyone with you' — there IS "
          "someone, you just don't know who.";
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
        return 'STEP=self\n'
            'name: ${candidate.personName}\n'
            "hint: The camera caught the patient's own face (mirror or "
            "selfie). Reply warmly — \"That's you, <name>.\" / 'That's you "
            "in the mirror.' Don't treat it as a third-party identification.";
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
      if (tier == 'identified') {
        lines.add(
          "hint: A high-confidence match. Say the name + relationship "
          "warmly ('That's your daughter, Sarah.'). If memories are "
          "listed, weave in one warmly — 'You two went apple picking "
          "last fall.' Don't recite multiple memories at once.",
        );
      } else {
        lines.add(
          "hint: A low-confidence match. Hedge gently — 'That might be "
          "<name>, your <relationship>.' or 'I think that's <name>, but "
          "I'm not entirely sure.' Invite confirmation. Don't assert.",
        );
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
  // When the model passes an explicit step, drive that step directly but
  // do NOT call `state.advance()` — that double-increments when the model
  // echoes back the step it just got, then the next auto-call skips past
  // the next ramp level. The auto-ramp path (below, no requestedStep) is
  // the only place `state.advance()` should run.
  switch (requestedStep) {
    case 'presence':
      return 'STEP=presence\n'
          "hint: Stay with the patient. Short, warm, present-tense — "
          "'I'm right here with you' / 'I'm here'. Don't problem-solve yet, "
          "just anchor.";
    case 'reflect':
      return 'STEP=reflect\n'
          "hint: Reflect back what the patient is feeling, name it gently. "
          "'It sounds like that's hard right now' / 'I hear you, that's a "
          "lot.' Still no problem-solving — validate first.";
    case 'caregiver':
      return _caregiverStep(caregiverPhone, caregiverName, attachments);
    default:
      break;
  }

  final step = state.advance();
  switch (step) {
    case 0:
      return 'STEP=presence\n'
          "hint: Stay with the patient. Short, warm, present-tense — "
          "'I'm right here with you' / 'I'm here'. Don't problem-solve yet, "
          "just anchor.";
    case 1:
      return 'STEP=reflect\n'
          "hint: Reflect back what the patient is feeling, name it gently. "
          "'It sounds like that's hard right now' / 'I hear you, that's a "
          "lot.' Still no problem-solving — validate first.";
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
    return 'STEP=caregiver\n'
        'phone: no caregiver phone saved yet\n'
        'hint: Tell the patient warmly that no caregiver number is saved yet '
        'and to ask whoever set up the app to add one. Do NOT claim to call '
        'anyone.';
  }
  final trimmedName = caregiverName?.trim();
  attachments?.add(CaregiverCallAttachment(
    phone: trimmedPhone,
    caregiverName:
        (trimmedName == null || trimmedName.isEmpty) ? null : trimmedName,
  ));
  final nameForPrompt = (trimmedName == null || trimmedName.isEmpty)
      ? 'your caregiver'
      : trimmedName;
  return 'STEP=caregiver\n'
      'phone: $trimmedPhone\n'
      'caregiver_name: $nameForPrompt\n'
      "hint: A tap-to-call button is now on screen. Tell the patient "
      "you have $nameForPrompt's number ready and ask if they would like to "
      "call. Do NOT say 'I'm calling now' / 'calling them' / 'dialling' — "
      "the call only happens when the patient taps the button. Phrase: "
      "\"Here's $nameForPrompt's number. Would you like to call?\"";
}
