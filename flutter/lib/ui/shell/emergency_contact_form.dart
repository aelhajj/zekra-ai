import 'package:flutter/material.dart';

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

class _CaregiverContactFormState extends State<CaregiverContactForm> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _relationship;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.draft.caregiverName);
    _phone = TextEditingController(text: widget.draft.caregiverPhone);
    _relationship =
        TextEditingController(text: widget.draft.emergencyContactRelationship);
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _relationship.dispose();
    super.dispose();
  }

  void _notify() => widget.onChanged?.call();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'Your name',
            helperText:
                'Auto-added to the People graph as the patient\'s caregiver',
          ),
          textInputAction: TextInputAction.next,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) {
            widget.draft.caregiverName = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _phone,
          decoration: const InputDecoration(
            labelText: 'Your phone',
            helperText: 'Surfaced when the patient asks for help in chat',
          ),
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          onChanged: (v) {
            widget.draft.caregiverPhone = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _relationship,
          decoration: const InputDecoration(
            labelText: 'Relationship to the patient (optional)',
            helperText: 'e.g. daughter, son, spouse, neighbour',
          ),
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) {
            widget.draft.emergencyContactRelationship = v;
            _notify();
          },
        ),
      ],
    );
  }
}
