import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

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
    // Staggered fade-in: groups slide up one after another. Soft, not flashy.
    Widget animated(int order, Widget child) => child
        .animate()
        .fadeIn(
          delay: Duration(milliseconds: 60 * order),
          duration: const Duration(milliseconds: 320),
        )
        .slideY(
          begin: 0.06,
          end: 0,
          delay: Duration(milliseconds: 60 * order),
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        animated(0, _FieldGroupHeader(
          icon: PhosphorIconsDuotone.userCircle,
          title: 'Who they are',
        )),
        animated(0, _FieldGroup(
          children: [
            _LabeledField(
              icon: PhosphorIconsDuotone.identificationCard,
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
              icon: PhosphorIconsDuotone.smileyWink,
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
              icon: PhosphorIconsDuotone.cake,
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
        )),
        const SizedBox(height: 24),
        animated(1, _FieldGroupHeader(
          icon: PhosphorIconsDuotone.notebook,
          title: 'A little about them',
        )),
        animated(1, _FieldGroup(
          children: [
            _LabeledField(
              icon: PhosphorIconsDuotone.heartHalf,
              label: 'Background and interests',
              hideIcon: true,
              child: TextField(
                controller: _description,
                decoration: const InputDecoration(
                  hintText:
                      'Hobbies, family stories, things that make them smile',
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
        )),
        const SizedBox(height: 24),
        animated(2, _FieldGroupHeader(
          icon: PhosphorIconsDuotone.houseLine,
          title: 'Where home is',
        )),
        animated(2, _FieldGroup(
          children: [
            _LabeledField(
              icon: PhosphorIconsDuotone.mapPin,
              label: 'Home address',
              required: true,
              hideIcon: true,
              child: MapboxAddressField(
                initialValue: widget.draft.homeAddress,
                onChanged: (v) {
                  widget.draft.homeAddress = v;
                  _notify();
                },
              ),
            ),
          ],
        )),
      ],
    );
  }
}

/// Small section eyebrow rendered above a [_FieldGroup]. Duotone icon in a
/// soft halo + a single sentence. Anchors the fields in a "what is this
/// asking" framing so the caregiver doesn't have to read every label.
class _FieldGroupHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  const _FieldGroupHeader({required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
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
            child: Icon(icon, size: 20, color: colors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.onSurface,
                letterSpacing: 0.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Card-like grouping with a soft surface so related fields read as one
/// block. Soft drop-shadow + larger radius give it a "card on a desk" feel
/// instead of the flat outlined box it was before.
class _FieldGroup extends StatelessWidget {
  final List<Widget> children;
  const _FieldGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        // White-on-dark was a flashbang; pick a deep card tone instead so
        // the card sits in the canvas rather than glaring out of it.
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
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: colors.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Bold label + leading icon above a borderless-ish input. `hideIcon` drops
/// the inline icon for fields that already have visual weight from their
/// content area (description box, address autocomplete).
class _LabeledField extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool required;
  final bool hideIcon;
  final Widget child;

  const _LabeledField({
    required this.icon,
    required this.label,
    required this.child,
    this.required = false,
    this.hideIcon = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (!hideIcon) ...[
              Icon(icon, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
            ],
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
