import '../../models/entities.dart';

/// Returns the thumbnail path to use as [person]'s avatar:
/// the caregiver-picked `primaryFaceUid` face when it's still tagged on
/// this person, otherwise the highest-`detectionScore` face. Null when the
/// person has no face crops — render sites fall back to `GradientAvatar`.
String? pickAvatarThumb(PersonEntity person) {
  final faces = person.faceDetections;
  if (faces.isEmpty) return null;
  final picked = person.primaryFaceUid;
  if (picked != null && picked.isNotEmpty) {
    for (final face in faces) {
      if (face.uid == picked && face.thumbnailPath.isNotEmpty) {
        return face.thumbnailPath;
      }
    }
  }
  final sorted = faces.toList()
    ..sort((a, b) => b.detectionScore.compareTo(a.detectionScore));
  final path = sorted.first.thumbnailPath;
  return path.isEmpty ? null : path;
}
