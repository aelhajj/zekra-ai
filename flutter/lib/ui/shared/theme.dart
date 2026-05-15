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

// ─── Brand-mauve dark tokens ────────────────────────────────────────────────
// Hand-tuned dark palette anchored on the Zekra brand purple (#43135A) and
// the dusty admin mauve (#6B5B7E). Reads as "lights-down" on the same
// canvas as light mode rather than a different theme. Catppuccin Mocha
// experiment (Sapphire/Lavender/Blue family) didn't match — see git log.
const zekraDarkCrust = Color(0xFF221E26);    // deepest — borders, scrim
const zekraDarkMantle = Color(0xFF272229);   // caregiver scaffold
const zekraDarkBase = Color(0xFF2E2935);     // patient scaffold
const zekraDarkSurface0 = Color(0xFF3A3442); // assistant bubble, cards
const zekraDarkSurface1 = Color(0xFF4A4452); // raised chips, input fill
const zekraDarkText = Color(0xFFEDE5F0);     // primary body text
const zekraDarkSubtext = Color(0xFFB8B0BE);  // secondary text
const zekraDarkMauve = Color(0xFFA48BC2);    // user bubble — soft mauve
                                             // accent, slightly desaturated

const _patientSeed = Color(0xFF43135A); // Zekra brand purple
const _adminSeed = Color(0xFF6B5B7E);   // dusty mauve — desaturated cousin
                                        // of the patient brand purple. Sits
                                        // calmly on the caregiver
                                        // purple-blue-grey gradient and
                                        // signals "admin" through its
                                        // softness, not through hue contrast.

ThemeData patientTheme() =>
    _buildTheme(seed: _patientSeed, dense: false, brightness: Brightness.light);
ThemeData patientThemeDark() =>
    _buildTheme(seed: _patientSeed, dense: false, brightness: Brightness.dark);

ThemeData adminTheme() =>
    _buildTheme(seed: _adminSeed, dense: true, brightness: Brightness.light);
ThemeData adminThemeDark() =>
    _buildTheme(seed: _adminSeed, dense: true, brightness: Brightness.dark);

ThemeData _buildTheme({
  required Color seed,
  required bool dense,
  required Brightness brightness,
}) {
  final isDark = brightness == Brightness.dark;
  // FlexColorScheme — better surface tints + curated tones than the raw
  // ColorScheme.fromSeed flow. We feed our brand seed in as the primary
  // and let FCS derive the rest; surfacesMode keeps the off-white canvas
  // we override below in `scaffoldBackgroundColor`.
  final colorScheme = (isDark
          ? FlexColorScheme.dark(
              colors: FlexSchemeColor.from(
                primary: seed,
                brightness: Brightness.dark,
              ),
              surfaceMode: FlexSurfaceMode.levelSurfacesLowScaffold,
              blendLevel: dense ? 6 : 18,
              appBarStyle: FlexAppBarStyle.surface,
              appBarElevation: 0,
              subThemesData: const FlexSubThemesData(
                defaultRadius: 14,
                blendOnLevel: 16,
                useM2StyleDividerInM3: false,
              ),
              keyColors:
                  const FlexKeyColors(useSecondary: false, useTertiary: false),
              useMaterial3: true,
            )
          : FlexColorScheme.light(
              colors: FlexSchemeColor.from(
                primary: seed,
                brightness: Brightness.light,
              ),
              surfaceMode: FlexSurfaceMode.levelSurfacesLowScaffold,
              // Zero surface-tint blending on caregiver — any seed blend
              // painted the chrome and made surfaces read neon. Patient keeps
              // the warmer lavender blend for the cozy effect.
              blendLevel: dense ? 0 : 14,
              appBarStyle: FlexAppBarStyle.surface,
              appBarElevation: 0,
              subThemesData: const FlexSubThemesData(
                defaultRadius: 14,
                blendOnLevel: 12,
                useM2StyleDividerInM3: false,
              ),
              keyColors:
                  const FlexKeyColors(useSecondary: false, useTertiary: false),
              useMaterial3: true,
            ))
      .toScheme;

  // Dense (caregiver) shrinks display/headline text but keeps body ≥16sp and
  // touch targets ≥48px so AbilityNet guidance still holds.
  final scale = dense ? 0.85 : 1.0;
  double fs(double v) => (v * scale).roundToDouble();

  // Softer-than-white global background. Pale lavender for patient, warm
  // cream for caregiver. Dark variants pick a deep slate-indigo instead of
  // near-black so the brand purple sits *into* the canvas rather than
  // glowing on top of it.
  // Dark mode picks Catppuccin Mocha tokens (Base / Mantle) — popular
  // pastel-on-deep palette that pairs naturally with our brand mauve.
  // Light mode keeps the cream / pale-lavender canvas.
  final Color scaffoldBg = isDark
      ? (dense ? zekraDarkMantle : zekraDarkBase)
      : (dense ? const Color(0xFFF8F4EC) : const Color(0xFFF6F0FB));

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
      // Solid primary fill — gradients are reserved for hero surfaces
      // (welcome splash, dashboard hero card) where they don't pile up
      // against other tinted containers. A universal gradient on every
      // FilledButton clashed badly when those buttons landed inside the
      // pink errorContainer (Unverified doses panel) or stacked next to
      // gradient hero cards.
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        textStyle: TextStyle(fontSize: fs(18), fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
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
      fillColor: isDark
          ? colorScheme.surfaceContainerHigh
          : (dense ? colorScheme.surfaceContainer : const Color(0xFFF1EBF9)),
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

/// Caregiver-mode soft wash. Warm bone at top-left → barely-blushed mauve
/// at bottom-right. Cream base lets the dusty-mauve seed read warmer and
/// more editorial than the previous cool slate gave off.
const caregiverGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [
    Color(0xFFF8F4EC), // warm cream
    Color(0xFFEFE6EC), // dusty blush
  ],
);

/// Dark-mode caregiver wash. Deep charcoal → muted aubergine so the
/// chrome still feels editorial rather than pitch-black.
const caregiverGradientDark = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [
    zekraDarkMantle,
    zekraDarkSurface0,
  ],
);

/// Brightness-aware accessor — picks the right gradient at the call site so
/// caregiver shells don't need a Theme.of branch each render.
LinearGradient caregiverGradientFor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? caregiverGradientDark
        : caregiverGradient;
