import 'dart:convert'; // ignore: unused_import — exposed for DDS test harness
import 'dart:io';

import 'package:flutter/material.dart';
// Re-exposed for scripts/macos_chat_harness.py — the harness needs `Message`
// in main.dart's library scope to construct the replay list for
// `gemmaService.compactHistory`. Production code goes through ChatAgent,
// which imports flutter_gemma directly.
import 'package:flutter_gemma/flutter_gemma.dart' show Message; // ignore: unused_import
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:path_provider/path_provider.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'agent/chat_flow.dart';
import 'agent/prompts.dart';
import 'agent/tools.dart';
import 'auth/app_mode.dart';
// Both of these imports exist to expose symbols (seedDemoFamily, MedLogEntity,
// EventEntity, ...) to the macOS DDS test harness in
// scripts/macos_chat_harness.py via the package:zekra/main.dart library scope.
// Production code in main.dart doesn't reference them directly.
import 'data/demo_seed.dart'; // ignore: unused_import
import 'data/patient_profile_repository.dart';
import 'data/zekra_store.dart';
import 'models/entities.dart'; // ignore: unused_import
import 'objectbox.g.dart';
import 'services/gemma_service.dart';
import 'services/hf_remote_service.dart';
import 'services/llm_service.dart';
import 'services/notification_service.dart';
import 'ui/patient/dose_due_screen.dart';
import 'ui/shared/theme.dart';
import 'ui/shell/splash_screen.dart';
import 'vision/face_embedder.dart';

// ─── Global singletons ─────────────────────────────────────────────────────
// Initialized in main(), used by UI via direct import.
// These could be Riverpod providers but that adds ceremony for singletons
// that never change after startup.

/// Selects the LLM backend at compile time:
///   `--dart-define ZEKRA_LLM=hf` → cloud Gemma 4 31B via HF Inference
///   anything else (default)       → on-device flutter_gemma + LiteRT-LM
///
/// HF mode also reads `--dart-define HF_TOKEN=...` (compile-time secret per
/// `project_flutter_dart_define_secrets`). Optional overrides:
/// `ZEKRA_HF_MODEL`, `ZEKRA_HF_PROVIDER`.
const _llmBackend = String.fromEnvironment('ZEKRA_LLM', defaultValue: 'local');
const _hfToken = String.fromEnvironment('HF_TOKEN', defaultValue: '');
const _hfModel = String.fromEnvironment(
  'ZEKRA_HF_MODEL',
  defaultValue: 'google/gemma-4-31B-it',
);
const _hfProvider = String.fromEnvironment(
  'ZEKRA_HF_PROVIDER',
  defaultValue: 'deepinfra',
);

LlmService _buildLlmService() {
  if (_llmBackend == 'hf') {
    if (_hfToken.isEmpty) {
      throw StateError(
        'ZEKRA_LLM=hf requires --dart-define HF_TOKEN=<token>. '
        'Add HF_TOKEN to flutter/dart_defines.env or pass via deploy_pixel.sh.',
      );
    }
    debugPrint('LLM backend: HF Inference ($_hfModel via $_hfProvider)');
    return HfRemoteService(
      token: _hfToken,
      model: _hfModel,
      provider: _hfProvider,
    );
  }
  debugPrint('LLM backend: on-device flutter_gemma');
  return GemmaService();
}

late final Store objectboxStore;
late final ZekraStore zekraStore;
final LlmService gemmaService = _buildLlmService();
final faceEmbedder = FaceEmbedder();

/// Process-wide [ChatAgent]. One instance shared by the patient chat tab and
/// the macOS DDS harness in `scripts/macos_chat_harness.py`, so harness runs
/// exercise the production code path (compact, timeout, validation) instead
/// of bypassing it via direct `gemmaService.send` calls.
///
/// Per-session context — `identifyFromCamera`, `caregiverPhone`,
/// `currentLocation`, `distanceFromHomeKm`, `toolOverrides` — is set on this
/// instance by whoever's driving it (chat tab on initState, harness per
/// scenario). The agent itself stays UI-agnostic.
///
/// Initialized in [main] right after the ObjectBox store opens so anything
/// importing [chatAgent] can rely on it being non-null. Until first
/// [ChatAgent.send], the underlying Gemma session may not exist yet — chat
/// tab calls `gemmaService.startSession` lazily.
late final ChatAgent chatAgent;

/// Test-only `HelpProtocolState` reachable from the macOS DDS harness in
/// `scripts/macos_chat_harness.py`. Pre-dates the global [chatAgent] and is
/// kept for scenarios that drive `dispatchTool` directly (the unmigrated
/// path). New scenarios should drive `chatAgent.send` and reset its
/// `helpState` field instead.
final HelpProtocolState testHelpState = HelpProtocolState();

/// App documents directory path, set in main().
late final String appDocumentsPath;

/// Single navigator key shared by [MaterialApp] and the notification tap
/// handler so notifications can route into the running app.
final navigatorKey = GlobalKey<NavigatorState>();

