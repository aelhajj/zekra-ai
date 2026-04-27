import 'package:flutter/material.dart';

import 'patient_profile_form.dart';

// Form for the patient's emergency contact. Used in onboarding (step 3) and
// the caregiver-mode profile-edit screen. All fields optional — Phase 7's
// "Call emergency contact" tile hides when the phone field is empty.

class EmergencyContactForm extends StatefulWidget {
  final PatientProfileDraft draft;
  final VoidCallback? onChanged;

  const EmergencyContactForm({
    super.key,
    required this.draft,
    this.onChanged,
  });

  @override
  State<EmergencyContactForm> createState() => _EmergencyContactFormState();
}

class _EmergencyContactFormState extends State<EmergencyContactForm> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _relationship;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.draft.emergencyContactName);
    _phone = TextEditingController(text: widget.draft.emergencyContactPhone);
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
            labelText: 'Contact name (optional)',
            helperText: 'Who to call in an emergency',
          ),
          textInputAction: TextInputAction.next,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) {
            widget.draft.emergencyContactName = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _phone,
          decoration: const InputDecoration(
            labelText: 'Phone number (optional)',
            helperText: 'Used by the one-tap call button',
          ),
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          onChanged: (v) {
            widget.draft.emergencyContactPhone = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _relationship,
          decoration: const InputDecoration(
            labelText: 'Relationship (optional)',
            helperText: 'e.g. daughter, son, neighbour',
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
