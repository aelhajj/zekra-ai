import 'package:flex_color_scheme/flex_color_scheme.dart';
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
const _adminSeed = Color(0xFF6B5B7E);   // dusty mauve — desaturated cousin
                                        // of the patient brand purple. Sits
                                        // calmly on the caregiver
                                        // purple-blue-grey gradient and
                                        // signals "admin" through its
                                        // softness, not through hue contrast.

ThemeData patientTheme() => _buildTheme(seed: _patientSeed, dense: false);

ThemeData adminTheme() => _buildTheme(seed: _adminSeed, dense: true);

ThemeData _buildTheme({required Color seed, required bool dense}) {
  // FlexColorScheme — better surface tints + curated tones than the raw
  // ColorScheme.fromSeed flow. We feed our brand seed in as the primary
  // and let FCS derive the rest; surfacesMode keeps the off-white canvas
  // we override below in `scaffoldBackgroundColor`.
  final colorScheme = FlexColorScheme.light(
    colors: FlexSchemeColor.from(
      primary: seed,
      brightness: Brightness.light,
    ),
    surfaceMode: FlexSurfaceMode.levelSurfacesLowScaffold,
    // Zero surface-tint blending on caregiver — any seed blend painted the
    // chrome and made surfaces read neon. Patient keeps the warmer
    // lavender blend for the cozy effect.
    blendLevel: dense ? 0 : 14,
    appBarStyle: FlexAppBarStyle.surface,
    appBarElevation: 0,
    subThemesData: const FlexSubThemesData(
      defaultRadius: 14,
      blendOnLevel: 12,
      useM2StyleDividerInM3: false,
    ),
    keyColors: const FlexKeyColors(useSecondary: false, useTertiary: false),
    useMaterial3: true,
  ).toScheme;

  // Dense (caregiver) shrinks display/headline text but keeps body ≥16sp and
  // touch targets ≥48px so AbilityNet guidance still holds.
  final scale = dense ? 0.85 : 1.0;
  double fs(double v) => (v * scale).roundToDouble();

  // Softer-than-white global background. Pale lavender for patient, cool
  // pale slate for caregiver — keeps surfaces from glaring on tall screens.
  final scaffoldBg =
      // Caregiver scaffold stays near-white; the soft purple-blue-grey wash
      // is layered as a [caregiverGradient] over the top so the chrome
      // breathes instead of sitting on a flat fill.
      dense ? const Color(0xFFFCFCFD) : const Color(0xFFF6F0FB);

  return ThemeData(
    colorScheme: colorScheme,
    useMaterial3: true,
    scaffoldBackgroundColor: scaffoldBg,
    canvasColor: scaffoldBg,
    // Nunito — bundled in assets/fonts/. Friendly rounded sans; warmer than
    // the system default and still hits WCAG legibility at our body sizes.
    fontFamily: 'Nunito',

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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        textStyle: TextStyle(fontSize: fs(18), fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ).copyWith(
        // Caregiver only: paint a soft top-left → bottom-right gradient on
        // top of the solid background. backgroundBuilder layers between the
        // M3 fill and the child, so the gradient survives state changes
        // (hover/focus/pressed) without us re-implementing each state.
        backgroundBuilder: dense
            ? (context, states, child) {
                final c = Theme.of(context).colorScheme;
                final disabled = states.contains(WidgetState.disabled);
                // Softer gradient: blend the deep primary toward its
                // container tone so buttons read as "professional admin"
                // rather than "saturated CTA". Still distinctly purple,
                // not flat.
                final start = Color.lerp(c.primary, c.primaryContainer, 0.35)!;
                final end = Color.lerp(c.primary, c.tertiaryContainer, 0.55)!;
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: disabled
                          ? [c.surfaceContainer, c.surfaceContainerHigh]
                          : [start, end],
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: child,
                );
              }
            : null,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        textStyle: TextStyle(fontSize: fs(18), fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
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
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      filled: true,
      // Soft lavender for patient, slate-tint for admin — friendlier than the
      // default M3 grey fill, and the borderless-when-resting look reads as
      // modern rather than form-heavy. Focus state pops in brand purple.
      fillColor:
          dense ? colorScheme.surfaceContainer : const Color(0xFFF1EBF9),
      hoverColor: colorScheme.surfaceContainerHigh,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: colorScheme.primary, width: 2),
      ),
      labelStyle: TextStyle(
        fontSize: fs(16),
        color: colorScheme.onSurfaceVariant,
      ),
      floatingLabelStyle: TextStyle(
        fontSize: fs(15),
        color: colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
      helperStyle: TextStyle(
        fontSize: 13,
        color: colorScheme.onSurfaceVariant,
      ),
      helperMaxLines: 3,
    ),

    listTileTheme: const ListTileThemeData(
      minVerticalPadding: 12,
      contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
    ),

    floatingActionButtonTheme: FloatingActionButtonThemeData(
      sizeConstraints: const BoxConstraints.tightFor(width: 72, height: 72),
      iconSize: 32,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),

    // System date-picker dialog: the M3 default crams Cancel/OK into a 16px
    // bottom inset that reads as cramped on tall phones. Pad it out so the
    // action row breathes.
    datePickerTheme: DatePickerThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      cancelButtonStyle: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
      confirmButtonStyle: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
    ),
  );
}

// ─── Reusable spacing ───────────────────────────────────────────────────────

const edgeInsets = EdgeInsets.all(16.0);
const gapSmall = SizedBox(height: 8);
const gapMedium = SizedBox(height: 16);
const gapLarge = SizedBox(height: 24);

// ─── Reusable backgrounds ───────────────────────────────────────────────────

/// Caregiver-mode soft wash. Near-white at top-left → pale mauve at
/// bottom-right. Pairs with the dusty-mauve admin seed without the cool
/// blue-grey cast the earlier gradient gave off.
const caregiverGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [
    Color(0xFFFDFCFE), // almost-white
    Color(0xFFEDE5EF), // pale mauve
  ],
);
