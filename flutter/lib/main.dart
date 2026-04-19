import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'objectbox.g.dart';
import 'services/gemma_service.dart';
import 'ui/caregiver/manage_tab.dart';
import 'ui/patient/chat_tab.dart';
import 'ui/patient/identify_tab.dart';
import 'ui/patient/today_tab.dart';
import 'ui/shared/theme.dart';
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

  runApp(const ProviderScope(child: ZekraApp()));
}

class ZekraApp extends StatelessWidget {
  const ZekraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zekra',
      debugShowCheckedModeBanner: false,
      theme: zekraTheme(),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentTab = 0;
  bool _modelLoading = false;
  String? _modelStatus;

  @override
  void initState() {
    super.initState();
    _initializeServices();
  }

  Future<void> _initializeServices() async {
    setState(() {
      _modelLoading = true;
      _modelStatus = 'Loading models...';
    });

    // Report face embedder status
    final arcfaceReady = faceEmbedder.isReady;
    final statusParts = <String>[];

    if (arcfaceReady) {
      statusParts.add('Face model loaded');
    } else {
      statusParts.add('Face model not found');
    }

    // Try Gemma — load from device documents dir
    final gemmaPath = '$appDocumentsPath/$gemmaModelFilename';
    try {
      if (File(gemmaPath).existsSync()) {
        await gemmaService.initialize(modelPath: gemmaPath);
        statusParts.add('AI model ready');
      } else {
        debugPrint('Gemma model not found at $gemmaPath');
        debugPrint('Push via: adb push model.litertlm /sdcard/Download/');
        statusParts.add('AI model not found');
      }
    } catch (e) {
      debugPrint('Gemma init: $e');
      statusParts.add('AI offline');
    }

    setState(() {
      _modelLoading = false;
      _modelStatus = statusParts.join(' · ');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          // Model status banner
          if (_modelLoading || (_modelStatus != null && !gemmaService.isReady))
            _ModelStatusBanner(
              loading: _modelLoading,
              message: _modelStatus ?? '',
            ),
          // Tab content
          Expanded(
            child: IndexedStack(
              index: _currentTab,
              children: const [
                IdentifyTab(),
                ChatTab(),
                TodayTab(),
                ManageTab(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (i) => setState(() => _currentTab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.camera_alt, size: 32), label: 'Identify'),
          NavigationDestination(icon: Icon(Icons.chat_bubble, size: 32), label: 'Chat'),
          NavigationDestination(icon: Icon(Icons.today, size: 32), label: 'Today'),
          NavigationDestination(icon: Icon(Icons.people, size: 32), label: 'Manage'),
        ],
      ),
    );
  }
}

class _ModelStatusBanner extends StatelessWidget {
  final bool loading;
  final String message;
  const _ModelStatusBanner({required this.loading, required this.message});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: loading ? colors.primaryContainer : colors.surfaceContainerHighest,
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            if (loading) ...[
              SizedBox(
                width: 16, height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
              ),
              const SizedBox(width: 12),
            ] else ...[
              Icon(Icons.info_outline, size: 18, color: colors.onSurfaceVariant),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
