import 'dart:io';
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import 'face_detector.dart';

/// One face detected in a photo, ready to be persisted as a FaceDetection entity.
///
/// Mirrors Python's `DetectedFace` dataclass.
class DetectedFace {
  final String faceId;
  final String photoId;
  final double detectionScore;
  final List<double> boundingBox;
  final List<double> embedding;
  final String thumbnailPath;

  DetectedFace({
    required this.faceId,
    required this.photoId,
    required this.detectionScore,
    required this.boundingBox,
    required this.embedding,
    required this.thumbnailPath,
  });

  Map<String, dynamic> toJson() => {
    'face_id': faceId,
    'photo_id': photoId,
    'detection_score': detectionScore,
    'bounding_box': boundingBox,
    'embedding': embedding,
    'thumbnail_path': thumbnailPath,
  };

  factory DetectedFace.fromJson(Map<String, dynamic> json) => DetectedFace(
    faceId: json['face_id'] as String,
    photoId: json['photo_id'] as String,
    detectionScore: (json['detection_score'] as num).toDouble(),
    boundingBox: (json['bounding_box'] as List).cast<double>(),
    embedding: (json['embedding'] as List).cast<double>(),
    thumbnailPath: json['thumbnail_path'] as String,
  );
}

/// Face embedding client — detect, align, embed via ML Kit + ONNX Runtime ArcFace.
///
/// Pipeline: image → ML Kit detection → affine alignment (112x112) → ArcFace ONNX → 512-dim.
/// Mirrors Python's `FaceEmbedder` class.
///
/// The ONNX session is loaded lazily on first call and reused.
class FaceEmbedder {
  final ZekraFaceDetector _detector = ZekraFaceDetector();
  static const _uuid = Uuid();

  // ONNX session state — initialized on first embed call.
  // Actual wiring requires the ArcFace ONNX model file to be bundled.
  bool _initialized = false;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    // TODO: Load ONNX model via onnxruntime package:
    //   final session = await OrtSession.fromAsset('assets/buffalo_l.onnx');
    // Store as field for reuse.
    _initialized = true;
  }

  /// Embed the largest face in an image. Returns 512-dim vector or null.
  ///
  /// Used by the patient identify path.
  Future<List<double>?> embed(String imagePath) async {
    final face = await _detector.detectLargest(imagePath);
    if (face == null) return null;
    return _embedFace(imagePath, face);
  }

  /// Detect every face in an image, write thumbnails, return DetectedFace records.
  ///
  /// Used by the ingest pipeline's detect node.
  Future<List<DetectedFace>> detectAll(
    String imagePath,
    String photoId,
    String thumbnailDir,
  ) async {
    final faces = await _detector.detect(imagePath);
    if (faces.isEmpty) return [];

    final dir = Directory(thumbnailDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final detected = <DetectedFace>[];

    for (final face in faces) {
      if (face.area <= 0) continue;

      final faceId = 'fd_${_uuid.v4().substring(0, 12)}';
      final thumbnailPath = '$thumbnailDir/$faceId.jpg';

      // Crop and save thumbnail
      await _saveThumbnail(imagePath, face, thumbnailPath);

      // Get embedding
      final embedding = await _embedFace(imagePath, face);
      if (embedding == null) continue;

      detected.add(DetectedFace(
        faceId: faceId,
        photoId: photoId,
        detectionScore: face.score,
        boundingBox: face.boundingBox,
        embedding: embedding,
        thumbnailPath: thumbnailPath,
      ));
    }

    return detected;
  }

  /// Run ArcFace embedding on a detected face region.
  ///
  /// Steps: crop face → align to 112x112 → normalize pixels → ONNX inference → L2-normalize.
  /// TODO: Wire up actual ONNX Runtime session once model file is bundled.
  Future<List<double>?> _embedFace(String imagePath, DetectedFaceResult face) async {
    await _ensureInitialized();
    // TODO(onnx-wiring): Wire ONNX Runtime session once ArcFace model is bundled.
    // Steps: crop face bbox → affine align 112x112 → normalize pixels → ONNX run → L2-normalize.
    throw UnimplementedError(
      'ArcFace ONNX inference not yet wired. '
      'Bundle buffalo_l.onnx and initialize the OrtSession in _ensureInitialized().',
    );
  }

  /// Crop a face region from an image and save as a thumbnail file.
  ///
  /// Uses raw file bytes + simple crop coordinates. A more robust implementation
  /// would decode via `image` package for format-agnostic handling.
  Future<void> _saveThumbnail(
    String imagePath,
    DetectedFaceResult face,
    String outputPath,
  ) async {
    // For now, copy the full image as a placeholder thumbnail.
    // Proper cropping requires an image manipulation package (e.g. `image`).
    // The `image` package is pure Dart and handles JPEG encode/decode,
    // but we avoid adding it until we actually need it.
    try {
      await File(imagePath).copy(outputPath);
    } catch (_) {
      // Best-effort thumbnail.
    }
  }

  void dispose() => _detector.dispose();
}

/// L2-normalize a vector.
List<double> l2Normalize(List<double> vector) {
  var norm = 0.0;
  for (final v in vector) {
    norm += v * v;
  }
  norm = math.sqrt(norm);
  if (norm == 0) return vector;
  return [for (final v in vector) v / norm];
}

/// Cosine similarity between two L2-normalized vectors.
double cosineSimilarity(List<double> a, List<double> b) {
  var dot = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
  }
  return dot;
}
