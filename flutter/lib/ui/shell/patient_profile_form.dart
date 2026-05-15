import 'package:flutter/material.dart';

import '../../models/entities.dart';
import 'mapbox_address_field.dart';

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
  String caregiverName;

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
    this.caregiverName = '',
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
        caregiverPhone = e.caregiverPhone,
        caregiverName = e.caregiverName;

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
        caregiverName: caregiverName.trim(),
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

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.draft.name);
    _preferredName = TextEditingController(text: widget.draft.preferredName);
    _description = TextEditingController(text: widget.draft.description);
  }

  @override
  void dispose() {
    _name.dispose();
    _preferredName.dispose();
    _description.dispose();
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
        _FieldGroup(
          children: [
            _LabeledField(
              icon: Icons.person_outline_rounded,
              label: 'Full name',
              required: true,
              child: TextField(
                controller: _name,
                decoration: const InputDecoration(
                  hintText: 'Their full name',
                ),
                textInputAction: TextInputAction.next,
                autocorrect: false,
                textCapitalization: TextCapitalization.words,
                onChanged: (v) {
                  widget.draft.name = v;
                  _notify();
                },
              ),
            ),
            _LabeledField(
              icon: Icons.tag_faces_rounded,
              label: 'Preferred name',
              child: TextField(
                controller: _preferredName,
                decoration: const InputDecoration(
                  hintText: 'What they like to be called',
                ),
                textInputAction: TextInputAction.next,
                textCapitalization: TextCapitalization.words,
                onChanged: (v) {
                  widget.draft.preferredName = v;
                  _notify();
                },
              ),
            ),
            _LabeledField(
              icon: Icons.cake_outlined,
              label: 'Date of birth',
              child: Builder(
                builder: (context) {
                  final theme = Theme.of(context);
                  final fill =
                      theme.inputDecorationTheme.fillColor ??
                          theme.colorScheme.surfaceContainer;
                  return InkWell(
                    onTap: _pickDateOfBirth,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 18),
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        widget.draft.dateOfBirth.isEmpty
                            ? 'Tap to choose a date'
                            : widget.draft.dateOfBirth,
                        style: TextStyle(
                          fontSize: 18,
                          color: widget.draft.dateOfBirth.isEmpty
                              ? theme.colorScheme.onSurfaceVariant
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _FieldGroup(
          children: [
            _LabeledField(
              icon: Icons.notes_rounded,
              label: 'About them',
              child: TextField(
                controller: _description,
                decoration: const InputDecoration(
                  hintText: 'Background, interests, things to know',
                ),
                minLines: 3,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (v) {
                  widget.draft.description = v;
                  _notify();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _FieldGroup(
          children: [
            _LabeledField(
              icon: Icons.home_outlined,
              label: 'Home address',
              required: true,
              child: MapboxAddressField(
                initialValue: widget.draft.homeAddress,
                onChanged: (v) {
                  widget.draft.homeAddress = v;
                  _notify();
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Card-like grouping with a soft surface so related fields read as one
/// block. Replaces the bare vertical stack of floating-label TextFields.
class _FieldGroup extends StatelessWidget {
  final List<Widget> children;
  const _FieldGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        // Pale lavender-tinted card — same hue family as the scaffold so
        // it doesn't read as "yellow paper on lavender desk" the way pure
        // white did. Lifted ~3 shades brighter than the scaffold.
        color: const Color(0xFFFCF9FD),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 16),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Bold label + leading icon above a borderless-ish input. Replaces the
/// floating-label TextField look that the user called "meh".
class _LabeledField extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool required;
  final Widget child;

  const _LabeledField({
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
