import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

// Thin wrapper over `local_auth`. Returns `false` cleanly when biometrics
// aren't available, are not enrolled, or the platform throws — caller falls
// back to PIN pad without surfacing the error to the user.

class BiometricService {
  final LocalAuthentication _auth;

  BiometricService([LocalAuthentication? auth])
      : _auth = auth ?? LocalAuthentication();

  Future<bool> isAvailable() async {
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) return false;
      return await _auth.canCheckBiometrics;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> authenticate({String reason = 'Unlock caregiver mode'}) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } on PlatformException {
      return false;
    }
  }
}
