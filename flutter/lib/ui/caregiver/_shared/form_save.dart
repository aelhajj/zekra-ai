import 'package:flutter/material.dart';

/// Shared post-validate form-save pattern. Each caregiver form does the same
/// dance: flip a saving flag, await the entity write, pop on success, show a
/// snackbar on failure, always clear the flag. Callers pass the validated +
/// built [action]; this helper owns the snackbar/pop wiring.
///
/// Returns true on success (caller can dismiss its own state), false on
/// failure (caller stays mounted, the snackbar already told the user why).
/// The caller is responsible for `setState`-ing its own `_isSaving` flag
/// around the call so the button reflects the in-flight write.
Future<bool> runFormSave(
  BuildContext context, {
  required Future<void> Function() action,
  String errorPrefix = "Couldn't save",
  bool popOnSuccess = true,
}) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$errorPrefix: $e')),
      );
    }
    return false;
  }
  if (popOnSuccess && context.mounted) {
    Navigator.of(context).pop(true);
  }
  return true;
}
