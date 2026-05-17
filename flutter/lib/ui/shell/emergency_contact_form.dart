import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../models/relation_types.dart';
import 'patient_profile_form.dart';

// Caregiver step in onboarding + the matching section in the caregiver-mode
// profile editor. The caregiver fills in their own info — name, phone,
// relationship to the patient. We treat the primary caregiver as the
// default emergency contact, so we don't ask twice; the (rarer) case where
// they're different people gets handled later by adding a separate
// emergency contact Person from the People graph.
//
// `caregiverName` + `caregiverPhone` drive both the People-graph auto-link
// (a `caregiver(SELF, them)` edge written on save) and the chat agent's
// `get_help` step 3 phone surface. `emergencyContact*` fields stay on the
// entity for backwards-compat callers but are no longer collected in
// onboarding — when the patient's emergency contact differs from their
// caregiver, the caregiver adds them to the People graph.

class CaregiverContactForm extends StatefulWidget {
  final PatientProfileDraft draft;
  final VoidCallback? onChanged;

  const CaregiverContactForm({
    super.key,
    required this.draft,
    this.onChanged,
  });

  @override
  State<CaregiverContactForm> createState() => _CaregiverContactFormState();
}

// Ordered for likelihood in the caregiver context: the typical case is an
// adult child, then a spouse, then a sibling, then "outer" relations.
const _relationshipChoices = [
  RelationRole.child,
  RelationRole.spouse,
  RelationRole.sibling,
  RelationRole.parent,
  RelationRole.friend,
  RelationRole.neighbor,
  RelationRole.caregiver,
  RelationRole.doctor,
];

class _CaregiverContactFormState extends State<CaregiverContactForm> {
  late final TextEditingController _name;
  late final TextEditingController _phone;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.draft.caregiverName);
    _phone = TextEditingController(text: widget.draft.caregiverPhone);
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _notify() => widget.onChanged?.call();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [
                      colors.primary.withValues(alpha: 0.22),
                      colors.primary.withValues(alpha: 0.08),
                    ],
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(PhosphorIconsDuotone.handshake,
                    size: 20, color: colors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Your contact details',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
        Builder(builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF3A3442) : Colors.white,
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: isDark
                      ? Colors.black.withValues(alpha: 0.30)
                      : colors.primary.withValues(alpha: 0.08),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Labeled(
                icon: PhosphorIconsDuotone.identificationBadge,
                label: 'Your name',
                required: true,
                child: TextField(
                  controller: _name,
                  decoration: const InputDecoration(hintText: 'Your name'),
                  textInputAction: TextInputAction.next,
                  textCapitalization: TextCapitalization.words,
                  onChanged: (v) {
                    widget.draft.caregiverName = v;
                    _notify();
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: colors.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              _Labeled(
                icon: PhosphorIconsDuotone.phone,
                label: 'Your phone',
                required: true,
                child: TextField(
                  controller: _phone,
                  decoration:
                      const InputDecoration(hintText: 'Mobile number'),
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  onChanged: (v) {
                    widget.draft.caregiverPhone = v;
                    _notify();
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: colors.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              _Labeled(
                icon: PhosphorIconsDuotone.usersThree,
                label: 'Relationship to the patient',
                child: DropdownMenu<String>(
              initialSelection: widget.draft.emergencyContactRelationship.isEmpty
                  ? null
                  : widget.draft.emergencyContactRelationship,
              hintText: 'Type to search — daughter, spouse…',
              expandedInsets: EdgeInsets.zero,
              enableFilter: true,
              requestFocusOnTap: true,
              menuStyle: MenuStyle(
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              dropdownMenuEntries: [
                for (final role in _relationshipChoices)
                  DropdownMenuEntry<String>(
                    value: role,
                    label: RelationRole.label(role),
                  ),
              ],
              onSelected: (role) {
                widget.draft.emergencyContactRelationship = role ?? '';
                _notify();
              },
                ),
              ),
            ],
          ),
          );
        }),
      ],
    ).animate().fadeIn(duration: 320.ms).slideY(
          begin: 0.06,
          end: 0,
          curve: Curves.easeOutCubic,
        );
  }
}

class _Labeled extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool required;
  final Widget child;

  const _Labeled({
    required this.icon,
    required this.label,
    required this.child,
    this.required = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
                letterSpacing: 0.2,
              ),
            ),
            if (!required) ...[
              const SizedBox(width: 6),
              Text(
                'optional',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}
