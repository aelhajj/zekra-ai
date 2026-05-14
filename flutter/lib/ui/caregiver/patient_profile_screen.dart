import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../auth/settings_repository.dart';
import '../../data/demo_seed.dart';
import '../../data/zekra_store.dart';
import '../../main.dart' show faceEmbedder;
import '../shared/theme.dart';
import '../shell/emergency_contact_form.dart';
import '../shell/patient_profile_form.dart';

// Caregiver-mode editor for the singleton PatientProfileEntity. Reuses the
// same two form widgets as onboarding so capture and edit stay in sync.
// Includes a "Change caregiver PIN" action backed by SettingsRepository.

class PatientProfileScreen extends ConsumerStatefulWidget {
  const PatientProfileScreen({super.key});

  @override
  ConsumerState<PatientProfileScreen> createState() =>
      _PatientProfileScreenState();
}

class _PatientProfileScreenState extends ConsumerState<PatientProfileScreen> {
  late PatientProfileDraft _draft;

  @override
  void initState() {
    super.initState();
    final existing = ref.read(patientProfileProvider);
    _draft = existing == null
        ? PatientProfileDraft()
        : PatientProfileDraft.fromEntity(existing);
  }

  bool get _canSave => _draft.name.trim().isNotEmpty;

  void _save() {
    ref.read(patientProfileProvider.notifier).save(_draft.toEntity());
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile saved')),
    );
  }

  Future<void> _changePin() async {
    final settings = SettingsRepository(ref.read(zekraStoreProvider));
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => _ChangePinDialog(settings: settings),
    );
  }

  Future<void> _loadDemoFamily() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Load sample family?'),
        content: const Text(
          'This adds a small demo family (Omar, Sarah, Mike, Layla, '
          'Dr. Khoury) plus example memories, two events for today, a med '
          'schedule, and a couple of reminders. Any reference photos you '
          'placed in flutter/assets/seed_family/ are embedded so face '
          'recognition works against the seeded family.\n\n'
          'Use this to preview the patient experience or to record a demo. '
          'You can clear sample data by deleting the people from the People graph.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Load'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final store = ref.read(zekraStoreProvider);
    final progressNotifier = ValueNotifier<String>('Starting…');
    final progressDialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Loading sample family'),
        content: ValueListenableBuilder<String>(
          valueListenable: progressNotifier,
          builder: (_, message, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 16),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      ),
    );

    try {
      final summary = await seedDemoFamily(
        store,
        embedder: faceEmbedder,
        onProgress: (stage) => progressNotifier.value = stage,
      );
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      await progressDialog;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sample family loaded — ${summary.people} people, '
            '${summary.memories} memories, ${summary.events} events, '
            '${summary.faces} face${summary.faces == 1 ? '' : 's'} embedded.',
          ),
        ),
      );
      setState(() {});
    } on DemoSeedRefused catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      await progressDialog;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.reason)),
      );
    } finally {
      progressNotifier.dispose();
    }
  }

  Future<void> _resetAllData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset all data?'),
        content: const Text(
          'This permanently deletes:\n'
          '• Patient profile, PIN, and settings\n'
          '• Family (people, photos, faces, relationships)\n'
          '• Memories and notes\n'
          '• Reminders, events, medication schedules, and dose logs\n'
          '• Saved places\n\n'
          'The downloaded Gemma model is kept — you will NOT need to re-download it.\n\n'
          'You will be taken back to onboarding.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset everything'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final store = ref.read(zekraStoreProvider);
    store.wipeAll();
    // Force AppModeController back to onboarding (no profile + no pinHash).
    ref.invalidate(appModeProvider);
    ref.invalidate(patientProfileProvider);
    if (!mounted) return;
    // Pop the caregiver shell so the root navigator's AppMode resolver
    // routes to the onboarding screen on the next frame.
    Navigator.of(context, rootNavigator: true)
        .popUntil((route) => route.isFirst);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('All data cleared.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patient profile'),
        actions: [
          TextButton(
            onPressed: _canSave ? _save : null,
            child: const Text('Save'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('About the patient',
              style: Theme.of(context).textTheme.titleLarge),
          gapMedium,
          PatientProfileForm(
            draft: _draft,
            onChanged: () => setState(() {}),
          ),
          gapLarge,
          Text('Caregiver',
              style: Theme.of(context).textTheme.titleLarge),
          gapMedium,
          CaregiverContactForm(
            draft: _draft,
            onChanged: () => setState(() {}),
          ),
          gapLarge,
          const Divider(),
          gapMedium,
          Text('Caregiver access', style: Theme.of(context).textTheme.titleLarge),
          gapSmall,
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Change caregiver PIN'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _changePin,
          ),
          if (_familyIsEmpty()) ...[
            gapLarge,
            const Divider(),
            gapMedium,
            Text('Demo data', style: Theme.of(context).textTheme.titleLarge),
            gapSmall,
            ListTile(
              leading: const Icon(Icons.auto_awesome),
              title: const Text('Load sample family'),
              subtitle: const Text(
                'Adds a small example family + memories + events for previewing the patient experience.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _loadDemoFamily,
            ),
          ],
          gapLarge,
          const Divider(),
          gapMedium,
          Text('Danger zone',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  )),
          gapSmall,
          ListTile(
            leading: Icon(Icons.restart_alt,
                color: Theme.of(context).colorScheme.error),
            title: const Text('Reset all data'),
            subtitle: const Text(
              'Clears profile, family, photos, memories, reminders, '
              'meds, and notes. The Gemma model file is preserved — '
              'no re-download needed.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _resetAllData,
          ),
        ],
        ),
      ),
    );
  }

  /// True when the only Person in the box is SELF (or the box is empty).
  /// Hides the demo-seed CTA once a real family is being built so a
  /// caregiver can't clobber their own data with a stray tap.
  bool _familyIsEmpty() {
    final store = ref.read(zekraStoreProvider);
    return !store.listPeople().any((p) => !p.isSelf);
  }
}

class _ChangePinDialog extends StatefulWidget {
  final SettingsRepository settings;

  const _ChangePinDialog({required this.settings});

  @override
  State<_ChangePinDialog> createState() => _ChangePinDialogState();
}

class _ChangePinDialogState extends State<_ChangePinDialog> {
  final _newPin = TextEditingController();
  final _confirmPin = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _newPin.dispose();
    _confirmPin.dispose();
    super.dispose();
  }

  void _save() {
    if (_newPin.text.length != 4) {
      setState(() => _error = 'PIN must be 4 digits');
      return;
    }
    if (_newPin.text != _confirmPin.text) {
      setState(() => _error = "PINs don't match");
      return;
    }
    widget.settings.setPin(_newPin.text);
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Caregiver PIN updated')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change caregiver PIN'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _newPin,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 4,
            decoration: const InputDecoration(
              labelText: 'New PIN',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirmPin,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 4,
            decoration: InputDecoration(
              labelText: 'Confirm new PIN',
              counterText: '',
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

