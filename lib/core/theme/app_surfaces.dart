import 'package:flutter/material.dart';

/// Design tokens for every elevated surface in the app — cards, dialogs,
/// bottom sheets, list tiles and the shimmer placeholders that stand in for
/// them while loading.
///
/// Registered on both [ThemeData]s in `AppTheme`, so a widget never has to
/// branch on `Brightness` itself. Read it with `context.surfaces`:
///
/// ```dart
/// final s = context.surfaces;
/// Container(decoration: BoxDecoration(color: s.card, boxShadow: s.cardShadow));
/// ```
@immutable
class AppSurfaces extends ThemeExtension<AppSurfaces> {
  /// Background of a card sitting directly on the scaffold.
  final Color card;

  /// Recessed fill *inside* a card — image placeholders, chips, steppers.
  final Color cardMuted;

  /// Background of a dialog, which floats above the scaffold and so reads one
  /// step lighter than [card] in dark mode.
  final Color dialog;

  /// Hairline border around cards and tiles.
  final Color border;

  /// Border for interactive outlines (buttons, input fields, steppers).
  final Color borderStrong;

  /// Divider / separator lines.
  final Color divider;

  /// Highest-contrast body text.
  final Color textPrimary;

  /// Supporting text — subtitles, secondary values.
  final Color textSecondary;

  /// De-emphasised text — captions, hints, units.
  final Color textTertiary;

  /// Non-semantic icon colour on card surfaces.
  final Color iconMuted;

  /// Brand colour tuned for *text and icons* on a card or dialog surface.
  ///
  /// The raw brand red only reaches ~2.4:1 against the dark card, so dark mode
  /// uses a lightened tint. Keep using `primaryColor` for filled buttons and
  /// tinted chip backgrounds — this token is for foreground use.
  final Color accent;

  /// Positive / success foreground, readable on both card surfaces.
  final Color success;

  /// Warning foreground, readable on both card surfaces.
  final Color warning;

  /// Destructive / negative foreground, readable on both card surfaces.
  final Color danger;

  /// Fill for text fields on a card or dialog surface.
  final Color inputFill;

  /// Shadow colour, already carrying the right opacity for the mode.
  final Color shadow;

  /// Modal barrier behind dialogs.
  final Color barrier;

  /// Shimmer base colour for loading placeholders.
  final Color shimmerBase;

  /// Shimmer sweep colour for loading placeholders.
  final Color shimmerHighlight;

  /// Background of high-contrast "pill" elements — filter badges, group-by
  /// pills, and the filled buttons on empty/list states. Deliberately the
  /// opposite of the mode's own background: black in light mode, white in
  /// dark. Feeds [ColorScheme.inverseSurface].
  final Color inverseSurface;

  /// Text and icons drawn on [inverseSurface]. Feeds
  /// [ColorScheme.onInverseSurface].
  final Color onInverseSurface;

  const AppSurfaces({
    required this.card,
    required this.cardMuted,
    required this.dialog,
    required this.border,
    required this.borderStrong,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.iconMuted,
    required this.accent,
    required this.success,
    required this.warning,
    required this.danger,
    required this.inputFill,
    required this.shadow,
    required this.barrier,
    required this.shimmerBase,
    required this.shimmerHighlight,
    required this.inverseSurface,
    required this.onInverseSurface,
  });

  /// Light-mode tokens.
  static const AppSurfaces light = AppSurfaces(
    card: Color(0xFFFFFFFF),
    cardMuted: Color(0xFFF1F3F5),
    dialog: Color(0xFFFFFFFF),
    border: Color(0xFFE0E0E0),
    borderStrong: Color(0xFFD5D9DE),
    divider: Color(0xFFE0E0E0),
    textPrimary: Color(0xFF101010),
    textSecondary: Color(0xFF666666),
    textTertiary: Color(0xFF939BA6),
    iconMuted: Color(0xFF9AA0A8),
    accent: Color(0xFFC03355),
    success: Color(0xFF4CAF50),
    warning: Color(0xFFFF9800),
    danger: Color(0xFFD32F2F),
    inputFill: Color(0xFFEBEEF4),
    shadow: Color(0x0D000000),
    barrier: Color(0x8A000000),
    shimmerBase: Color(0xFFE8EEF2),
    shimmerHighlight: Color(0xFFF7FAFC),
    inverseSurface: Color(0xFF000000),
    onInverseSurface: Color(0xFFFFFFFF),
  );

