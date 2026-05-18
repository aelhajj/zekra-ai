import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Public HF repo holding both shipping artifacts. Anonymous reads — no token.
const _hfRepoBase =
    'https://huggingface.co/amaniee/zekra-memory-assistant/resolve/main';

/// Files the app fetches on first launch when the local copy is missing.
class ModelAsset {
  final String label;
  final String remoteFilename;
  final String localFilename;
  final int approxBytes;

  const ModelAsset({
    required this.label,
    required this.remoteFilename,
    required this.localFilename,
    required this.approxBytes,
  });

  String get url => '$_hfRepoBase/$remoteFilename';
}

const gemmaBundleAsset = ModelAsset(
  label: 'Care companion',
  remoteFilename: 'model-dyn-wi8-afp32.litertlm',
  localFilename: 'model.litertlm',
  approxBytes: 5443417752,
);

const arcfaceAsset = ModelAsset(
  label: 'Face recognizer',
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
    final partialFile = File(partialPath);
    if (partialFile.existsSync()) {
      partialFile.deleteSync();
    }

    debugPrint('ModelDownloader: GET ${asset.url}');
    final request = http.Request('GET', Uri.parse(asset.url));
    final response = await _client.send(request);

    if (response.statusCode != 200) {
      throw HttpException(
        'HF returned ${response.statusCode} for ${asset.remoteFilename}',
        uri: Uri.parse(asset.url),
      );
    }

    final total = response.contentLength ?? asset.approxBytes;
    var downloaded = 0;
    status.value = ModelDownloadStatus(
      pending: status.value.pending,
      current: asset,
      bytesDownloaded: 0,
      totalBytes: total,
    );

    final sink = partialFile.openWrite();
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

    await partialFile.rename(finalPath);
    debugPrint(
      'ModelDownloader: saved ${asset.localFilename} '
      '(${(downloaded / 1024 / 1024).toStringAsFixed(1)} MB)',
    );
  }

  void dispose() {
    status.dispose();
    _client.close();
  }
}
