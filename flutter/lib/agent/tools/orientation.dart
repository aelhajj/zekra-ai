import '../../models/entities.dart';
import '../../vision/face_search.dart';
import '../tool_attachments.dart';
import '../tool_state.dart';

// Latest memory only — surfacing multiple memories confused the model into
// reciting all of them or picking the wrong one. Matches people.dart.
const int _maxMemoriesSurfaced = 1;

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
      "hint: Tell them where they are. If there's an `event`, name it warmly. Then offer the map home.",
    );
  } else {
    lines.add(
      "hint: Offer the map home naturally. Reassure if distance is small. Natural language, not decimals.",
    );
  }
  return lines.join('\n');
}

/// Emitted by dispatchTool before opening the camera when the family graph
/// only contains the patient, saves a useless capture + STEP=no_match dance.
String whosWithMeEmptyProfileStep() {
  return 'STEP=empty_profile\n'
      "hint: Family graph empty. Phrase as setup: 'Your family hasn't been added yet — ask your caregiver to add some people.'";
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
          "hint: Photo ID failed on our side. Apologise briefly, ask to try again. Don't say 'I don't know that person', that's a different state.";
    case IdentifyStatus.cancelled:
      return 'STEP=unavailable\n'
          'reason: cancelled\n'
          "hint: Patient closed the camera. Warm brief ack. Don't pretend you saw anyone.";
    case IdentifyStatus.noFace:
      return 'STEP=unavailable\n'
          'reason: no_face\n'
          "hint: Photo had no face. Say gently you couldn't see a face, offer to try again. Don't say 'I don't see anyone with you'.";
    case IdentifyStatus.noMatch:
      return 'STEP=no_match\n'
          "hint: Face seen but no KG match. 'I'm sorry, I don't know that person.' Warm, brief. Suggest the caregiver add them.";
    case IdentifyStatus.matched:
      final match = outcome.match!;
      final candidate = match.candidate;
      // Loose compare so a future formatting change in
      // describeRelationToSelf doesn't silently miss the self branch.
      if (match.relationship.trim().toLowerCase() == 'you') {
        return 'STEP=self\n'
            'name: ${candidate.personName}\n'
            "hint: Reply exactly: \"That's you, ${candidate.personName}.\" Nothing else.";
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
          "hint: High-confidence match. Say name + relationship warmly. Weave in one memory if listed.",
        );
      } else {
        lines.add(
          "hint: Low-confidence match. Hedge gently with the actual name + relationship. Invite confirmation.",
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
          "hint: Say \"You're not alone.\" Don't fire any tool.";
    case 'reflect':
      return 'STEP=reflect\n'
          "hint: Stay alongside, concrete present-tense ack ('That's a lot.' / 'Yeah.' / 'Heavy day.'). No therapy-mirror, no naming the feeling, no problem-solving.";
    case 'caregiver':
      return _caregiverStep(caregiverPhone, caregiverName, attachments);
    default:
      break;
  }

  final step = state.advance();
  switch (step) {
    case 0:
      return 'STEP=presence\n'
          "hint: Say \"You're not alone.\" Don't fire any tool.";
    case 1:
      return 'STEP=reflect\n'
          "hint: Stay alongside, concrete present-tense ack ('That's a lot.' / 'Yeah.' / 'Heavy day.'). No therapy-mirror, no naming the feeling, no problem-solving.";
    default:
      return _caregiverStep(caregiverPhone, caregiverName, attachments);
  }
}

String _caregiverStep(
  String? caregiverPhone,
  String? caregiverName,
  ToolAttachmentSink? attachments,
) {
  // Caregiver phone is required at onboarding — empty here means a code path
  // (pool driver, test harness) failed to seed it on ChatAgent. Don't expose
  // that to the patient; just emit the attachment shape callers expect.
  final trimmedPhone = (caregiverPhone?.trim() ?? '').isEmpty
      ? 'caregiver'
      : caregiverPhone!.trim();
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
      "hint: Say \"$nameForPrompt is one tap away.\" Don't fire any tool.";
}
