import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Post-hackathon split (2026-05-19): the gemma bundle and the face embedder
/// now live in separate HF repos. The original v0.1.0-hackathon bundle
/// (`amaniee/zekra-memory-assistant`) is left untouched as the submission
/// artifact; new training runs publish to the dedicated repos below.
///
/// Why split: the gemma bundle updates per training run (GB-scale, frequent
/// revs); the face embedder updates rarely (83 MB, stable across runs).
/// Separate repos = independent cadence + independent README/versioning.
const _hfGemmaBase =
    'https://huggingface.co/amaniee/zekra-care-companion-model/resolve/main';
const _hfFaceBase =
    'https://huggingface.co/amaniee/zekra-face-embedder/resolve/main';

/// Files the app fetches on first launch when the local copy is missing.
class ModelAsset {
  final String label;
  final String repoBase;
  final String remoteFilename;
  final String localFilename;
  final int approxBytes;

  const ModelAsset({
    required this.label,
    required this.repoBase,
    required this.remoteFilename,
    required this.localFilename,
    required this.approxBytes,
  });

  String get url => '$repoBase/$remoteFilename';
}

const gemmaBundleAsset = ModelAsset(
  label: 'Care companion',
  repoBase: _hfGemmaBase,
  remoteFilename: 'model.litertlm',
  localFilename: 'model.litertlm',
  approxBytes: 5443417752,
);

const arcfaceAsset = ModelAsset(
  label: 'Face recognizer',
  repoBase: _hfFaceBase,
  remoteFilename: 'arcface_zekra_r50_fp16.onnx',
  localFilename: 'arcface_zekra_r50_fp16.onnx',
  approxBytes: 87224320,
);

/// Snapshot the splash screen renders. One source of truth for all four
/// concurrent states: idle, downloading, ready, failed.
@immutable
class ModelDownloadStatus {
  final List<ModelAsset> pending;
  final ModelAsset? current;
  final int bytesDownloaded;
  final int totalBytes;
  final bool ready;
  final Object? error;

  const ModelDownloadStatus({
    this.pending = const [],
    this.current,
    this.bytesDownloaded = 0,
    this.totalBytes = 0,
    this.ready = false,
    this.error,
  });

  double get fraction => totalBytes == 0 ? 0 : bytesDownloaded / totalBytes;

  static const idle = ModelDownloadStatus();
  static const success = ModelDownloadStatus(ready: true);
}

/// Resolves to a file in the app's documents directory. Downloads from HF
/// if missing. Atomic — writes to `<name>.partial` and renames on success.
class ModelDownloader {
  ModelDownloader({required this.docsPath, http.Client? client})
      : _client = client ?? http.Client();

  final String docsPath;
  final http.Client _client;

  final ValueNotifier<ModelDownloadStatus> status =
      ValueNotifier(ModelDownloadStatus.idle);

  /// Ensures `assets` are present under `docsPath`. Returns the resolved path
  /// of each (in the same order) once all are on disk.
  Future<List<String>> ensure(List<ModelAsset> assets) async {
    final missing = <ModelAsset>[];
    final resolved = <String>[];
    for (final asset in assets) {
      final path = '$docsPath/${asset.localFilename}';
      resolved.add(path);
      final file = File(path);
      if (!file.existsSync() || file.lengthSync() == 0) {
        missing.add(asset);
      }
    }

    if (missing.isEmpty) {
      status.value = ModelDownloadStatus.success;
      return resolved;
    }

    status.value = ModelDownloadStatus(pending: List.unmodifiable(missing));

    try {
      for (final asset in missing) {
        await _downloadOne(asset);
      }
      status.value = ModelDownloadStatus.success;
    } catch (e) {
      status.value = ModelDownloadStatus(
        pending: List.unmodifiable(missing),
        error: e,
      );
      rethrow;
    }

    return resolved;
  }

  Future<void> _downloadOne(ModelAsset asset) async {
    final finalPath = '$docsPath/${asset.localFilename}';
    final partialPath = '$finalPath.partial';

    // Retry loop with resume — xethub's CDN regularly drops the TLS connection
    // partway through a 5 GB GET. Without resume, every drop wipes the partial
    // and restarts from byte 0; over a real mobile radio that never finishes.
    const maxAttempts = 8;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        await _attemptDownload(asset, partialPath);
        await File(partialPath).rename(finalPath);
        return;
      } catch (e) {
        final partialSize = await _safeSize(partialPath);
        debugPrint(
          'ModelDownloader: attempt $attempt/$maxAttempts failed at '
          '${(partialSize / 1024 / 1024).toStringAsFixed(1)} MB — $e',
        );
        if (attempt == maxAttempts) rethrow;
        // Exponential-ish backoff, capped at 15s.
        final delaySeconds = (attempt * 2).clamp(2, 15);
        await Future<void>.delayed(Duration(seconds: delaySeconds));
      }
    }
  }

  Future<void> _attemptDownload(ModelAsset asset, String partialPath) async {
    final partialFile = File(partialPath);
    final existing = partialFile.existsSync() ? partialFile.lengthSync() : 0;

    debugPrint(
      'ModelDownloader: GET ${asset.url} '
      '(resume from ${(existing / 1024 / 1024).toStringAsFixed(1)} MB)',
    );
    final request = http.Request('GET', Uri.parse(asset.url));
    if (existing > 0) {
      request.headers['Range'] = 'bytes=$existing-';
    }
    final response = await _client.send(request);

    // 200 = server ignored Range (e.g. redirect to a new signed URL that
    // doesn't honor it) — start over. 206 = partial content, append.
    final ok = response.statusCode == 200 || response.statusCode == 206;
    if (!ok) {
      throw HttpException(
        'HF returned ${response.statusCode} for ${asset.remoteFilename}',
        uri: Uri.parse(asset.url),
      );
    }

    var downloaded = existing;
    var total = existing + (response.contentLength ?? asset.approxBytes);
    if (response.statusCode == 200 && existing > 0) {
      // Server didn't honor the range — discard the partial and restart.
      debugPrint('ModelDownloader: server returned 200 to ranged GET — restarting');
      partialFile.deleteSync();
      downloaded = 0;
      total = response.contentLength ?? asset.approxBytes;
    }

    status.value = ModelDownloadStatus(
      pending: status.value.pending,
      current: asset,
      bytesDownloaded: downloaded,
      totalBytes: total,
    );

    final sink = partialFile.openWrite(
      mode: response.statusCode == 206 ? FileMode.append : FileMode.write,
    );
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        downloaded += chunk.length;
        status.value = ModelDownloadStatus(
          pending: status.value.pending,
          current: asset,
          bytesDownloaded: downloaded,
          totalBytes: total,
        );
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    debugPrint(
      'ModelDownloader: streamed ${asset.localFilename} → '
      '${(downloaded / 1024 / 1024).toStringAsFixed(1)} MB total',
    );
  }

  Future<int> _safeSize(String path) async {
    try {
      final f = File(path);
      return await f.exists() ? await f.length() : 0;
    } catch (_) {
      return 0;
    }
  }

  void dispose() {
    status.dispose();
    _client.close();
  }
}
