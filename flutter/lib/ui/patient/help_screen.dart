import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../auth/app_mode.dart';
import '../../models/entities.dart';

/// Safety net for the patient when they feel lost. Shows their own name +
/// home address + caregiver name + tap-to-call number, big and calm. No
/// chrome, no menus — one screen, one purpose.
class HelpScreen extends ConsumerWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(patientProfileProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Help'),
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            _HelpHeader(profile: profile),
            const SizedBox(height: 24),
            if ((profile?.homeAddress ?? '').isNotEmpty)
              _HelpCard(
                icon: Icons.home_rounded,
                tint: const Color(0xFFB8CFEA),
                label: 'You live at',
                value: profile!.homeAddress,
              ),
            if ((profile?.caregiverName ?? '').isNotEmpty)
              _HelpCard(
                icon: Icons.favorite_rounded,
                tint: const Color(0xFFF4C9D8),
                label: 'Your person',
                value: _caregiverLine(profile!),
              ),
            if ((profile?.caregiverPhone ?? '').isNotEmpty) ...[
              const SizedBox(height: 8),
              _CallButton(phone: profile!.caregiverPhone, name: profile.caregiverName),
            ],
            const SizedBox(height: 32),
            Center(
              child: Text(
                "You're going to be okay.",
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Whitelist of relationship words safe to render as "your $rel" under
  // duress. Anything outside this set (typos, free-form notes, blank) falls
  // back to "your person" so the help screen never reads as "your friend2".
  static const _safeRelations = <String>{
    'daughter', 'son', 'wife', 'husband', 'spouse', 'partner',
    'mother', 'father', 'mom', 'dad', 'parent',
    'sister', 'brother', 'sibling',
    'granddaughter', 'grandson', 'grandchild',
    'niece', 'nephew', 'cousin', 'aunt', 'uncle',
    'friend', 'neighbour', 'neighbor', 'caregiver', 'carer', 'nurse',
  };

  static String _caregiverLine(PatientProfileEntity p) {
    final name = p.caregiverName.trim();
    if (name.isEmpty) return 'Your person';
    final rel = p.emergencyContactRelationship.trim().toLowerCase();
    final safeRel = _safeRelations.contains(rel) ? rel : 'person';
    return '$name · your $safeRel';
  }
}

class _HelpHeader extends StatelessWidget {
  final PatientProfileEntity? profile;
  const _HelpHeader({required this.profile});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = profile?.preferredName.isNotEmpty == true
        ? profile!.preferredName
        : profile?.name ?? '';
    final fullName = profile?.name ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Your name',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          name.isEmpty ? '—' : name,
          style: theme.textTheme.displayLarge?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1.05,
          ),
        ),
        if (fullName.isNotEmpty && fullName != name)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              fullName,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _HelpCard extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final String label;
  final String value;
  const _HelpCard({
    required this.icon,
    required this.tint,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: tint,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: 30, color: Colors.white),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CallButton extends StatelessWidget {
  final String phone;
  final String name;
  const _CallButton({required this.phone, required this.name});

  Future<void> _call(BuildContext context) async {
    HapticFeedback.mediumImpact();
    final cleaned = phone.replaceAll(RegExp(r'[^\d+]'), '');
    final uri = Uri.parse('tel:$cleaned');
    bool launched;
    try {
      launched = await launchUrl(uri);
    } on PlatformException catch (e) {
      debugPrint('help_screen: launchUrl threw: $e');
      launched = false;
    }
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start a call to $phone')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: () => _call(context),
      icon: const Icon(Icons.phone_rounded, size: 28),
      label: Text('Call $name'),
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(72),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        textStyle: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
      ),
    );
  }
}
