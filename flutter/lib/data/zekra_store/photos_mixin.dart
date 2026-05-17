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
    // Drop face detections before the photo row — otherwise HNSW keeps
    // matching the orphaned embedding to a now-photo-less person.
    for (final face in photo.faces.toList()) {
      faceBox.remove(face.obxId);
    }
    photoBox.remove(photo.obxId);
  }
}
