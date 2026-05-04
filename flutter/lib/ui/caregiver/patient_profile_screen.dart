import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../../auth/settings_repository.dart';
import '../../data/zekra_store.dart';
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
          Text('Emergency contact',
              style: Theme.of(context).textTheme.titleLarge),
          gapMedium,
          EmergencyContactForm(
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
        ],
        ),
      ),
    );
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

