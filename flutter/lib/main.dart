import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'data/zekra_store.dart';
import 'objectbox.g.dart';
import 'services/gemma_service.dart';
import 'ui/shared/theme.dart';
import 'ui/shell/zekra_shell.dart';
import 'vision/face_embedder.dart';

// ─── Global singletons ─────────────────────────────────────────────────────
// Initialized in main(), used by UI via direct import.
// These could be Riverpod providers but that adds ceremony for singletons
// that never change after startup.

late final Store objectboxStore;
final gemmaService = GemmaService();
final faceEmbedder = FaceEmbedder();

/// App documents directory path, set in main().
late final String appDocumentsPath;

/// Model filenames — push to device documents dir via adb.
const arcfaceModelFilename = 'w600k_r50.onnx';
const gemmaModelFilename = 'model.litertlm';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Open ObjectBox store
  final dir = await getApplicationDocumentsDirectory();
  appDocumentsPath = dir.path;
  objectboxStore = await openStore(directory: '${dir.path}/zekra-objectbox');

  // Load ArcFace model if present in documents dir
  final arcfacePath = '${dir.path}/$arcfaceModelFilename';
  if (File(arcfacePath).existsSync()) {
    debugPrint('ArcFace model found at $arcfacePath');
    await faceEmbedder.initializeFromFile(arcfacePath);
  } else {
    debugPrint('ArcFace model not found at $arcfacePath');
    debugPrint('Push it via: adb push w600k_r50.onnx /sdcard/Download/');
    debugPrint('Then copy from Downloads in the app.');
  }

  // Load Gemma if present (non-blocking failure — patient mode can still run
  // without the LLM; chat tile will surface an error then).
  final gemmaPath = '${dir.path}/$gemmaModelFilename';
  if (File(gemmaPath).existsSync()) {
    try {
      await gemmaService.initialize(modelPath: gemmaPath);
    } catch (e) {
      debugPrint('Gemma init failed: $e');
    }
  } else {
    debugPrint('Gemma model not found at $gemmaPath');
  }

  runApp(
    ProviderScope(
      overrides: [
        zekraStoreProvider.overrideWithValue(ZekraStore(objectboxStore)),
      ],
      child: const ZekraApp(),
    ),
  );
}

class ZekraApp extends StatelessWidget {
  const ZekraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zekra',
      debugShowCheckedModeBanner: false,
      theme: patientTheme(),
      home: const ZekraShell(),
    );
  }
}
