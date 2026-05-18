import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime/onnxruntime.dart';
import 'package:uuid/uuid.dart';

import 'face_detector.dart';
import 'math_utils.dart' as vec;
export 'math_utils.dart' show l2Normalize, dot;

/// ArcFace canonical template for 112x112 aligned face (InsightFace standard).
/// Order: leftEye, rightEye, nose, leftMouth, rightMouth.
const _arcfaceTemplate = <List<double>>[
  [38.2946, 51.6963],
  [73.5318, 51.5014],
  [56.0252, 71.7366],
  [41.5493, 92.3655],
  [70.7299, 92.2041],
];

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

/// ML Kit detection + ArcFace ONNX embedding. Lazy session init.
class FaceEmbedder {
  final ZekraFaceDetector _detector = ZekraFaceDetector();
  static const _uuid = Uuid();

  OrtSession? _session;
  bool _initialized = false;

  bool get isReady => _session != null;

  /// NNAPI / CoreML / XNNPACK can fail at session-creation on some driver
  /// combinations — fall back gracefully so we never crash when acceleration
  /// is unavailable.
  OrtSessionOptions _buildSessionOptions() {
    final sessionOptions = OrtSessionOptions()
      ..setIntraOpNumThreads(Platform.numberOfProcessors)
      ..setSessionGraphOptimizationLevel(GraphOptimizationLevel.ortEnableAll);

    if (Platform.isAndroid) {
      try {
        sessionOptions.appendNnapiProvider(NnapiFlags.useFp16);
        debugPrint('ArcFace: NNAPI provider enabled (fp16)');
      } catch (e) {
        debugPrint('ArcFace: NNAPI unavailable, trying XNNPACK: $e');
        try {
          sessionOptions.appendXnnpackProvider();
          debugPrint('ArcFace: XNNPACK provider enabled');
        } catch (e2) {
          debugPrint('ArcFace: XNNPACK unavailable, falling back to CPU: $e2');
        }
      }
    } else if (Platform.isIOS) {
      try {
        sessionOptions.appendCoreMLProvider(CoreMLFlags.useNone);
        debugPrint('ArcFace: CoreML provider enabled');
      } catch (e) {
        debugPrint('ArcFace: CoreML unavailable, falling back to CPU: $e');
      }
    }

    return sessionOptions;
  }

  /// Idempotent — safe to call eagerly at startup and lazily from `_embedFace`.
  /// `modelPath` points at the ONNX file on disk (fetched from HF on first
  /// launch). Missing file → `_session` stays null and `embed()` returns null.
  Future<void> ensureInitialized({required String modelPath}) async {
    if (_initialized) return;

    OrtEnv.instance.init();

    final sessionOptions = _buildSessionOptions();

    try {
      final file = File(modelPath);
      if (!file.existsSync()) {
        debugPrint('ArcFace ONNX missing at $modelPath');
      } else {
        final bytes = await file.readAsBytes();
        _session = OrtSession.fromBuffer(bytes, sessionOptions);
        debugPrint('ArcFace ONNX loaded from $modelPath');
        debugPrint('  Inputs: ${_session!.inputNames}');
        debugPrint('  Outputs: ${_session!.outputNames}');
      }
    } catch (e) {
      debugPrint('ArcFace init failed: $e');
    }

    _initialized = true;
  }

  /// Embed the largest face. Returns 512-dim L2-normalized vector, or null.
  Future<List<double>?> embed(String imagePath) async {
    final face = await _detector.detectLargest(imagePath);
    if (face == null) return null;
    final imageFile = File(imagePath);
    if (!imageFile.existsSync()) return null;
    final imageBytes = await imageFile.readAsBytes();
    return _embedFace(imageBytes, face);
  }