  /// Dark-mode tokens.
  ///
  /// A neutral grey ramp — no blue tint — so the brand red is the only hue on
  /// screen. Elevation is expressed as lightness, not shadow: the scaffold is
  /// `#202020`, cards step up to `#2F2F2F`, dialogs to `#363636`. Shadows in
  /// dark mode only deepen the separation, they never create it.
  static const AppSurfaces dark = AppSurfaces(
    card: Color(0xFF303030),
    cardMuted: Color(0xFF3A3A3A),
    dialog: Color(0xFF1E1E1E),
    border: Color(0xFF424242),
    borderStrong: Color(0xFF4D4D4D),
    divider: Color(0xFF424242),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFBDBDBD),
    textTertiary: Color(0xFF9CA3AF),
    iconMuted: Color(0xFFBDBDBD),
    accent: Color(0xFFEE7E9A),
    success: Color(0xFF6BD48C),
    warning: Color(0xFFF3B24A),
    danger: Color(0xFFF07A7A),
    inputFill: Color(0xFF2C2C2C),
    shadow: Color(0x66000000),
    barrier: Color(0xB3000000),
    shimmerBase: Color(0xFF2A2A2A),
    shimmerHighlight: Color(0xFF3A3A3A),
    inverseSurface: Color(0xFFFFFFFF),
    onInverseSurface: Color(0xFF000000),
  );

  /// Standard drop shadow for a card resting on the scaffold.
  List<BoxShadow> get cardShadow => [
    BoxShadow(color: shadow, blurRadius: 10, offset: const Offset(0, 4)),
  ];

  /// Softer, wider shadow for grouped/section cards.
  List<BoxShadow> get sectionShadow => [
    BoxShadow(
      color: shadow,
      blurRadius: 16,
      spreadRadius: 2,
      offset: const Offset(0, 6),
    ),
  ];

  /// Pronounced shadow for floating surfaces (dialogs, hero cards).
  List<BoxShadow> get floatingShadow => [
    BoxShadow(color: shadow, blurRadius: 20, offset: const Offset(0, 10)),
  ];

  @override
  AppSurfaces copyWith({
    Color? card,
    Color? cardMuted,
    Color? dialog,
    Color? border,
    Color? borderStrong,
    Color? divider,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? iconMuted,
    Color? accent,
    Color? success,
    Color? warning,
    Color? danger,
    Color? inputFill,
    Color? shadow,
    Color? barrier,
    Color? shimmerBase,
    Color? shimmerHighlight,
    Color? inverseSurface,
    Color? onInverseSurface,
  }) {
    return AppSurfaces(
      card: card ?? this.card,
      cardMuted: cardMuted ?? this.cardMuted,
      dialog: dialog ?? this.dialog,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      divider: divider ?? this.divider,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      iconMuted: iconMuted ?? this.iconMuted,
      accent: accent ?? this.accent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      inputFill: inputFill ?? this.inputFill,
      shadow: shadow ?? this.shadow,
      barrier: barrier ?? this.barrier,
      shimmerBase: shimmerBase ?? this.shimmerBase,
      shimmerHighlight: shimmerHighlight ?? this.shimmerHighlight,
      inverseSurface: inverseSurface ?? this.inverseSurface,
      onInverseSurface: onInverseSurface ?? this.onInverseSurface,
    );
  }

  @override
  AppSurfaces lerp(ThemeExtension<AppSurfaces>? other, double t) {
    if (other is! AppSurfaces) return this;
    return AppSurfaces(
      card: Color.lerp(card, other.card, t)!,
      cardMuted: Color.lerp(cardMuted, other.cardMuted, t)!,
      dialog: Color.lerp(dialog, other.dialog, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      iconMuted: Color.lerp(iconMuted, other.iconMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      inputFill: Color.lerp(inputFill, other.inputFill, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      barrier: Color.lerp(barrier, other.barrier, t)!,
      shimmerBase: Color.lerp(shimmerBase, other.shimmerBase, t)!,
      shimmerHighlight: Color.lerp(
        shimmerHighlight,
        other.shimmerHighlight,
        t,
      )!,
      inverseSurface: Color.lerp(inverseSurface, other.inverseSurface, t)!,
      onInverseSurface: Color.lerp(
        onInverseSurface,
        other.onInverseSurface,
        t,
      )!,
    );
  }
}

/// Convenience accessors for the surface tokens.
extension AppSurfacesX on BuildContext {
  /// The [AppSurfaces] tokens for the active theme.
  ///
  /// Falls back to the light/dark defaults if a widget is built under a
  /// [ThemeData] that has not registered the extension (e.g. in a test that
  /// uses a bare `ThemeData()`).
  AppSurfaces get surfaces {
    final theme = Theme.of(this);
    return theme.extension<AppSurfaces>() ??
        (theme.brightness == Brightness.dark
            ? AppSurfaces.dark
            : AppSurfaces.light);
  }

  /// Whether the active theme is dark. Prefer [surfaces] over branching on
  /// this, but it remains useful for asset and semantic-colour swaps.
  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;
}
