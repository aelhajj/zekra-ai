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
import 'auth/settings_repository.dart';
// ignore: unused_import — re-exposed for scripts/macos_chat_harness.py
import 'data/demo_seed.dart';
import 'data/patient_profile_repository.dart';
import 'data/zekra_store.dart';
import 'models/entities.dart'; // ignore: unused_import — re-exposed for DDS harness
import 'objectbox.g.dart';
import 'services/gemma_service.dart';
import 'services/llm_service.dart';
import 'services/model_downloader.dart';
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

late final ModelDownloader modelDownloader;

late final String appDocumentsPath;

final navigatorKey = GlobalKey<NavigatorState>();

const gemmaModelFilename = 'model.litertlm';

/// Debug builds only — set `--dart-define=ZEKRA_SEED_DEMO=true` to auto-load
/// the Canadian sample family on first launch (no-op if any non-SELF Person
/// already exists). Use for probing builds where the device starts empty.
const bool zekraSeedDemo =
    bool.fromEnvironment('ZEKRA_SEED_DEMO', defaultValue: false);

/// Debug builds only — set `--dart-define=ZEKRA_SEED_POOL=<name>` to wipe the
/// people graph + meds + reminders + events_today and re-seed from the named
/// entry in `assets/seed_pool.json` on every launch. Used by the variant-
/// rotation probe sweep to give each batch a different patient profile
/// (Elias, Margaret, Aisha, Akira) without rebuilding by hand.
const String zekraSeedPool =
    String.fromEnvironment('ZEKRA_SEED_POOL', defaultValue: '');

/// Debug builds only — set `--dart-define=ZEKRA_BOOT_TO_CHAT=1` to push the
/// ChatTab on top of the patient home immediately after first frame, so
/// adb-driven probing doesn't bounce through tile taps. Mic does NOT
/// auto-engage in this mode — the harness types via `adb input text` and
/// the mic would swallow it.
const bool zekraBootToChat =
    bool.fromEnvironment('ZEKRA_BOOT_TO_CHAT', defaultValue: false);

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

  // Idempotent merge of duplicate PersonEntity rows. Three Person-creator call
  // sites lack a name-lookup guard, so the same human can end up as multiple
  // rows. Groups of 1 are no-ops, so safe to run on every boot.
  zekraStore.dedupePeopleByName();

  // Remove face rows whose photo was deleted but whose ObjectBox row survived
  // due to the unreliable @Backlink lazy-load in the old deletePhoto path.
  zekraStore.purgeOrphanFaces();

  chatAgent = ChatAgent(
    store: zekraStore,
    gemma: gemmaService,
  );

  // Seed chatAgent with caregiver fields at boot. Previously these were only
  // set when chat_tab.dart mounted; pool driver bypasses that screen, so the
  // empty-phone fallback would fire and leak internals to the patient.
  final _bootProfile = PatientProfileRepository(zekraStore).get();
  if (_bootProfile != null) {
    chatAgent.caregiverPhone = _bootProfile.caregiverPhone;
    chatAgent.caregiverName = _bootProfile.caregiverName;
  }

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

  // First launch fetches both models from HF. Subsequent launches resolve
  // instantly because the files survive `adb install -r`.
  modelDownloader = ModelDownloader(docsPath: dir.path);
  modelsReadyFuture = _ensureModelsAndLoad(dir.path);
  unawaited(modelsReadyFuture.then((_) => _warmUpGemma()));
  if (zekraSeedDemo) {
    unawaited(modelsReadyFuture.then((_) => _maybeSeedDemoFamily()));
  }
  // File-based seed lets the probe sweep rotate 100+ profiles without
  // rebuilding the APK. Harness writes the profile name to /sdcard/...txt
  // (which lives in shared storage and is readable from the app's sandbox
  // via MediaStore as of Android 11 — but we use Environment.externalStorage
  // path which still works for debug APKs).
  final profileFromFile = _readSeedProfileFile();
  final profileName = profileFromFile.isNotEmpty
      ? profileFromFile
      : zekraSeedPool;
  if (profileName.isNotEmpty) {
    // Seed BEFORE Gemma init so the home screen routes to the patient
    // shell (not onboarding) the moment the first frame paints, and so a
    // hung Gemma load doesn't leave the device on Step-1-of-6 onboarding.
    // The seed only touches ObjectBox + the bundled assets/seed_pool.json
    // — neither depends on the LLM.
    await _seedFromPool(profileName);
  }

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

Future<void> _ensureModelsAndLoad(String docsPath) async {
  final skipGemma = Platform.environment['ZEKRA_NO_GEMMA'] == '1';
  final overrideGemma = Platform.environment['ZEKRA_MODEL_PATH']?.trim();
  final assetsToFetch = <ModelAsset>[arcfaceAsset];
  if (!skipGemma && (overrideGemma == null || overrideGemma.isEmpty)) {
    assetsToFetch.add(gemmaBundleAsset);
  }
  try {
    await modelDownloader.ensure(assetsToFetch);
  } catch (e) {
    debugPrint('ModelDownloader: $e');
    // Surface to splash via status notifier; the splash retry button calls
    // back into ensure(). Fall through so the app still boots even if a
    // model is missing — face / chat features degrade gracefully.
  }
  await Future.wait<void>([
    _loadArcFace(docsPath),
    _loadGemma(docsPath),
  ]);
}

Future<void> _loadArcFace(String docsPath) async {
  try {
    await faceEmbedder.ensureInitialized(
      modelPath: '$docsPath/${arcfaceAsset.localFilename}',
    );
  } catch (e) {
    debugPrint('ArcFace init failed (ignored): $e');
  }
}