  Future<List<DetectedFace>> detectAll(
    String imagePath,
    String photoId,
    String thumbnailDir,
  ) async {
    final faces = await _detector.detect(imagePath);
    if (faces.isEmpty) return [];

    final dir = Directory(thumbnailDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final imageFile = File(imagePath);
    if (!imageFile.existsSync()) return [];
    // Read image bytes ONCE per photo — pass the same buffer to every
    // per-face embed + thumbnail isolate. Saves N decode passes per face.
    final imageBytes = await imageFile.readAsBytes();

    final detected = <DetectedFace>[];

    for (final face in faces) {
      if (face.area <= 0) continue;

      final faceId = 'fd_${_uuid.v4().substring(0, 12)}';
      final thumbnailPath = '$thumbnailDir/$faceId.jpg';

      await _saveThumbnail(imageBytes, imagePath, face, thumbnailPath);

      final embedding = await _embedFace(imageBytes, face);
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

  Future<List<double>?> _embedFace(Uint8List imageBytes, DetectedFaceResult face) async {
    // Eager init from main.dart already ran; no lazy retry path needed.
    if (_session == null) return null;

    final rgbPixels = await _cropAndResize(imageBytes, face);
    if (rgbPixels == null) return null;

    // HWC uint8 RGB → NCHW float32 normalized to [-1, 1].
    const h = 112, w = 112, c = 3;
    final inputData = Float32List(1 * c * h * w);

    for (var ch = 0; ch < c; ch++) {
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final srcIdx = (y * w + x) * c + ch;
          final dstIdx = ch * h * w + y * w + x;
          inputData[dstIdx] = (rgbPixels[srcIdx] - 127.5) / 127.5;
        }
      }
    }

    final inputTensor = OrtValueTensor.createTensorWithDataList(
      inputData,
      [1, 3, 112, 112],
    );

    final runOptions = OrtRunOptions();
    final inputName = _session!.inputNames.first;

    try {
      final outputs = await _session!.runAsync(
        runOptions,
        {inputName: inputTensor},
      );

      if (outputs == null || outputs.isEmpty || outputs[0] == null) return null;

      final rawOutput = outputs[0]!.value;
      List<double> embedding;

      if (rawOutput is List<List<double>>) {
        embedding = rawOutput[0];
      } else if (rawOutput is List) {
        embedding = rawOutput.cast<double>();
      } else {
        return null;
      }

      final normalized = vec.l2Normalize(embedding);

      for (final output in outputs) {
        output?.release();
      }

      return normalized;
    } finally {
      inputTensor.release();
      runOptions.release();
    }
  }

  /// 5-point landmark similarity transform to the ArcFace canonical template
  /// (matches InsightFace `norm_crop`). Falls back to bbox crop when landmarks
  /// are absent — ArcFace accuracy drops noticeably on the bbox path.
  Future<Uint8List?> _cropAndResize(Uint8List imageBytes, DetectedFaceResult face) async {
    final landmarks = face.landmarks;
    if (landmarks != null && landmarks.length == 5) {
      final landmarkList = landmarks.map((p) => [p.x, p.y]).toList();
      return compute(_alignAndResizeIsolate, _AlignParams(imageBytes, landmarkList));
    }
    return compute(_cropAndResizeIsolate, _CropParams(imageBytes, face.boundingBox));
  }

  Future<void> _saveThumbnail(
    Uint8List imageBytes,
    String fallbackSourcePath,
    DetectedFaceResult face,
    String outputPath,
  ) async {
    try {
      final thumbnail = await compute(
        _cropThumbnailIsolate,
        _CropParams(imageBytes, face.boundingBox),
      );
      if (thumbnail != null) {
        await File(outputPath).writeAsBytes(thumbnail);
      } else {
        await File(fallbackSourcePath).copy(outputPath);
      }
    } catch (e, st) {
      // Loud-fail: leaving FaceDetectionEntity.thumbnailPath pointing at a
      // non-existent file would silently render a broken Image.file later.
      debugPrint('Zekra: thumbnail write failed for $outputPath: $e\n$st');
      try {
        await File(fallbackSourcePath).copy(outputPath);
      } catch (e2) {
        debugPrint('Zekra: thumbnail fallback copy also failed: $e2');
      }
    }
  }

  void dispose() {
    _detector.dispose();
    _session?.release();
    // OrtEnv is process-wide — releasing it would break any other ONNX
    // consumer in this isolate. Leave it alive.
  }
}

class _CropParams {
  final Uint8List imageBytes;
  final List<double> boundingBox;
  _CropParams(this.imageBytes, this.boundingBox);
}

class _AlignParams {
  final Uint8List imageBytes;
  /// 5 points: leftEye, rightEye, nose, leftMouth, rightMouth.
  final List<List<double>> landmarks;
  _AlignParams(this.imageBytes, this.landmarks);
}

/// Solve 2D similarity transform `src → dst` (closed-form least squares).
/// Returns `[a, b, tx, ty]` where `x' = a*x - b*y + tx`, `y' = b*x + a*y + ty`.
List<double> _solveSimilarity(List<List<double>> src, List<List<double>> dst) {
  final n = src.length;
  double sx = 0, sy = 0, dx = 0, dy = 0;
  for (var i = 0; i < n; i++) {
    sx += src[i][0]; sy += src[i][1];
    dx += dst[i][0]; dy += dst[i][1];
  }
  sx /= n; sy /= n; dx /= n; dy /= n;

  double s2 = 0, p1 = 0, p2 = 0;
  for (var i = 0; i < n; i++) {
    final scx = src[i][0] - sx;
    final scy = src[i][1] - sy;
    final dcx = dst[i][0] - dx;
    final dcy = dst[i][1] - dy;
    s2 += scx * scx + scy * scy;
    p1 += scx * dcx + scy * dcy;
    p2 += scx * dcy - scy * dcx;
  }
  final a = p1 / s2;
  final b = p2 / s2;
  final tx = dx - a * sx + b * sy;
  final ty = dy - b * sx - a * sy;
  return [a, b, tx, ty];
}

/// Bilinear inverse-map warp of `src` to 112x112 RGB.
Uint8List _warpBilinear(img.Image src, List<double> transform) {
  final a = transform[0];
  final b = transform[1];
  final tx = transform[2];
  final ty = transform[3];

  final det = a * a + b * b;
  final ia = a / det;
  final ib = b / det;
  final iTx = -(a * tx + b * ty) / det;
  final iTy = (b * tx - a * ty) / det;

  const size = 112 * 112 * 3;
  final pixels = Uint8List(size);
  final srcW = src.width;
  final srcH = src.height;

  for (var v = 0; v < 112; v++) {
    for (var u = 0; u < 112; u++) {
      final x = ia * u + ib * v + iTx;
      final y = -ib * u + ia * v + iTy;

      final idx = (v * 112 + u) * 3;
      if (x < 0 || y < 0 || x > srcW - 1 || y > srcH - 1) {
        pixels[idx] = 0;
        pixels[idx + 1] = 0;
        pixels[idx + 2] = 0;
        continue;
      }

      final x0 = x.floor();
      final y0 = y.floor();
      final x1 = math.min(x0 + 1, srcW - 1);
      final y1 = math.min(y0 + 1, srcH - 1);
      final fx = x - x0;
      final fy = y - y0;

      final p00 = src.getPixel(x0, y0);
      final p10 = src.getPixel(x1, y0);
      final p01 = src.getPixel(x0, y1);
      final p11 = src.getPixel(x1, y1);

      final w00 = (1 - fx) * (1 - fy);
      final w10 = fx * (1 - fy);
      final w01 = (1 - fx) * fy;
      final w11 = fx * fy;

      pixels[idx] = (p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11).round().clamp(0, 255);
      pixels[idx + 1] = (p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11).round().clamp(0, 255);
      pixels[idx + 2] = (p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11).round().clamp(0, 255);
    }
  }
  return pixels;
}

Uint8List? _alignAndResizeIsolate(_AlignParams params) {
  try {
    final decoded = img.decodeImage(params.imageBytes);
    if (decoded == null) return null;

    final transform = _solveSimilarity(params.landmarks, _arcfaceTemplate);
    return _warpBilinear(decoded, transform);
  } catch (_) {
    return null;
  }
}

/// Returns 112*112*3 = 37632 bytes in HWC RGB order, or null on failure.
Uint8List? _cropAndResizeIsolate(_CropParams params) {
  try {
    final decoded = img.decodeImage(params.imageBytes);
    if (decoded == null) return null;

    final bbox = params.boundingBox;
    final x1Raw = bbox[0];
    final y1Raw = bbox[1];
    final x2Raw = bbox[2];
    final y2Raw = bbox[3];

    // 20% margin around the face for ArcFace accuracy.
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
