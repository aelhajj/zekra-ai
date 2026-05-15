import '../../../models/entities.dart';
import '../../../models/relation_types.dart';
import '../../../vision/relations.dart';

List<PhotoEntity> resolvePersonPhotos(PersonEntity person) {
  final seen = <String>{};
  final photos = <PhotoEntity>[];
  // 1) Photos where ArcFace pinned a face to this person.
  for (final face in person.faceDetections) {
    final photo = face.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    photos.add(photo);
  }
  // 2) Photos attached to memories the caregiver tagged this person in —
  //    covers the case where the embedder missed them but the caregiver said
  //    "yes, she's in this one" via the Add someone chip.
  for (final memory in person.memories) {
    final photo = memory.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    photos.add(photo);
  }
  photos.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
  return photos;
}

List<String> atomicEdgeLabels(PersonEntity person, RelationGraphSnapshot g) {
  final labels = <String>[];
  for (final edge in g.relationships) {
    final fromUid = edge.fromPerson.target?.uid;
    final toUid = edge.toPerson.target?.uid;
    if (fromUid == null || toUid == null) continue;
    if (fromUid != person.uid && toUid != person.uid) continue;

    final type = edge.relationType;
    if (type == RelationType.parent) {
      if (fromUid == person.uid) {
        labels.add('parent of ${g.peopleByUid[toUid]?.name ?? toUid}');
      } else {
        labels.add('child of ${g.peopleByUid[fromUid]?.name ?? fromUid}');
      }
    } else if (RelationType.symmetric.contains(type)) {
      if (fromUid != person.uid) continue;
      labels.add('$type of ${g.peopleByUid[toUid]?.name ?? toUid}');
    } else {
      final otherUid = fromUid == person.uid ? toUid : fromUid;
      labels.add('$type — ${g.peopleByUid[otherUid]?.name ?? otherUid}');
    }
  }
  return labels;
}
