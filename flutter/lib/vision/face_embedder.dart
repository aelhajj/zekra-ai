import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:onnxruntime/onnxruntime.dart';
import 'package:uuid/uuid.dart';

import 'face_detector.dart';
import 'math_utils.dart' as vec;
export 'math_utils.dart' show l2Normalize, dot;

/// One face detected in a photo, ready to be persisted as a FaceDetection entity.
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

/// ArcFace model asset path. Bundle the ONNX file at this location.
const arcfaceAssetPath = 'assets/models/w600k_r50.onnx';

/// Face embedding client — detect, align, embed via ML Kit + ONNX Runtime ArcFace.
///
/// Pipeline: image -> ML Kit detection -> crop + resize 112x112 -> ArcFace ONNX -> 512-dim.
///
/// The ONNX session is loaded lazily on first call and reused.
class FaceEmbedder {
  final ZekraFaceDetector _detector = ZekraFaceDetector();
  static const _uuid = Uuid();

  OrtSession? _session;
  bool _initialized = false;

  /// Whether the ArcFace ONNX model is loaded and ready.
  bool get isReady => _session != null;

  /// Initialize the ONNX Runtime environment and load the ArcFace model.
  ///
  /// Can be called from an asset path (bundled) or a file path (downloaded).
  Future<void> _ensureInitialized() async {
    if (_initialized) return;

    OrtEnv.instance.init();

    final sessionOptions = OrtSessionOptions()
      ..setIntraOpNumThreads(2)
      ..setSessionGraphOptimizationLevel(GraphOptimizationLevel.ortEnableAll);

    try {
      // Try loading from bundled assets first
      final rawAsset = await rootBundle.load(arcfaceAssetPath);
      final bytes = rawAsset.buffer.asUint8List();
      _session = OrtSession.fromBuffer(bytes, sessionOptions);
      debugPrint('ArcFace ONNX model loaded from assets');
      debugPrint('  Inputs: ${_session!.inputNames}');
      debugPrint('  Outputs: ${_session!.outputNames}');
    } catch (e) {
      debugPrint('ArcFace model not found in assets: $e');
      debugPrint('Bundle the model at $arcfaceAssetPath to enable face embedding.');
      // Don't rethrow — the embedder degrades gracefully (returns null)
    }

    _initialized = true;
  }

  /// Load model from a file path (e.g. downloaded to app documents dir).
  Future<void> initializeFromFile(String modelPath) async {
    if (_session != null) return;

    OrtEnv.instance.init();

    final sessionOptions = OrtSessionOptions()
      ..setIntraOpNumThreads(2)
      ..setSessionGraphOptimizationLevel(GraphOptimizationLevel.ortEnableAll);

    final file = File(modelPath);
    if (!file.existsSync()) {
      debugPrint('ArcFace model file not found: $modelPath');
      return;
    }

    _session = OrtSession.fromFile(file, sessionOptions);
    _initialized = true;
    debugPrint('ArcFace ONNX model loaded from $modelPath');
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

      await _saveThumbnail(imagePath, face, thumbnailPath);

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
  /// Steps: read image -> crop face bbox -> resize to 112x112 ->
  ///        convert to NCHW float32 [-1, 1] -> ONNX inference -> L2-normalize.
  Future<List<double>?> _embedFace(String imagePath, DetectedFaceResult face) async {
    await _ensureInitialized();
    if (_session == null) return null;

    // Read raw image bytes and decode to get pixel data
    final imageFile = File(imagePath);
    if (!imageFile.existsSync()) return null;

    final imageBytes = await imageFile.readAsBytes();

    // Decode image, crop face, resize to 112x112, and get RGB pixels
    // Uses the `image` package for format-agnostic decoding
    final rgbPixels = await _cropAndResize(imageBytes, face);
    if (rgbPixels == null) return null;

    // Convert HWC uint8 RGB -> NCHW float32 normalized to [-1, 1]
    const h = 112, w = 112, c = 3;
    final inputData = Float32List(1 * c * h * w);

    for (var ch = 0; ch < c; ch++) {
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final srcIdx = (y * w + x) * c + ch; // HWC index
          final dstIdx = ch * h * w + y * w + x; // CHW index
          inputData[dstIdx] = (rgbPixels[srcIdx] - 127.5) / 127.5;
        }
      }
    }

    // Create input tensor [1, 3, 112, 112]
    final inputTensor = OrtValueTensor.createTensorWithDataList(
      inputData,
      [1, 3, 112, 112],
    );

    // Run inference
    final runOptions = OrtRunOptions();
    final inputName = _session!.inputNames.first;

