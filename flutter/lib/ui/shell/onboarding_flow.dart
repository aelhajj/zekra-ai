import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/app_mode.dart';
import '../shared/theme.dart';
import 'emergency_contact_form.dart';
import 'patient_profile_form.dart';

// First-launch flow. Five steps:
//   1. Welcome
//   2. Patient profile (name + preferred name + DOB + description + address)
//   3. Emergency contact (name + phone + relationship)
//   4. Set caregiver PIN
//   5. Confirm caregiver PIN
//
// On finish, calls AppModeController.completeOnboarding(profile, pin) which
// writes both entities and transitions the shell to patient mode.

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

  static const _stepCount = 5;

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
    return Scaffold(
      appBar: AppBar(
        title: Text('Set up Zekra · Step ${_step + 1} of $_stepCount'),
        leading: _step == 0
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: _back,
              ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            LinearProgressIndicator(value: (_step + 1) / _stepCount),
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _step = i),
                children: [
                  _WelcomeStep(onNext: _next),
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
                    subtitle: 'Type the same 4 digits again.',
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
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.favorite, size: 96, color: theme.colorScheme.primary),
          gapLarge,
          Text('Welcome to Zekra',
              style: theme.textTheme.displayLarge,
              textAlign: TextAlign.center),
          gapMedium,
          Text(
            "Let's set up the app for the person you care for.\n\n"
            "We'll ask for their name, a few details to help the app feel "
            "personal, and a PIN that keeps the caregiver tools out of reach "
            "during everyday use.",
            style: theme.textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 48),
          FilledButton(onPressed: onNext, child: const Text('Get started')),
        ],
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
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Tell us about the patient',
            style: Theme.of(context).textTheme.headlineMedium),
        gapMedium,
        PatientProfileForm(draft: draft, onChanged: onChanged),
        gapLarge,
        FilledButton(
          onPressed: valid ? onNext : null,
          child: const Text('Continue'),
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
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('About you, the caregiver',
            style: Theme.of(context).textTheme.headlineMedium),
        gapSmall,
        Text(
          "Your name appears in the patient's People graph as their "
          "caregiver, and your phone is what the chat reaches for when they "
          "ask for help. Both are required — they're how Zekra escalates if "
          "the patient ever signals distress. If a separate emergency "
          "contact lives elsewhere, you can add them later from caregiver "
          "mode.",
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        gapMedium,
        CaregiverContactForm(draft: draft, onChanged: onChanged),
        gapLarge,
        FilledButton(
          onPressed: canContinue ? onNext : null,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

// ─── Steps 4 & 5: PIN entry ──────────────────────────────────────────────────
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
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          gapLarge,
          Text(widget.title, style: theme.textTheme.headlineMedium),
          if (widget.subtitle != null) ...[
            gapMedium,
            Text(widget.subtitle!, style: theme.textTheme.bodyLarge),
          ],
          gapLarge,
          TextField(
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
            style: theme.textTheme.headlineLarge,
            textAlign: TextAlign.center,
            onChanged: (v) {
              setState(() => _pin = v);
            },
          ),
          gapLarge,
          FilledButton(
            onPressed: _pin.length == 4 ? () => widget.onPin(_pin) : null,
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }
}
