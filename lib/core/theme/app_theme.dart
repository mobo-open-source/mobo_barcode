import '../../shared/widgets/navigation/app_back_button.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_surfaces.dart';

/// Defines the application's light and dark [ThemeData] configurations.
class AppTheme {
  /// Primary brand colour.
  static const Color primaryColor = Color(0xFFC03355);

  /// Secondary colour (brand tint, as in Mobo Field Service).
  static const Color secondaryColor = Color(0xFFFCE7EE);

  /// Scaffold background in dark mode. Cards and dialogs step up from here —
  /// see [AppSurfaces.dark].
  static const Color darkScaffold = Color(0xFF212121);

  /// Scaffold background in light mode.
  static const Color lightScaffold = Color(0xFFFAFAFA);

  /// Light theme configuration.
  static ThemeData lightTheme = _build(
    brightness: Brightness.light,
    surfaces: AppSurfaces.light,
    scaffold: lightScaffold,
    appBarBackground: lightScaffold,
    appBarForeground: AppSurfaces.light.textPrimary,
  );

  /// Dark theme configuration.
  static ThemeData darkTheme = _build(
    brightness: Brightness.dark,
    surfaces: AppSurfaces.dark,
    scaffold: darkScaffold,
    appBarBackground: darkScaffold,
    appBarForeground: Colors.white,
  );

  /// Builds a theme from a set of [AppSurfaces] tokens so light and dark stay
  /// structurally identical and only differ in colour.
  static final ButtonStyle _noPressOverlay = ButtonStyle(
    splashFactory: NoSplash.splashFactory,
    overlayColor: WidgetStateProperty.all(Colors.transparent),
  );

  static ThemeData _build({
    required Brightness brightness,
    required AppSurfaces surfaces,
    required Color scaffold,
    required Color appBarBackground,
    required Color appBarForeground,
  }) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: primaryColor,
      brightness: brightness,
      primary: primaryColor,
      secondary: secondaryColor,
      error: const Color(0xFFF44336),
      surface: surfaces.card,
      onSurface: surfaces.textPrimary,
      outline: surfaces.borderStrong,
      outlineVariant: surfaces.border,
      // Overridden rather than left to the seed: `fromSeed` derives a tinted
      // inverse pair from the brand red, but the pills and filled buttons
      // that use these roles are meant to read as a flat black-on-white /
      // white-on-black contrast against the rest of the mode.
      inverseSurface: surfaces.inverseSurface,
      onInverseSurface: surfaces.onInverseSurface,
    );

    return ThemeData(
      brightness: brightness,
      primaryColor: primaryColor,
      fontFamily: GoogleFonts.manrope().fontFamily,
      colorScheme: colorScheme,
      extensions: <ThemeExtension<dynamic>>[surfaces],
      scaffoldBackgroundColor: scaffold,
      canvasColor: scaffold,
      cardColor: surfaces.card,
      dividerColor: surfaces.divider,
      shadowColor: surfaces.shadow,
      // No grey ripple or highlight under a finger: a tap shows only what it does.
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      textButtonTheme: TextButtonThemeData(style: _noPressOverlay),
      iconButtonTheme: IconButtonThemeData(style: _noPressOverlay),
      // Every automatic back button — an app bar with no `leading` of its own, a
      // `BackButton` — shows the app's arrow.
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (context) => const AppBackIcon(),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: appBarBackground,
        surfaceTintColor: appBarBackground,
        foregroundColor: appBarForeground,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: surfaces.card,
        surfaceTintColor: Colors.transparent,
        shadowColor: surfaces.shadow,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaces.dialog,
        surfaceTintColor: Colors.transparent,
        shadowColor: surfaces.shadow,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titleTextStyle: TextStyle(
          fontFamily: GoogleFonts.manrope().fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: surfaces.textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontFamily: GoogleFonts.manrope().fontFamily,
          fontSize: 14,
          height: 1.35,
          color: surfaces.textSecondary,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaces.dialog,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: surfaces.dialog,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: surfaces.divider,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: surfaces.iconMuted,
        textColor: surfaces.textPrimary,
        subtitleTextStyle: TextStyle(
          fontFamily: GoogleFonts.manrope().fontFamily,
          fontSize: 13,
          color: surfaces.textSecondary,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: Colors.white,
          // Disabled: grey with a light label and icon; darker in dark mode.
          disabledBackgroundColor: brightness == Brightness.dark
              ? const Color(0xFF666868)
              : const Color(0xFFA6A6AB),
          disabledForegroundColor: brightness == Brightness.dark
              ? const Color(0xFFE6E6E6)
              : Colors.white,
        ).merge(_noPressOverlay),
      ),
      // An outlined button is always the brand colour, text and border alike, in
      // light and dark: one look for every secondary action, instead of each
      // screen picking its own grey, black or white. A button that is disabled
      // keeps the hue and fades.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primaryColor,
          disabledForegroundColor: primaryColor.withValues(alpha: 0.4),
        ).merge(_noPressOverlay).copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.disabled)
                  ? primaryColor.withValues(alpha: 0.4)
                  : primaryColor,
            ),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        hintStyle: TextStyle(color: surfaces.textTertiary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: surfaces.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: surfaces.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primaryColor, width: 2),
        ),
      ),
    );
  }
}
