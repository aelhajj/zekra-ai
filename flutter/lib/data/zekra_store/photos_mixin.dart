// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin PhotosMixin on _ZekraStoreBoxes {
  int putPhoto(PhotoEntity photo) => photoBox.put(photo);

  PhotoEntity? getPhotoByUid(String uid) =>
      photoBox.query(PhotoEntity_.uid.equals(uid)).build().findFirst();

  List<PhotoEntity> listPhotos() => photoBox.getAll();

  // Sync and unwrapped: callers are fire-and-forget, so we need entityChanges
  // to fire before the calling widget pops. Orphan thumbs on disk are cheap.
  void deletePhoto(String uid) {
    final photo = getPhotoByUid(uid);
    if (photo == null) return;
    // Query faces directly by relation — the @Backlink ToMany requires the
    // entity to be fully attached and can miss lazy-loaded rows.
    final faces = faceBox
        .query(FaceDetectionEntity_.photo.equals(photo.obxId))
        .build()
        .find();
    final deletedFaceUids = {for (final f in faces) f.uid};
    for (final face in faces) {
      faceBox.remove(face.obxId);
    }
    photoBox.remove(photo.obxId);
    // Clear primaryFaceUid on any person pointing at a deleted face so the
    // card doesn't render a stale thumbnail.
    if (deletedFaceUids.isEmpty) return;
    final affected = personBox
        .getAll()
        .where((p) =>
            p.primaryFaceUid != null &&
            deletedFaceUids.contains(p.primaryFaceUid))
        .toList();
    for (final person in affected) {
      person.primaryFaceUid = null;
      personBox.put(person);
    }
  }
}
