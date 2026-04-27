import 'package:flutter/material.dart';

import '../../models/entities.dart';

// Form for the patient's own identity. Used in onboarding (step 2) and the
// caregiver-mode profile-edit screen. Caller owns the [PatientProfileDraft]
// and reads it on submit; the form just renders the inputs.

class PatientProfileDraft {
  String name;
  String preferredName;
  String dateOfBirth;
  String description;
  String homeAddress;
  String emergencyContactName;
  String emergencyContactPhone;
  String emergencyContactRelationship;
  String caregiverPhone;

  PatientProfileDraft({
    this.name = '',
    this.preferredName = '',
    this.dateOfBirth = '',
    this.description = '',
    this.homeAddress = '',
    this.emergencyContactName = '',
    this.emergencyContactPhone = '',
    this.emergencyContactRelationship = '',
    this.caregiverPhone = '',
  });

  PatientProfileDraft.fromEntity(PatientProfileEntity e)
      : name = e.name,
        preferredName = e.preferredName,
        dateOfBirth = e.dateOfBirth,
        description = e.description,
        homeAddress = e.homeAddress,
        emergencyContactName = e.emergencyContactName,
        emergencyContactPhone = e.emergencyContactPhone,
        emergencyContactRelationship = e.emergencyContactRelationship,
        caregiverPhone = e.caregiverPhone;

  PatientProfileEntity toEntity() => PatientProfileEntity(
        name: name.trim(),
        preferredName: preferredName.trim(),
        dateOfBirth: dateOfBirth,
        description: description.trim(),
        homeAddress: homeAddress.trim(),
        emergencyContactName: emergencyContactName.trim(),
        emergencyContactPhone: emergencyContactPhone.trim(),
        emergencyContactRelationship: emergencyContactRelationship.trim(),
        caregiverPhone: caregiverPhone.trim(),
      );
}

class PatientProfileForm extends StatefulWidget {
  final PatientProfileDraft draft;

  /// Fires after every field change. Caller can use it to enable a
  /// "Continue" button only when [draft.name] is non-empty.
  final VoidCallback? onChanged;

  const PatientProfileForm({
    super.key,
    required this.draft,
    this.onChanged,
  });

  @override
  State<PatientProfileForm> createState() => _PatientProfileFormState();
}

class _PatientProfileFormState extends State<PatientProfileForm> {
  late final TextEditingController _name;
  late final TextEditingController _preferredName;
  late final TextEditingController _description;
  late final TextEditingController _homeAddress;
  late final TextEditingController _caregiverPhone;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.draft.name);
    _preferredName = TextEditingController(text: widget.draft.preferredName);
    _description = TextEditingController(text: widget.draft.description);
    _homeAddress = TextEditingController(text: widget.draft.homeAddress);
    _caregiverPhone = TextEditingController(text: widget.draft.caregiverPhone);
  }

  @override
  void dispose() {
    _name.dispose();
    _preferredName.dispose();
    _description.dispose();
    _homeAddress.dispose();
    _caregiverPhone.dispose();
    super.dispose();
  }

  void _notify() => widget.onChanged?.call();

  Future<void> _pickDateOfBirth() async {
    final now = DateTime.now();
    final initial = DateTime.tryParse(widget.draft.dateOfBirth) ??
        DateTime(now.year - 70);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: now,
      helpText: 'Patient date of birth',
    );
    if (picked == null) return;
    setState(() {
      widget.draft.dateOfBirth =
          '${picked.year.toString().padLeft(4, '0')}-'
          '${picked.month.toString().padLeft(2, '0')}-'
          '${picked.day.toString().padLeft(2, '0')}';
    });
    _notify();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'Full name *',
            helperText: 'Required',
          ),
          textInputAction: TextInputAction.next,
          autocorrect: false,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) {
            widget.draft.name = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _preferredName,
          decoration: const InputDecoration(
            labelText: 'Preferred name (optional)',
            helperText: 'What the patient likes to be called',
          ),
          textInputAction: TextInputAction.next,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) {
            widget.draft.preferredName = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        InkWell(
          onTap: _pickDateOfBirth,
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Date of birth (optional)',
            ),
            child: Text(
              widget.draft.dateOfBirth.isEmpty
                  ? 'Tap to choose'
                  : widget.draft.dateOfBirth,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _description,
          decoration: const InputDecoration(
            labelText: 'About the patient (optional)',
            helperText: 'Background, interests, things you want the app to remember',
          ),
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (v) {
            widget.draft.description = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _homeAddress,
          decoration: const InputDecoration(
            labelText: 'Home address (optional)',
          ),
          minLines: 2,
          maxLines: 3,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) {
            widget.draft.homeAddress = v;
            _notify();
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _caregiverPhone,
          decoration: const InputDecoration(
            labelText: 'Primary caregiver phone',
            helperText: 'Surfaced when the patient asks for help in chat',
          ),
          textInputAction: TextInputAction.done,
          keyboardType: TextInputType.phone,
          onChanged: (v) {
            widget.draft.caregiverPhone = v;
            _notify();
          },
        ),
      ],
    );
  }
}
