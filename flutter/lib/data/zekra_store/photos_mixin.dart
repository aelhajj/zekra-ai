// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin PhotosMixin on _ZekraStoreBoxes {
  int putPhoto(PhotoEntity photo) => photoBox.put(photo);

  PhotoEntity? getPhotoByUid(String uid) =>
      photoBox.query(PhotoEntity_.uid.equals(uid)).build().findFirst();

  List<PhotoEntity> listPhotos() => photoBox.getAll();

  Future<void> deletePhoto(String uid) async {
    final filesToDelete = <String>[];
    store.runInTransaction(TxMode.write, () {
      final photo = getPhotoByUid(uid);
      if (photo == null) return;
      // Drop face detections before the photo row — otherwise HNSW keeps
      // matching the orphaned embedding to a now-photo-less person.
      for (final face in photo.faces.toList()) {
        if (face.thumbnailPath.isNotEmpty) {
          filesToDelete.add(face.thumbnailPath);
        }
        faceBox.remove(face.obxId);
      }
      // Memories pointing at this photo would otherwise hold a dangling ToOne
      // target and the patient memory view would render a broken Image.file.
      final referencingMemories = memoryBox
          .query(MemoryEntity_.photo.equals(photo.obxId))
          .build()
          .find();
      for (final memory in referencingMemories) {
        memory.photo.target = null;
        memoryBox.put(memory);
      }
      filesToDelete.add(photo.filePath);
      photoBox.remove(photo.obxId);
    });
    for (final path in filesToDelete) {
      try {
        await File(path).delete();
      } catch (_) {
        // Best-effort: file already gone or platform refused.
      }
    }
  }
}
