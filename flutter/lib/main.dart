import 'dart:async';
import 'dart:convert'; // ignore: unused_import — exposed for DDS test harness
import 'dart:io';

import 'package:flutter/material.dart';
// ignore: unused_import — re-exposed for scripts/macos_chat_harness.py
import 'package:flutter_gemma/flutter_gemma.dart' show Message;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:path_provider/path_provider.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'agent/chat_flow.dart';
import 'agent/prompt_loader.dart';
import 'agent/prompts.dart';
import 'agent/tools.dart';
// ignore: unused_import — re-exposed for scripts/macos_chat_harness.py
import 'agent/validation.dart' show augmentIfRecoverableFailure, sanitizeToolResult;
import 'auth/app_mode.dart';
// ignore: unused_import — re-exposed for scripts/macos_chat_harness.py
import 'data/demo_seed.dart';
import 'data/patient_profile_repository.dart';
import 'data/zekra_store.dart';
import 'models/entities.dart'; // ignore: unused_import — re-exposed for DDS harness
import 'objectbox.g.dart';
import 'services/gemma_service.dart';
import 'services/llm_service.dart';
import 'services/notification_service.dart';
import 'ui/patient/dose_due_screen.dart';
import 'ui/shared/theme.dart';
import 'ui/shell/splash_screen.dart';
import 'vision/face_embedder.dart';

late final Store objectboxStore;
late final ZekraStore zekraStore;
final LlmService gemmaService = GemmaService();
final faceEmbedder = FaceEmbedder();

late final ChatAgent chatAgent;

/// Test-only `HelpProtocolState` reachable from the macOS DDS harness for
/// scenarios that drive `dispatchTool` directly. New scenarios should drive
/// `chatAgent.send` and reset its `helpState` field instead.
final HelpProtocolState testHelpState = HelpProtocolState();

late final Future<void> modelsReadyFuture;

late final String appDocumentsPath;

final navigatorKey = GlobalKey<NavigatorState>();

const gemmaModelFilename = 'model.litertlm';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await PromptLoader.instance.warmUp();

  // ZEKRA_OBJECTBOX_DIR lets the harness pool run multiple Flutter instances
  // side-by-side with their own store dirs; otherwise they corrupt each
  // other's lock files. ZEKRA_NO_GEMMA=1 skips Gemma load for non-LLM probes.
  final dir = await getApplicationDocumentsDirectory();
  appDocumentsPath = dir.path;
  final objectboxDirOverride = Platform.environment['ZEKRA_OBJECTBOX_DIR'];
  final storeDir = objectboxDirOverride ?? '${dir.path}/zekra-objectbox';
  objectboxStore = await openStore(directory: storeDir);
  debugPrint('ObjectBox store opened at $storeDir');

  zekraStore = ZekraStore(objectboxStore);

  // Idempotent backfill for sibling rows written before eager closure landed.
  zekraStore.backfillSiblingClosure();

  chatAgent = ChatAgent(
    store: zekraStore,
    gemma: gemmaService,
  );

  // flutter_local_notifications.zonedSchedule defaults to UTC, which skews
  // dose times by the local offset.
  tz_data.initializeTimeZones();
  try {
    final localName = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(localName));
  } catch (e) {
    debugPrint('Falling back to UTC for timezone: $e');
  }

  await NotificationService.instance.initialize(navigatorKey);
  NotificationService.instance.onTap = (context, uid) {
    navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => DoseDueScreen(reminderUid: uid),
      ),
    );
  };

  // Warm-up chains after modelsReadyFuture so the splash doesn't pay its cost.
  modelsReadyFuture = Future.wait<void>([
    _loadArcFace(),
    _loadGemma(dir.path),
  ]).then((_) {});
  unawaited(modelsReadyFuture.then((_) => _warmUpGemma()));

  final coldTapPayload = await NotificationService.instance.consumeLaunchPayload();

  runApp(
    ProviderScope(
      overrides: [
        zekraStoreProvider.overrideWithValue(zekraStore),
      ],
      child: ZekraApp(coldTapPayload: coldTapPayload),
    ),
  );
}

Future<void> _loadArcFace() async {
  try {
    await faceEmbedder.ensureInitialized();
  } catch (e) {
    debugPrint('ArcFace init failed (ignored): $e');
  }
}

Future<void> _loadGemma(String docsPath) async {
  if (Platform.environment['ZEKRA_NO_GEMMA'] == '1') {
    debugPrint('ZEKRA_NO_GEMMA=1 → skipping LLM init (non-LLM probe mode)');
    return;
  }
  try {
    final gemmaPath = '$docsPath/$gemmaModelFilename';
    if (!File(gemmaPath).existsSync()) {
      debugPrint('Gemma model not found at $gemmaPath');
      return;
    }
    await gemmaService.initialize(modelPath: gemmaPath);
  } catch (e) {
    debugPrint('Gemma init failed (ignored): $e');
  }
}

Future<void> _warmUpGemma() async {
  try {
    final profile = PatientProfileRepository(zekraStore).get();
    final preferred = profile?.preferredName ?? '';
    final patientName = preferred.isNotEmpty ? preferred : (profile?.name ?? '');
    await gemmaService.startSession(
      systemInstruction: buildSystemPrompt(
        now: DateTime.now(),
        patientName: patientName,
        patientDescription: profile?.description ?? '',
        homeAddress: profile?.homeAddress ?? '',
      ),
      tools: buildZekraTools(),
    );
    final stopwatch = Stopwatch()..start();
    await gemmaService.send('Hi');
    debugPrint('GemmaService: warm-up done in ${stopwatch.elapsedMilliseconds}ms');
  } catch (e) {
    debugPrint('GemmaService: warm-up failed (ignored): $e');
  }
}

class ZekraApp extends ConsumerWidget {
  final String? coldTapPayload;

  const ZekraApp({super.key, this.coldTapPayload});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(appModeProvider);
    // Theme lives on MaterialApp so pushed routes + root-overlay dialogs
    // inherit the right palette across mode switches.
    return MaterialApp(
      title: 'Zekra',
      debugShowCheckedModeBanner: false,
      theme: mode == AppMode.caregiver ? adminTheme() : patientTheme(),
      navigatorKey: navigatorKey,
      home: SplashScreen(coldTapPayload: coldTapPayload),
    );
  }
}
