import '../../models/entities.dart';
import '../../vision/face_search.dart';
import '../tool_attachments.dart';
import '../tool_state.dart';

const int _maxMemoriesSurfaced = 10;

/// `currentLocation` is `LocationService.inferLocation()`'s output — a saved
/// `PlaceEntity.label` on a Wi-Fi/GPS hit, otherwise `'unknown'`/null.
/// [nearbyEvents] are events within ±1h (pre-filtered in dispatchTool).
String whereAmIStep(
  String? currentLocation, {
  double? distanceFromHomeKm,
  required String homeAddress,
  List<EventEntity>? nearbyEvents,
  ToolAttachmentSink? attachments,
  /// True only when the patient asks for navigation home, not just
  /// orientation ("take me home" / "how do I get home"). Forces a map
  /// attachment regardless of whether the current place is known.
  bool requestMap = false,
}) {
  final hasPlace = currentLocation != null &&
      currentLocation.isNotEmpty &&
      currentLocation != 'unknown';

  final String step;
  if (requestMap && homeAddress.trim().isNotEmpty) {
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

/// `matched` splits into `identified` / `low_confidence` at
/// [confidenceHigh]; `searchByVector` already drops below [confidenceLow].
String whosWithMeStep(IdentificationOutcome outcome) {
  switch (outcome.status) {
    case IdentifyStatus.unavailable:
      return 'STEP=unavailable\n'
          "hint: The camera could not start. Apologise briefly and suggest "
          "trying again — do NOT say 'I don't see anyone'; the camera never "
          "opened.";
    case IdentifyStatus.error:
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
      // Loose compare so a future formatting change in
      // describeRelationToSelf doesn't silently miss the self branch.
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

/// Emotional escalation only — orientation lives in `where_am_i`. Ramps
/// presence → reflect → caregiver via `state.advance()`, unless
/// [requestedStep] forces a specific step.
String getHelpStep(
  HelpProtocolState state,
  String? caregiverPhone, {
  String? requestedStep,
  String? caregiverName,
  ToolAttachmentSink? attachments,
}) {
  // Explicit requestedStep must NOT advance — the model echoing back the
  // current step would double-increment and skip the next ramp level.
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
