import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// Result of detecting a single face in an image.
class DetectedFaceResult {
  final int x1, y1, x2, y2;
  final double score;

  /// 5 key landmarks for ArcFace alignment: left eye, right eye, nose, left mouth, right mouth.
  final List<math.Point<double>>? landmarks;

  DetectedFaceResult({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.score,
    this.landmarks,
  });

  List<double> get boundingBox => [x1.toDouble(), y1.toDouble(), x2.toDouble(), y2.toDouble()];

  double get area => (x2 - x1).toDouble() * (y2 - y1).toDouble();
}

/// Face detector using Google ML Kit.
///
/// Replaces InsightFace SCRFD from the Python pipeline. Returns bounding boxes
/// and landmarks for alignment before ArcFace embedding.
class ZekraFaceDetector {
  late final _detector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: true,
      enableContours: false,
      performanceMode: FaceDetectorMode.accurate,
      // Bumped from 0.03 (Phase 4 default) — at 3% of frame ML Kit surfaces
      // noise boxes and occasionally returns overlapping detections for the
      // same face, which the downstream pipeline then turns into two
      // FaceDetectionEntity rows / two cluster members for one person.
      // 0.15 still catches portrait subjects comfortably.
      minFaceSize: 0.15,
    ),
  );

  /// Detect all faces in an image file.
  Future<List<DetectedFaceResult>> detect(String imagePath) async {
    final inputImage = InputImage.fromFilePath(imagePath);
    final faces = await _detector.processImage(inputImage);
    debugPrint('ZekraFaceDetector: ML Kit returned ${faces.length} faces for $imagePath');

    return faces.map((face) {
      final bbox = face.boundingBox;
      final landmarks = _extractLandmarks(face);

      return DetectedFaceResult(
        x1: bbox.left.round(),
        y1: bbox.top.round(),
        x2: bbox.right.round(),
        y2: bbox.bottom.round(),
        score: face.trackingId != null ? 1.0 : 0.9,
        landmarks: landmarks,
      );
    }).toList();
  }

  /// Detect the largest face in an image.
  Future<DetectedFaceResult?> detectLargest(String imagePath) async {
    final faces = await detect(imagePath);
    if (faces.isEmpty) return null;
    return faces.reduce((a, b) => a.area > b.area ? a : b);
  }

  /// Extract 5-point landmarks for ArcFace alignment.
  List<math.Point<double>>? _extractLandmarks(Face face) {
    final leftEye = face.landmarks[FaceLandmarkType.leftEye];
    final rightEye = face.landmarks[FaceLandmarkType.rightEye];
    final nose = face.landmarks[FaceLandmarkType.noseBase];
    final leftMouth = face.landmarks[FaceLandmarkType.leftMouth];
    final rightMouth = face.landmarks[FaceLandmarkType.rightMouth];

    if (leftEye == null || rightEye == null || nose == null ||
        leftMouth == null || rightMouth == null) {
      return null;
    }

    return [
      math.Point(leftEye.position.x.toDouble(), leftEye.position.y.toDouble()),
      math.Point(rightEye.position.x.toDouble(), rightEye.position.y.toDouble()),
      math.Point(nose.position.x.toDouble(), nose.position.y.toDouble()),
      math.Point(leftMouth.position.x.toDouble(), leftMouth.position.y.toDouble()),
      math.Point(rightMouth.position.x.toDouble(), rightMouth.position.y.toDouble()),
    ];
  }

  void dispose() => _detector.close();
}