    try {
      final outputs = await _session!.runAsync(
        runOptions,
        {inputName: inputTensor},
      );

      if (outputs == null || outputs.isEmpty || outputs[0] == null) return null;

      // Output shape [1, 512] -> List<List<double>>
      final rawOutput = outputs[0]!.value;
      List<double> embedding;

      if (rawOutput is List<List<double>>) {
        embedding = rawOutput[0];
      } else if (rawOutput is List) {
        embedding = rawOutput.cast<double>();
      } else {
        return null;
      }

      // L2-normalize
      final normalized = vec.l2Normalize(embedding);

      // Release native resources
      for (final output in outputs) {
        output?.release();
      }

      return normalized;
    } finally {
      inputTensor.release();
      runOptions.release();
    }
  }

  /// Crop face region from image bytes and resize to 112x112 RGB.
  ///
  /// Returns 112*112*3 = 37632 bytes in HWC RGB order, or null on failure.
  Future<Uint8List?> _cropAndResize(Uint8List imageBytes, DetectedFaceResult face) async {
    // Use compute() to avoid blocking the UI thread
    return compute(_cropAndResizeIsolate, _CropParams(imageBytes, face.boundingBox));
  }

  /// Crop a face region from an image and save as a thumbnail file.
  Future<void> _saveThumbnail(
    String imagePath,
    DetectedFaceResult face,
    String outputPath,
  ) async {
    try {
      final imageBytes = await File(imagePath).readAsBytes();
      final thumbnail = await compute(
        _cropThumbnailIsolate,
        _CropParams(imageBytes, face.boundingBox),
      );
      if (thumbnail != null) {
        await File(outputPath).writeAsBytes(thumbnail);
      } else {
        await File(imagePath).copy(outputPath);
      }
    } catch (_) {
      // Best-effort thumbnail — fall back to full image copy
      try {
        await File(imagePath).copy(outputPath);
      } catch (_) {}
    }
  }

  void dispose() {
    _detector.dispose();
    _session?.release();
    if (_initialized) {
      OrtEnv.instance.release();
    }
  }
}

// ─── Isolate crop helper ──────────────────────────────────────────────────

class _CropParams {
  final Uint8List imageBytes;
  final List<double> boundingBox;
  _CropParams(this.imageBytes, this.boundingBox);
}

/// Decode, crop face bbox with margin, and resize to 112x112 RGB in an isolate.
///
/// Returns 112*112*3 = 37632 bytes in HWC RGB order, or null on failure.
/// Uses the `image` package for format-agnostic decoding + bilinear resize.
Uint8List? _cropAndResizeIsolate(_CropParams params) {
  try {
    final decoded = img.decodeImage(params.imageBytes);
    if (decoded == null) return null;

    final bbox = params.boundingBox;
    final x1Raw = bbox[0];
    final y1Raw = bbox[1];
    final x2Raw = bbox[2];
    final y2Raw = bbox[3];

    // Add 20% margin around the face for better ArcFace accuracy
    final bboxWidth = x2Raw - x1Raw;
    final bboxHeight = y2Raw - y1Raw;
    final marginX = bboxWidth * 0.2;
    final marginY = bboxHeight * 0.2;

    final x1 = (x1Raw - marginX).clamp(0, decoded.width - 1).toInt();
    final y1 = (y1Raw - marginY).clamp(0, decoded.height - 1).toInt();
    final x2 = (x2Raw + marginX).clamp(1, decoded.width).toInt();
    final y2 = (y2Raw + marginY).clamp(1, decoded.height).toInt();

    final cropWidth = x2 - x1;
    final cropHeight = y2 - y1;
    if (cropWidth <= 0 || cropHeight <= 0) return null;

    final cropped = img.copyCrop(decoded, x: x1, y: y1, width: cropWidth, height: cropHeight);
    final resized = img.copyResize(cropped, width: 112, height: 112, interpolation: img.Interpolation.linear);

    // Convert to HWC RGB uint8
    const size = 112 * 112 * 3;
    final pixels = Uint8List(size);
    for (var y = 0; y < 112; y++) {
      for (var x = 0; x < 112; x++) {
        final pixel = resized.getPixel(x, y);
        final idx = (y * 112 + x) * 3;
        pixels[idx] = pixel.r.toInt();
        pixels[idx + 1] = pixel.g.toInt();
        pixels[idx + 2] = pixel.b.toInt();
      }
    }

    return pixels;
  } catch (_) {
    return null;
  }
}

/// Crop face bbox from image and encode as JPEG thumbnail in an isolate.
Uint8List? _cropThumbnailIsolate(_CropParams params) {
  try {
    final decoded = img.decodeImage(params.imageBytes);
    if (decoded == null) return null;

    final bbox = params.boundingBox;
    final bboxWidth = bbox[2] - bbox[0];
    final bboxHeight = bbox[3] - bbox[1];
    final marginX = bboxWidth * 0.3;
    final marginY = bboxHeight * 0.3;

    final x1 = (bbox[0] - marginX).clamp(0, decoded.width - 1).toInt();
    final y1 = (bbox[1] - marginY).clamp(0, decoded.height - 1).toInt();
    final x2 = (bbox[2] + marginX).clamp(1, decoded.width).toInt();
    final y2 = (bbox[3] + marginY).clamp(1, decoded.height).toInt();

    final cropWidth = x2 - x1;
    final cropHeight = y2 - y1;
    if (cropWidth <= 0 || cropHeight <= 0) return null;

    final cropped = img.copyCrop(decoded, x: x1, y: y1, width: cropWidth, height: cropHeight);
    // Resize thumbnail to reasonable display size
    final maxDim = cropWidth > cropHeight ? cropWidth : cropHeight;
    final targetSize = maxDim > 200 ? 200 : maxDim;
    final resized = img.copyResize(cropped,
        width: cropWidth >= cropHeight ? targetSize : -1,
        height: cropHeight > cropWidth ? targetSize : -1,
        interpolation: img.Interpolation.linear);

    return Uint8List.fromList(img.encodeJpg(resized, quality: 85));
  } catch (_) {
    return null;
  }
}
