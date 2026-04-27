import 'package:flutter/material.dart';

const modeTransitionDuration = Duration(milliseconds: 400);

// Cross-fade + small scale-down/up so the patient sees the phone visibly
// "become theirs" when caregiver mode hands back. Used as the transitionBuilder
// of AnimatedSwitcher in zekra_shell.

Widget modeTransition(Widget child, Animation<double> animation) {
  final scale = Tween<double>(begin: 0.96, end: 1.0).animate(
    CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
  );
  return FadeTransition(
    opacity: animation,
    child: ScaleTransition(scale: scale, child: child),
  );
}