/// Model filenames — push to device documents dir via adb.
const arcfaceModelFilename = 'w600k_r50.onnx';
const gemmaModelFilename = 'model.litertlm';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Open ObjectBox store. ZEKRA_OBJECTBOX_DIR env var lets the harness pool
  // run multiple Flutter instances side-by-side, each with its own store dir
  // (otherwise they all hit ~/Documents/zekra-objectbox/ and corrupt each
  // other's lock files). ZEKRA_NO_GEMMA=1 skips the slow Gemma load when the
  // harness only needs ObjectBox + dispatchTool (e.g. the HF teacher path).
  final dir = await getApplicationDocumentsDirectory();
  appDocumentsPath = dir.path;
  final objectboxDirOverride = Platform.environment['ZEKRA_OBJECTBOX_DIR'];
  final storeDir = objectboxDirOverride ?? '${dir.path}/zekra-objectbox';
  objectboxStore = await openStore(directory: storeDir);
  debugPrint('ObjectBox store opened at $storeDir');

  // One ZekraStore wrapper for the whole process. ChatAgent, the Riverpod
  // override, and any direct lookups all share this instance — so writes
  // through any path register with the same ObjectBox observer registry.
  // Multiple wrappers were technically equivalent (Store.box<T>() returns
  // the same Box per type) but made the data flow harder to follow when
  // debugging chat-write → UI-rebuild propagation.
  zekraStore = ZekraStore(objectboxStore);

  // One-shot backfill for sibling rows written before eager closure landed.
  // Idempotent — newly-closed groups already on disk produce zero writes.
  zekraStore.backfillSiblingClosure();

  // Process-wide ChatAgent. UI + harness share this instance so harness runs
  // exercise the production compact/timeout/validation path.
  chatAgent = ChatAgent(
    store: zekraStore,
    gemma: gemmaService,
  );

  // Timezone — required by flutter_local_notifications.zonedSchedule. Default
  // for the timezone package is UTC, which would skew dose times by the local
  // offset; flutter_timezone gets the device's IANA zone.
  tz_data.initializeTimeZones();
  try {
    final localName = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(localName));
  } catch (e) {
    debugPrint('Falling back to UTC for timezone: $e');
  }

  // Notifications — register channel, request POST_NOTIFICATIONS, wire tap
  // handler into the global navigator.
  await NotificationService.instance.initialize(navigatorKey);
  NotificationService.instance.onTap = (context, uid) {
    navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => DoseDueScreen(reminderUid: uid),
      ),
    );
  };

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

  // Load the LLM. On-device needs the .litertlm; HF mode is a no-op init +
  // straight to warm-up. Failure is non-blocking — patient mode can still
  // run without the LLM; chat tile will surface an error then.
  final gemmaPath = '${dir.path}/$gemmaModelFilename';
  final skipGemma = Platform.environment['ZEKRA_NO_GEMMA'] == '1';
  if (skipGemma) {
    debugPrint('ZEKRA_NO_GEMMA=1 → skipping LLM init (HF harness mode)');
  } else if (gemmaService is HfRemoteService) {
    try {
      await gemmaService.initialize();
      await _warmUpGemma();
    } catch (e) {
      debugPrint('HF init/warm-up failed: $e');
    }
  } else if (File(gemmaPath).existsSync()) {
    try {
      await gemmaService.initialize(modelPath: gemmaPath);
      // Boot-time warm-up: start the real session with the patient's prompt
      // and fire one tiny turn so kernel JIT + systemInstruction prefill
      // happen during splash, not on the user's first message. The "Hi"
      // exchange stays in the KV cache for the session's lifetime — one
      // short turn is a fair trade for fast first response. chat_tab's
      // `_ensureSession` short-circuits on `hasSession` so it reuses this.
      await _warmUpGemma();
    } catch (e) {
      debugPrint('Gemma init failed: $e');
    }
  } else {
    debugPrint('Gemma model not found at $gemmaPath');
  }

  // If launched cold by tapping a notification, route to DoseDueScreen on
  // the first frame.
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

/// Pre-roll the Gemma chat: real systemInstruction, real tools, one throwaway
/// turn so the GPU kernels are JIT'd and the system prompt is already in the
/// KV cache before the patient types. Failure is non-fatal — chat_tab will
/// just start a fresh session on first message and pay the cold cost there.
Future<void> _warmUpGemma() async {
  try {
    final profile = PatientProfileRepository(zekraStore).get();
    final patientName = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : (profile?.name ?? '');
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
    // Theme lives at MaterialApp so pushed routes + dialogs (built in the root
    // overlay, above ZekraShell) inherit the right palette. Without this,
    // anything navigated to from caregiver mode renders in the patient's
    // green theme — see feedback_caregiver_theme_propagation.
    return MaterialApp(
      title: 'Zekra',
      debugShowCheckedModeBanner: false,
      theme: mode == AppMode.caregiver ? adminTheme() : patientTheme(),
      navigatorKey: navigatorKey,
      home: SplashScreen(coldTapPayload: coldTapPayload),
    );
  }
}
