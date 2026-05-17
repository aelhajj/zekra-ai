import '../../models/entities.dart';
import '../../vision/face_search.dart';
import '../tool_attachments.dart';
import '../tool_state.dart';

const int _maxMemoriesSurfaced = 10;

/// `currentLocation` is `LocationService.inferLocation()`'s output, a saved
/// `PlaceEntity.label` on a Wi-Fi/GPS hit, otherwise `'unknown'`/null.
/// [nearbyEvents] are events within ±1h (pre-filtered in dispatchTool).
///
/// The map-home attachment is always added so the patient always has a
/// way home one tap away, disorientation is the hero failure mode this
/// tool defends against. STEP=at_known_place vs get_home only signals
/// whether the location was recognised.
String whereAmIStep(
  String? currentLocation, {
  double? distanceFromHomeKm,
  required String homeAddress,
  List<EventEntity>? nearbyEvents,
  ToolAttachmentSink? attachments,
}) {
  final hasPlace = currentLocation != null &&
      currentLocation.isNotEmpty &&
      currentLocation != 'unknown';

  final step = hasPlace ? 'at_known_place' : 'get_home';
  if (homeAddress.trim().isNotEmpty) {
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
      "hint: A map-home button is now on the screen. Tell the patient where "
      "they are in plain language. If there's a scheduled `event`, name it "
      "warmly ('You're at the clinic for your Dr. Khoury appointment.'). "
      "Then offer the map naturally, 'There's a map home if you'd like it.'",
    );
  } else {
    lines.add(
      "hint: A map-home button is now on the screen. Offer it warmly, "
      "'I can show you the way home, would you like to see a map?' or "
      "'Here's a map to home.' If `distance_from_home_km` is present and "
      "small, you can reassure them it's close. Use natural language, not "
      "decimal kilometres.",
    );
  }
  return lines.join('\n');
}

/// Emitted by dispatchTool before opening the camera when the family graph
/// only contains the patient, saves a useless capture + STEP=no_match dance.
String whosWithMeEmptyProfileStep() {
  return 'STEP=empty_profile\n'
      "hint: There is no one in the family yet, so there's nothing to "
      "recognise. Do NOT say 'I don't see anyone with you', that's "
      "confusing because the camera never even opened. Phrase it as a "
      "setup thing: 'Your family hasn't been added yet, ask your "
      "caregiver to add some people, then I can help recognise them.'";
}

/// `matched` splits into `identified` / `low_confidence` at
/// [confidenceHigh]; `searchByVector` already drops below [confidenceLow].
String whosWithMeStep(IdentificationOutcome outcome) {
  switch (outcome.status) {
    case IdentifyStatus.unavailable:
      return 'STEP=unavailable\n'
          "hint: The camera could not start. Apologise briefly and suggest "
          "trying again, do NOT say 'I don't see anyone'; the camera never "
          "opened.";
    case IdentifyStatus.error:
      return 'STEP=unavailable\n'
          'reason: error\n'
          'hint: Photo identification failed on our side. Apologise briefly '
          'and ask the patient to try again. Do NOT phrase this as "I don\'t '
          'know that person", that\'s a different state.';
    case IdentifyStatus.cancelled:
      return 'STEP=unavailable\n'
          'reason: cancelled\n'
          "hint: The patient closed the camera before a photo was taken. "
          "Acknowledge briefly and warmly, 'Alright, no problem' / 'OK, let "
          "me know if you want to try again.' Do NOT pretend you saw anyone.";
    case IdentifyStatus.noFace:
      return 'STEP=unavailable\n'
          'reason: no_face\n'
          "hint: A photo was taken but no face was detected in it. Tell the "
          "patient gently that you couldn't quite see a face and offer to "
          "try again. Do NOT say 'I don't see anyone with you', that "
          "implies you can see the scene; the truth is the photo just "
          "didn't catch a clear face.";
    case IdentifyStatus.noMatch:
      return 'STEP=no_match\n'
          "hint: A face was seen but it doesn't match anyone in the family "
          "graph. Phrase it as 'I'm sorry, I don't know that person.' or "
          "'I don't recognise them, sorry.', warm, apologetic, brief. "
          "Optionally suggest the caregiver could add them so you remember "
          "next time. Do NOT say 'I don't see anyone with you', there IS "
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
            "selfie). Reply warmly using the actual name above (e.g. "
            "\"That's you, Eleanor.\" / 'That's you in the mirror.'). "
            "Don't print the literal word 'name'.";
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
          final tail = memory.description.isNotEmpty ? ', ${memory.description}' : '';
          lines.add('- ${memory.title}$tail');
        }
      }
      if (tier == 'identified') {
        lines.add(
          "hint: A high-confidence match. Say the name + relationship "
          "warmly ('That's your daughter, Sarah.'). If memories are "
          "listed, weave in one warmly, 'You two went apple picking "
          "last fall.' Don't recite multiple memories at once.",
        );
      } else {
        lines.add(
          "hint: A low-confidence match. Hedge gently using the actual "
          "name + relationship from above (e.g. 'That might be Sarah, your "
          "daughter.' / 'I think that's Sarah, but I'm not entirely sure.'). "
          "Don't print the literal words 'name' or 'relationship'. Invite "
          "confirmation.",
        );
      }
      return lines.join('\n');
  }
}

/// Emotional escalation only, orientation lives in `where_am_i`. Ramps
/// presence → reflect → caregiver via `state.advance()`, unless
/// [requestedStep] forces a specific step.
String getHelpStep(
  HelpProtocolState state,
  String? caregiverPhone, {
  String? requestedStep,
  String? caregiverName,
  ToolAttachmentSink? attachments,
}) {
  // Explicit requestedStep must NOT advance, the model echoing back the
  // current step would double-increment and skip the next ramp level.
  switch (requestedStep) {
    case 'presence':
      return 'STEP=presence\n'
          "hint: Stay with the patient. Short, warm, present-tense, "
          "'I'm right here with you' / 'I'm here'. Don't problem-solve yet, "
          "just anchor.";
    case 'reflect':
      return 'STEP=reflect\n'
          "hint: Stay alongside the patient with concrete acknowledgment, "
          "not therapy-mirror. Use short present-tense lines: 'That's a "
          "lot.' / 'Yeah.' / 'I'm right here.' / 'Heavy day.'. DO NOT use "
          "'It sounds like...', 'I hear that you're...', or name the feeling "
          "for them, that's clinical and banned. Still no problem-solving; "
          "just stay with them.";
    case 'caregiver':
      return _caregiverStep(caregiverPhone, caregiverName, attachments);
    default:
      break;
  }

  final step = state.advance();
  switch (step) {
    case 0:
      return 'STEP=presence\n'
          "hint: Stay with the patient. Short, warm, present-tense, "
          "'I'm right here with you' / 'I'm here'. Don't problem-solve yet, "
          "just anchor.";
    case 1:
      return 'STEP=reflect\n'
          "hint: Stay alongside the patient with concrete acknowledgment, "
          "not therapy-mirror. Use short present-tense lines: 'That's a "
          "lot.' / 'Yeah.' / 'I'm right here.' / 'Heavy day.'. DO NOT use "
          "'It sounds like...', 'I hear that you're...', or name the feeling "
          "for them, that's clinical and banned. Still no problem-solving; "
          "just stay with them.";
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
      "call. Do NOT say 'I'm calling now' / 'calling them' / 'dialling', "
      "the call only happens when the patient taps the button. Phrase: "
      "\"Here's $nameForPrompt's number. Would you like to call?\"";
}
