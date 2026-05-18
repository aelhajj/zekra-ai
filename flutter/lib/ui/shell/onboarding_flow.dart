import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../auth/app_mode.dart';
import '../../data/demo_seed.dart';
import '../../data/zekra_store.dart';
import '../../main.dart' show faceEmbedder;
import '../shared/gradient_avatar.dart';
import 'emergency_contact_form.dart';
import 'patient_profile_form.dart';

// First-launch flow. Six steps:
//   1. Welcome
//   2. Try sample family (optional — pre-fills profile + seeds demo data)
//   3. Patient profile (name + preferred name + DOB + description + address)
//   4. Emergency contact (name + phone + relationship)
//   5. Set caregiver PIN
//   6. Confirm caregiver PIN
//
// On finish, calls AppModeController.completeOnboarding(profile, pin) which
// writes both entities and transitions the shell to patient mode.
//
// The sample-family step runs BEFORE the forms so the user can opt in without
// typing first. Loading the sample writes a placeholder SELF, seeds the
// sample family, and pre-fills the draft with a matching persona for the
// review/edit forms. Skipping proceeds with empty forms.

class OnboardingFlow extends ConsumerStatefulWidget {
  const OnboardingFlow({super.key});

  @override
  ConsumerState<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<OnboardingFlow> {
  final _draft = PatientProfileDraft();
  final _pageController = PageController();
  int _step = 0;
  String _firstPin = '';
  String _confirmPin = '';
  String? _pinError;

  static const _stepCount = 6;

  void _next() {
    if (_step >= _stepCount - 1) return;
    setState(() => _step += 1);
    _pageController.animateToPage(
      _step,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  void _back() {
    if (_step == 0) return;
    setState(() => _step -= 1);
    _pageController.animateToPage(
      _step,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  bool get _profileValid =>
      _draft.name.trim().isNotEmpty && _draft.homeAddress.trim().isNotEmpty;
  bool get _confirmPinValid =>
      _confirmPin.length == 4 && _confirmPin == _firstPin;

  void _finish() {
    if (!_confirmPinValid) {
      setState(() => _pinError = 'PINs don\'t match — try again');
      return;
    }
    ref.read(appModeProvider.notifier).completeOnboarding(
          profile: _draft.toEntity(),
          pin: _confirmPin,
        );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Cleaner top: back chevron on the left (when applicable),
            // step counter on the right, no full AppBar bar.
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 24, 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: _step == 0
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.arrow_back_rounded),
                            onPressed: _back,
                          ),
                  ),
                  const Spacer(),
                  Text(
                    'Step ${_step + 1} of $_stepCount',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
            ),
            // Rounded segmented progress — softer than a hairline bar.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: (_step + 1) / _stepCount,
                  minHeight: 8,
                  backgroundColor: colors.surfaceContainerHigh,
                  valueColor: AlwaysStoppedAnimation(colors.primary),
                ),
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _step = i),
                children: [
                  _WelcomeStep(onNext: _next),
                  _SampleFamilyStep(
                    draft: _draft,
                    onSampleLoaded: () => setState(() {}),
                    onContinue: _next,
                  ),
                  _ProfileStep(
                    draft: _draft,
                    valid: _profileValid,
                    onChanged: () => setState(() {}),
                    onNext: _next,
                  ),
                  _EmergencyStep(
                    draft: _draft,
                    onChanged: () => setState(() {}),
                    onNext: _next,
                  ),
                  _PinStep(
                    title: 'Choose a caregiver PIN',
                    subtitle:
                        'A short PIN keeps the caregiver tools out of reach when '
                        'the patient is using the phone alone.',
                    onPin: (pin) {
                      setState(() {
                        _firstPin = pin;
                        _pinError = null;
                      });
                      _next();
                    },
                    initialValue: _firstPin,
                  ),
                  _PinStep(
                    title: 'Confirm your PIN',
                    subtitle: 'Type the same 4 digits again.\n\n'
                        'After setup, press and hold the greeting on the '
                        'patient home for 2 seconds to switch back to '
                        'caregiver mode.',
                    error: _pinError,
                    onPin: (pin) {
                      setState(() {
                        _confirmPin = pin;
                        _pinError = pin == _firstPin
                            ? null
                            : 'PINs don\'t match — try again';
                      });
                      if (pin == _firstPin) _finish();
                    },
                    initialValue: _confirmPin,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Step 1: Welcome ─────────────────────────────────────────────────────────

class _WelcomeStep extends StatelessWidget {
  final VoidCallback onNext;
  const _WelcomeStep({required this.onNext});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 720),
      curve: Curves.easeOutCubic,
      tween: Tween(begin: 0.0, end: 1.0),
      builder: (context, t, child) {
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 16),
            child: child,
          ),
        );
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Fixed splash height so the hero anchors visually even on tall
          // phones; rest of the screen falls into the white sheet.
          final heroHeight = (constraints.maxHeight * 0.46).clamp(280.0, 420.0);
          return Stack(
            children: [
              // ── Hero gradient zone with the brand ──
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SizedBox(
                  height: heroHeight + 40,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color.lerp(colors.primary,
                                    colors.primaryContainer, 0.25)!,
                                Color.lerp(colors.primary,
                                    colors.tertiaryContainer, 0.55)!,
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Decorative blurred orb — adds depth without being noisy.
                      Positioned(
                        top: -80,
                        right: -60,
                        child: Container(
                          width: 240,
                          height: 240,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                colors.onPrimary.withValues(alpha: 0.18),
                                colors.onPrimary.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 60,
                        left: -40,
                        child: Container(
                          width: 180,
                          height: 180,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                colors.onPrimary.withValues(alpha: 0.10),
                                colors.onPrimary.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 32, 24, 56),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            // Logo on a translucent halo, breathing slowly so
                            // it feels alive without distracting motion.
                            const _BreathingLogo(),
                            const SizedBox(height: 18),
                            Text(
                              'Zekra',
                              style: theme.textTheme.displayLarge?.copyWith(
                                color: colors.onPrimary,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                                shadows: [
                                  Shadow(
                                    color: colors.primary
                                        .withValues(alpha: 0.35),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'ذكرة',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color:
                                    colors.onPrimary.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Raised white sheet that rises out of the hero ──
              Positioned(
                top: heroHeight,
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  decoration: BoxDecoration(
                    color: theme.scaffoldBackgroundColor,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(32),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: colors.primary.withValues(alpha: 0.12),
                        blurRadius: 24,
                        offset: const Offset(0, -6),
                      ),
                    ],
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'A calmer day for the person you love.',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontStyle: FontStyle.italic,
                            height: 1.35,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 28),
                        _ValueRow(
                          icon: PhosphorIconsDuotone.usersThree,
                          text:
                              'Faces, names and shared memories — all in one place.',
                        ),
                        const SizedBox(height: 22),
                        _ValueRow(
                          icon: PhosphorIconsDuotone.sunHorizon,
                          text:
                              'Gentle orientation: today, here, who is with you.',
                        ),
                        const SizedBox(height: 22),
                        _ValueRow(
                          icon: PhosphorIconsDuotone.shieldCheck,
                          text:
                              'Stays on the device. Nothing leaves without you.',
                        ),
                        const SizedBox(height: 32),
                        FilledButton(
                          onPressed: onNext,
                          child: const Text('Get started'),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Setup takes about 2 minutes.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ValueRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _ValueRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colors.primary.withValues(alpha: 0.26),
                colors.primary.withValues(alpha: 0.10),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: colors.primary.withValues(alpha: 0.12),
                blurRadius: 12,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 28, color: colors.primary),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.titleMedium?.copyWith(
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: colors.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

/// Logo on a frosted disc that "breathes" — a 2.6s ease-in-out scale loop
/// from 1.0 → 1.04 → 1.0. Slow enough to register as life, not distraction.
class _BreathingLogo extends StatefulWidget {
  const _BreathingLogo();

  @override
  State<_BreathingLogo> createState() => _BreathingLogoState();
}

class _BreathingLogoState extends State<_BreathingLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..repeat(reverse: true);

  late final Animation<double> _scale = Tween(begin: 1.0, end: 1.04).animate(
    CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ScaleTransition(
      scale: _scale,
      child: Container(
        width: 168,
        height: 168,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colors.onPrimary.withValues(alpha: 0.18),
          border: Border.all(
            color: colors.onPrimary.withValues(alpha: 0.36),
            width: 1.6,
          ),
          boxShadow: [
            BoxShadow(
              color: colors.primary.withValues(alpha: 0.34),
              blurRadius: 36,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: SvgPicture.asset(
          'assets/icons/main_logo.svg',
          width: 124,
          height: 124,
        ),
      ),
    );
  }
}

// ─── Step 2: Patient profile ─────────────────────────────────────────────────

class _ProfileStep extends StatelessWidget {
  final PatientProfileDraft draft;
  final bool valid;
  final VoidCallback onChanged;
  final VoidCallback onNext;

  const _ProfileStep({
    required this.draft,
    required this.valid,
    required this.onChanged,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return _StepBody(
      title: 'Tell us about the patient',
      subtitle:
          'A few details so the app feels like it knows them. '
          'Only the name and home address are required.',
      onContinue: valid ? onNext : null,
      child: PatientProfileForm(draft: draft, onChanged: onChanged),
    );
  }
}

/// Shared step scaffold: heading + subtitle, scrollable body, sticky bottom
/// Continue button. Used by Profile + Emergency steps so the chrome stays
/// consistent without each step re-rolling its own layout.
class _StepBody extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget child;
  final VoidCallback? onContinue;

  const _StepBody({
    required this.title,
    required this.subtitle,
    required this.child,
    required this.onContinue,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            children: [
              Text(
                title,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                subtitle,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 28),
              child,
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onContinue,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(60),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                textStyle: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              child: const Text('Continue'),
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Step 3: Emergency contact ───────────────────────────────────────────────

class _EmergencyStep extends StatelessWidget {
  final PatientProfileDraft draft;
  final VoidCallback onChanged;
  final VoidCallback onNext;

  const _EmergencyStep({
    required this.draft,
    required this.onChanged,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final canContinue = draft.caregiverName.trim().isNotEmpty &&
        draft.caregiverPhone.trim().isNotEmpty;
    return _StepBody(
      title: 'About you, the caregiver',
      subtitle:
          "Your name appears as the patient's caregiver, and your phone is "
          "what Zekra reaches for if they ever ask for help.",
      onContinue: canContinue ? onNext : null,
      child: CaregiverContactForm(draft: draft, onChanged: onChanged),
    );
  }
}

// ─── Step 4: Try sample family (optional) ────────────────────────────────────

class _SampleFamilyStep extends ConsumerStatefulWidget {
  final PatientProfileDraft draft;
  final VoidCallback onSampleLoaded;
  final VoidCallback onContinue;
  const _SampleFamilyStep({
    required this.draft,
    required this.onSampleLoaded,
    required this.onContinue,
  });

  @override
  ConsumerState<_SampleFamilyStep> createState() => _SampleFamilyStepState();
}

class _SampleFamilyStepState extends ConsumerState<_SampleFamilyStep> {
  bool _loading = false;
  String _progress = '';
  bool _loaded = false;
  DemoSeedSummary? _summary;
  String? _error;

  Future<void> _loadSample() async {
    if (_loading || _loaded) return;
    setState(() {
      _loading = true;
      _progress = 'Starting…';
      _error = null;
    });
    final store = ref.read(zekraStoreProvider);
    try {
      // seedDemoFamily requires SELF to exist. The user hasn't reached the
      // profile form yet, so save a placeholder profile to materialise SELF.
      // caregiverName MUST be empty here: PatientProfileRepository auto-
      // creates a Person row for the caregiver, which would trip
      // seedDemoFamily's "non-SELF Person exists" refusal.
      final placeholder = widget.draft.toEntity()..caregiverName = '';
      ref.read(patientProfileProvider.notifier).save(placeholder);

      final summary = await seedDemoFamily(
        store,
        embedder: faceEmbedder,
        onProgress: (stage) {
          if (!mounted) return;
          setState(() => _progress = stage);
        },
      );
      if (!mounted) return;

      // Pre-fill the draft with a persona that matches the Canadian seed
      // family — Eleanor is daughter of Helen+Edward, wife of Robert, mother
      // of Catherine. Catherine doubles as caregiver + emergency contact
      // (the seed describes her as "lives nearby, visits often"). The user
      // can edit any of this in the upcoming Profile / Emergency steps.
      widget.draft
        ..name = 'Eleanor'
        ..preferredName = 'Eleanor'
        ..description = 'You taught grade-three in Toronto for thirty-two '
            'years. You met Robert at McGill in 1968. You love the maple '
            'trees in October and Sunday morning radio.'
        ..homeAddress = 'Toronto, Ontario, Canada'
        ..caregiverName = 'Catherine'
        ..caregiverPhone = '416-555-0142'
        ..emergencyContactName = 'Catherine'
        ..emergencyContactPhone = '416-555-0142'
        ..emergencyContactRelationship = 'child';
      widget.onSampleLoaded();

      setState(() {
        _loading = false;
        _loaded = true;
        _summary = summary;
      });
    } on DemoSeedRefused catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.reason;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load sample family: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            children: [
              Text(
                'Try with a sample family first?',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Optional. Load a small example family — people, memories, '
                'events, reminders, and a medication schedule — to explore '
                "what Zekra feels like. We'll pre-fill the patient profile "
                'with a matching persona; you can review and edit it in the '
                'next steps. Skip if you prefer to set up for real.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(PhosphorIconsDuotone.usersThree,
                            color: colors.primary, size: 28),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'A Canadian family across three generations',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // Avatar preview gives a tangible sense of who will appear
                    // in the seeded data. Names match seedDemoFamily.
                    SizedBox(
                      height: 48,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (final (i, name) in const [
                            'Helen', 'Edward', 'Robert', 'Catherine',
                            'James', 'Margaret', 'William', 'David',
                          ].indexed)
                            Positioned(
                              left: i * 28.0,
                              child: Container(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.surfaceContainerHigh,
                                    width: 2,
                                  ),
                                ),
                                child: GradientAvatar(seed: name, size: 44),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '9 people · 3 memories · 2 events today · '
                      '1 medication · 2 reminders',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (_loading) ...[
                const SizedBox(height: 24),
                Row(
                  children: [
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _progress,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ],
              if (_loaded && _summary != null) ...[
                const SizedBox(height: 24),
                Row(
                  children: [
                    Icon(Icons.check_circle,
                        color: colors.primary, size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Sample family loaded — ${_summary!.people} people, '
                        '${_summary!.memories} memories, '
                        '${_summary!.events} events, '
                        '${_summary!.faces} face'
                        '${_summary!.faces == 1 ? '' : 's'} embedded.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 24),
                Text(
                  _error!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            children: [
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed:
                      (_loading || _loaded) ? null : _loadSample,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(60),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    textStyle: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  child: Text(_loaded
                      ? 'Sample family loaded'
                      : 'Load sample family'),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: _loading ? null : widget.onContinue,
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    textStyle: theme.textTheme.titleMedium,
                  ),
                  child: Text(_loaded ? 'Continue' : 'Skip'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─── Steps 5 & 6: PIN entry ──────────────────────────────────────────────────
//
// We use a numeric keyboard with a TextField, not the PinPad widget, because
// the PinPad's auto-submit-on-4th-digit doesn't compose with onboarding's
// "go back to fix" affordance — the caregiver needs to be able to type, see
// what they typed, and edit before continuing.

class _PinStep extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String? error;
  final String initialValue;
  final void Function(String pin) onPin;

  const _PinStep({
    required this.title,
    required this.onPin,
    this.subtitle,
    this.error,
    this.initialValue = '',
  });

  @override
  State<_PinStep> createState() => _PinStepState();
}

class _PinStepState extends State<_PinStep> {
  late final TextEditingController _controller;
  late String _pin;

  @override
  void initState() {
    super.initState();
    _pin = widget.initialValue;
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _StepBody(
      title: widget.title,
      subtitle: widget.subtitle ?? '',
      onContinue:
          _pin.length == 4 ? () => widget.onPin(_pin) : null,
      child: TextField(
        controller: _controller,
        decoration: InputDecoration(
          labelText: '4-digit PIN',
          counterText: '',
          errorText: widget.error,
        ),
        keyboardType: TextInputType.number,
        obscureText: true,
        maxLength: 4,
        autofocus: true,
        style: theme.textTheme.headlineLarge?.copyWith(letterSpacing: 12),
        textAlign: TextAlign.center,
        onChanged: (v) {
          setState(() => _pin = v);
        },
      ),
    );
  }
}

