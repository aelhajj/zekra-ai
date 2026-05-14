import 'package:flutter/material.dart';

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
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFCF9FD),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Labeled(
            icon: Icons.person_outline_rounded,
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
          const SizedBox(height: 16),
          _Labeled(
            icon: Icons.phone_outlined,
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
          const SizedBox(height: 16),
          _Labeled(
            icon: Icons.favorite_outline_rounded,
            label: 'Relationship',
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
            Icon(icon, size: 20, color: theme.colorScheme.primary),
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
