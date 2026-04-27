import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

// SHA-256(pin || salt). Per the 2026-04-26 dual-mode decision, the PIN is a
// gentle dignity boundary, not adversarial security — bcrypt's KDF cost is
// unjustified here, and slows the entry UX. Salt is per-install random.

const _saltBytes = 16;

String generateSalt() {
  final rng = Random.secure();
  final bytes = List<int>.generate(_saltBytes, (_) => rng.nextInt(256));
  return base64.encode(bytes);
}

String hashPin(String pin, String salt) {
  final input = utf8.encode('$pin$salt');
  return sha256.convert(input).toString();
}