/// Reads the profile name written by the probe harness between rotations,
/// so we don't rebuild the APK 100 times. Resolution order:
///   1. `ZEKRA_SEED_POOL` runtime env var — pool-runner sets this per
///      instance at `flutter run` spawn time, so each macOS pool member can
///      seed a different profile despite sharing `$appDocumentsPath`.
///   2. `<ZEKRA_OBJECTBOX_DIR>/../zekra-pool-profile.txt` — per-instance
///      file inside the pool's isolated dir, written by the runner before
///      each scenario for rotation without a respawn.
///   3. `<app_docs>/zekra-pool-profile.txt` — single-instance / Android path.
///   4. `/sdcard/Android/data/com.zekra.zekra/files/zekra-pool-profile.txt`
///      — Android external-files fallback for adb-driven rotations.
/// Returns '' if no source has a non-empty value.
String _readSeedProfileFile() {
  // Runtime env wins: this is how the macOS FlutterPool rotates profiles
  // per instance (compile-time `String.fromEnvironment` is fixed at build).
  final envProfile = Platform.environment['ZEKRA_SEED_POOL']?.trim() ?? '';
  if (envProfile.isNotEmpty) {
    debugPrint('Seed profile from env ZEKRA_SEED_POOL → $envProfile');
    return envProfile;
  }
  final candidates = <String>[];
  final objectboxDir = Platform.environment['ZEKRA_OBJECTBOX_DIR'];
  if (objectboxDir != null && objectboxDir.isNotEmpty) {
    // Sit next to the pool instance dir, not inside the objectbox dir itself
    // (so wiping objectbox doesn't drop the seed file).
    final parent = File(objectboxDir).parent.path;
    candidates.add('$parent/zekra-pool-profile.txt');
  }
  candidates.add('$appDocumentsPath/zekra-pool-profile.txt');
  candidates.add('/sdcard/Android/data/com.zekra.zekra/files/zekra-pool-profile.txt');
  for (final path in candidates) {
    try {
      final f = File(path);
      if (!f.existsSync()) continue;
      final s = f.readAsStringSync().trim();
      if (s.isNotEmpty) {
        debugPrint('Seed profile from file: $path → $s');
        return s;
      }
    } catch (_) {
      continue;
    }
  }
  return '';
}

Future<void> _seedFromPool(String name) async {
  try {
    final summary = await seedFromPoolAsset(store: zekraStore, name: name);
    // AppMode treats `settings.pinHash.isEmpty` as first-launch and routes
    // to onboarding even when the patient profile exists. For seeded probe
    // builds we need to bypass that — set a placeholder PIN so the home
    // screen lands on the patient shell on the very first frame.
    final settings = SettingsRepository(zekraStore);
    if (settings.get() == null || settings.get()!.pinHash.isEmpty) {
      settings.setPin('0000');
      debugPrint(
        'ZEKRA_SEED_POOL=$name: set placeholder PIN 0000 so app skips onboarding',
      );
    }
    debugPrint(
      'ZEKRA_SEED_POOL=$name: seeded ${summary.people} people, '
      '${summary.relationships} relationships, ${summary.memories} memories, '
      '${summary.medSchedules} med schedules, ${summary.reminders} reminders, '
      '${summary.events} events',
    );
  } catch (e) {
    debugPrint('ZEKRA_SEED_POOL=$name: failed — $e');
  }
}

Future<void> _maybeSeedDemoFamily() async {
  try {
    final summary = await seedDemoFamily(zekraStore, embedder: faceEmbedder);
    debugPrint(
      'ZEKRA_SEED_DEMO: seeded ${summary.people} people, '
      '${summary.relationships} relationships, ${summary.memories} memories, '
      '${summary.photos} photos, ${summary.faces} faces',
    );
  } on DemoSeedRefused catch (e) {
    debugPrint('ZEKRA_SEED_DEMO: skipped — $e');
  } catch (e) {
    debugPrint('ZEKRA_SEED_DEMO: failed — $e');
  }
}

Future<void> _loadGemma(String docsPath) async {
  if (Platform.environment['ZEKRA_NO_GEMMA'] == '1') {
    debugPrint('ZEKRA_NO_GEMMA=1 → skipping LLM init (non-LLM probe mode)');
    return;
  }
  try {
    // ZEKRA_MODEL_PATH overrides the default ~/Documents/model.litertlm —
    // lets each pool instance load a different bundle for parallel export
    // testing without symlink conflicts.
    final overridePath = Platform.environment['ZEKRA_MODEL_PATH']?.trim();
    final gemmaPath = (overridePath != null && overridePath.isNotEmpty)
        ? overridePath
        : '$docsPath/$gemmaModelFilename';
    if (!File(gemmaPath).existsSync()) {
      debugPrint('Gemma model not found at $gemmaPath');
      return;
    }
    debugPrint('GemmaService: loading bundle $gemmaPath');
    await gemmaService.initialize(modelPath: gemmaPath);
  } catch (e) {
    debugPrint('Gemma init failed (ignored): $e');
  }
}

Future<void> _warmUpGemma() async {
  try {
    final profile = PatientProfileRepository(zekraStore).get();
    final patientName = profile?.name ?? '';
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
    final isCaregiver = mode == AppMode.caregiver;
    return MaterialApp(
      title: 'Zekra',
      debugShowCheckedModeBanner: false,
      theme: isCaregiver ? adminTheme() : patientTheme(),
      darkTheme: isCaregiver ? adminThemeDark() : patientThemeDark(),
      themeMode: ThemeMode.system,
      navigatorKey: navigatorKey,
      home: SplashScreen(coldTapPayload: coldTapPayload),
    );
  }
}
