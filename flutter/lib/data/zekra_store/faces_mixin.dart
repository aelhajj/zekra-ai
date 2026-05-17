// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin FacesMixin on _ZekraStoreBoxes {
  int putFaceDetection(FaceDetectionEntity face) => faceBox.put(face);

  FaceDetectionEntity? getFaceByUid(String uid) =>
      faceBox.query(FaceDetectionEntity_.uid.equals(uid)).build().findFirst();

  /// When `labeledOnly` is true we oversample (`topK * 10`) before filtering.
  /// Otherwise unlabeled faces from the current ingest batch win every slot
  /// (closer to the query than any labeled face) and the post-filter empties
  /// the result — hit every time re-ingesting an already-known photo.
  List<ObjectWithScore<FaceDetectionEntity>> searchFaces(
    List<double> queryEmbedding, {
    int topK = 3,
    bool labeledOnly = true,
  }) {
    final searchK = labeledOnly ? topK * 10 : topK;
    final query = faceBox
        .query(FaceDetectionEntity_.embedding.nearestNeighborsF32(queryEmbedding, searchK))
        .build();
    try {
      final results = query.findWithScores();
      if (!labeledOnly) return results;
      return results
          .where((r) => r.object.person.targetId != 0)
          .take(topK)
          .toList();
    } finally {
      query.close();
    }
  }

  List<FaceDetectionEntity> facesForPhoto(String photoUid) {
    final photo = photoBox.query(PhotoEntity_.uid.equals(photoUid)).build().findFirst();
    if (photo == null) return [];
    return photo.faces.toList();
  }

  void deleteFace(int obxId) => faceBox.remove(obxId);
}
