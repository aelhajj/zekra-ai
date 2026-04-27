import 'dart:async';

import 'package:flutter/material.dart';

const pinLength = 4;

// Reusable 4-digit numeric PIN entry. Used by onboarding (set + confirm),
// the hidden caregiver-entry sheet, and the change-PIN flow inside the
// caregiver-mode profile screen.

class PinPad extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String? errorMessage;

  /// When non-null, overrides the keypad with a lockout countdown.
  final DateTime? lockedUntil;

  /// Fires once 4 digits are entered. Caller decides whether to clear (wrong
  /// PIN) or dismiss (success) by returning a [PinPadResult].
  final Future<PinPadResult> Function(String pin) onSubmit;

  final VoidCallback? onCancel;

  const PinPad({
    super.key,
    required this.title,
    required this.onSubmit,
    this.subtitle,
    this.errorMessage,
    this.lockedUntil,
    this.onCancel,
  });

  @override
  State<PinPad> createState() => _PinPadState();
}

enum PinPadResult { clear, accepted }

class _PinPadState extends State<PinPad> {
  String _digits = '';
  String? _liveError;
  Timer? _countdownTick;
  Duration _remaining = Duration.zero;

  @override
  void initState() {
    super.initState();
    _liveError = widget.errorMessage;
    _refreshLockoutTicker();
  }

  @override
  void didUpdateWidget(covariant PinPad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.errorMessage != widget.errorMessage) {
      _liveError = widget.errorMessage;
    }
    if (oldWidget.lockedUntil != widget.lockedUntil) {
      _refreshLockoutTicker();
    }
  }

  void _refreshLockoutTicker() {
    _countdownTick?.cancel();
    final until = widget.lockedUntil;
    if (until == null) {
      _remaining = Duration.zero;
      return;
    }
    _tickRemaining();
    _countdownTick = Timer.periodic(const Duration(seconds: 1), (_) {
      _tickRemaining();
    });
  }

  void _tickRemaining() {
    final until = widget.lockedUntil;
    if (until == null) return;
    final left = until.difference(DateTime.now());
    setState(() {
      _remaining = left.isNegative ? Duration.zero : left;
    });
    if (_remaining == Duration.zero) {
      _countdownTick?.cancel();
    }
  }

  @override
  void dispose() {
    _countdownTick?.cancel();
    super.dispose();
  }

  Future<void> _appendDigit(String digit) async {
    if (_digits.length >= pinLength) return;
    setState(() {
      _digits = '$_digits$digit';
      _liveError = null;
    });
    if (_digits.length == pinLength) {
      final result = await widget.onSubmit(_digits);
      if (!mounted) return;
      if (result == PinPadResult.clear) {
        setState(() => _digits = '');
      }
    }
  }

  void _backspace() {
    if (_digits.isEmpty) return;
    setState(() {
      _digits = _digits.substring(0, _digits.length - 1);
      _liveError = null;
    });
  }

  bool get _isLocked =>
      widget.lockedUntil != null && _remaining > Duration.zero;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (widget.onCancel != null)
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  icon: const Icon(Icons.close, size: 28),
                  onPressed: widget.onCancel,
                  tooltip: 'Cancel',
                ),
              ),
            Text(widget.title,
                style: theme.textTheme.headlineMedium,
                textAlign: TextAlign.center),
            if (widget.subtitle != null) ...[
              const SizedBox(height: 8),
              Text(widget.subtitle!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center),
            ],
            const SizedBox(height: 24),
            _PinDots(
              filled: _digits.length,
              total: pinLength,
              error: _liveError != null,
            ),
            const SizedBox(height: 12),
            if (_isLocked)
              Text(
                'Too many attempts. Try again in ${_remaining.inSeconds}s.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.error,
                ),
                textAlign: TextAlign.center,
              )
            else if (_liveError != null)
              Text(_liveError!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.error,
                  ),
                  textAlign: TextAlign.center)
            else
              const SizedBox(height: 20),
            const SizedBox(height: 16),
            _Keypad(
              onDigit: _isLocked ? null : _appendDigit,
              onBackspace: _isLocked ? null : _backspace,
            ),
          ],
        ),
      ),
    );
  }
}

class _PinDots extends StatelessWidget {
  final int filled;
  final int total;
  final bool error;

  const _PinDots({
    required this.filled,
    required this.total,
    required this.error,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final activeColor = error ? colors.error : colors.primary;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(total, (i) {
        final isFilled = i < filled;
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 10),
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isFilled ? activeColor : colors.surfaceContainerHighest,
            border: Border.all(
              color: isFilled ? activeColor : colors.outlineVariant,
              width: 2,
            ),
          ),
        );
      }),
    );
  }
}

class _Keypad extends StatelessWidget {
  final Future<void> Function(String)? onDigit;
  final VoidCallback? onBackspace;

  const _Keypad({required this.onDigit, required this.onBackspace});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: row.map((d) => _KeypadButton(
              label: d,
              onTap: onDigit == null ? null : () => onDigit!(d),
            )).toList(),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const _KeypadButton(label: '', onTap: null),
            _KeypadButton(
              label: '0',
              onTap: onDigit == null ? null : () => onDigit!('0'),
            ),
            _KeypadButton(
              icon: Icons.backspace_outlined,
              onTap: onBackspace,
            ),
          ],
        ),
      ],
    );
  }
}

class _KeypadButton extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;

  const _KeypadButton({this.label, this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    if (label == '' && onTap == null) {
      return const SizedBox(width: 88, height: 72);
    }

    return Padding(
      padding: const EdgeInsets.all(8),
      child: SizedBox(
        width: 72,
        height: 72,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Center(
              child: icon != null
                  ? Icon(icon, size: 28, color: colors.onSurface)
                  : Text(
                      label ?? '',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: onTap == null
                            ? colors.onSurfaceVariant
                            : colors.onSurface,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
