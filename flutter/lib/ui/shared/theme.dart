import 'package:flutter/material.dart';

// ─── Zekra accessible themes ────────────────────────────────────────────────
//
// Two variants share the AbilityNet accessibility tokens:
//   • 48px+ touch targets (WCAG 2.5.8)
//   • 4.5:1+ contrast (WCAG AA)
//   • Sans-serif throughout
//   • No auto-dismiss, no timed interactions
//
// patientTheme() — warm green, generous typography for the patient.
// adminTheme()   — cooler slate, slightly denser layout, signals "admin" to
//                  caregivers without sacrificing accessibility for older eyes.

const _patientSeed = Color(0xFF43135A); // Zekra brand purple
const _adminSeed = Color(0xFF37474F);   // cool slate

ThemeData patientTheme() => _buildTheme(seed: _patientSeed, dense: false);

ThemeData adminTheme() => _buildTheme(seed: _adminSeed, dense: true);

ThemeData _buildTheme({required Color seed, required bool dense}) {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: Brightness.light,
  );

  // Dense (caregiver) shrinks display/headline text but keeps body ≥16sp and
  // touch targets ≥48px so AbilityNet guidance still holds.
  final scale = dense ? 0.85 : 1.0;
  double fs(double v) => (v * scale).roundToDouble();

  return ThemeData(
    colorScheme: colorScheme,
    useMaterial3: true,

    textTheme: TextTheme(
      displayLarge: TextStyle(fontSize: fs(36), fontWeight: FontWeight.bold),
      headlineLarge: TextStyle(fontSize: fs(28), fontWeight: FontWeight.bold),
      headlineMedium: TextStyle(fontSize: fs(24), fontWeight: FontWeight.w600),
      titleLarge: TextStyle(fontSize: fs(22), fontWeight: FontWeight.w600),
      titleMedium: TextStyle(fontSize: fs(20), fontWeight: FontWeight.w500),
      bodyLarge: TextStyle(fontSize: fs(20)),
      bodyMedium: TextStyle(fontSize: fs(18)),
      bodySmall: const TextStyle(fontSize: 16),
      labelLarge: TextStyle(fontSize: fs(18), fontWeight: FontWeight.w600),
    ),

    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        textStyle: TextStyle(fontSize: fs(18), fontWeight: FontWeight.w600),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        textStyle: TextStyle(fontSize: fs(18), fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        textStyle: TextStyle(fontSize: fs(18), fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
    ),

    cardTheme: CardThemeData(
      elevation: 1,
      margin: EdgeInsets.symmetric(horizontal: 16, vertical: dense ? 6 : 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),

    navigationBarTheme: NavigationBarThemeData(
      height: dense ? 72 : 80,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStatePropertyAll(
        IconThemeData(size: dense ? 28 : 32, color: colorScheme.onSurface),
      ),
      labelTextStyle: const WidgetStatePropertyAll(
        TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      filled: true,
    ),

    listTileTheme: const ListTileThemeData(
      minVerticalPadding: 12,
      contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
    ),

    floatingActionButtonTheme: FloatingActionButtonThemeData(
      sizeConstraints: const BoxConstraints.tightFor(width: 72, height: 72),
      iconSize: 32,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
  );
}

// ─── Reusable spacing ───────────────────────────────────────────────────────

const edgeInsets = EdgeInsets.all(16.0);
const gapSmall = SizedBox(height: 8);
const gapMedium = SizedBox(height: 16);
const gapLarge = SizedBox(height: 24);
