// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin PhotosMixin on _ZekraStoreBoxes {
  int putPhoto(PhotoEntity photo) => photoBox.put(photo);

  PhotoEntity? getPhotoByUid(String uid) =>
      photoBox.query(PhotoEntity_.uid.equals(uid)).build().findFirst();

  List<PhotoEntity> listPhotos() => photoBox.getAll();

  // Sync (and no txn wrap): the c55a24d version bundled face + memory +
  // photo writes into one txn and went async to do file IO outside it. The
  // only caller — photo_action_sheet — was a fire-and-forget that didn't
  // await, so the dialog popped before the commit landed and entityChanges
  // missed the listening screen. Pre-c55a24d shape is enough; orphan thumbs
  // on disk are cheap and the reset path nukes them anyway.
  void deletePhoto(String uid) {
    final photo = getPhotoByUid(uid);
    if (photo == null) return;
    // Query faces directly by relation — more reliable than the @Backlink
    // ToMany which requires the entity to be fully attached and can miss
    // faces if the lazy-load hasn't been triggered yet.
    final faces = faceBox
        .query(FaceDetectionEntity_.photo.equals(photo.obxId))
        .build()
        .find();
    final deletedFaceUids = {for (final f in faces) f.uid};
    for (final face in faces) {
      faceBox.remove(face.obxId);
    }
    photoBox.remove(photo.obxId);
    // Clear primaryFaceUid on any person whose avatar was one of the deleted
    // faces — otherwise the person card keeps showing a stale thumbnail.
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
