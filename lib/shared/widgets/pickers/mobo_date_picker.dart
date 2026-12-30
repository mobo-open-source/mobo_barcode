import 'package:flutter/material.dart';

import '../../design/mobo_tokens.dart';

/// The one branded calendar and clock for the whole app.
///
/// Every date field used to call the raw `showDatePicker` with its own copy of
/// the theming override, and most of those copies hardcoded
/// `ColorScheme.light(...)` — so opening a date field while the app was in dark
/// mode popped a plain white calendar over a dark screen. Two call sites set no
/// theme at all and got Flutter's stock blue.
///
/// Both pickers here resolve their colours from the active theme, so they are
/// branded in light and legible in dark.
Future<DateTime?> showMoboDatePicker(
  BuildContext context, {
  DateTime? initialDate,
  DateTime? firstDate,
  DateTime? lastDate,
  String? helpText,
  String? cancelText,
  String? confirmText,
}) {
  return showDatePicker(
    context: context,
    initialDate: initialDate ?? DateTime.now(),
    firstDate: firstDate ?? DateTime(2000),
    lastDate: lastDate ?? DateTime(2100),
    helpText: helpText,
    cancelText: cancelText,
    confirmText: confirmText,
    builder: (context, child) =>
        Theme(data: _pickerTheme(context), child: child!),
  );
}

Future<TimeOfDay?> showMoboTimePicker(
  BuildContext context, {
  TimeOfDay? initialTime,
  String? helpText,
  String? cancelText,
  String? confirmText,
}) {
  return showTimePicker(
    context: context,
    initialTime: initialTime ?? TimeOfDay.now(),
    helpText: helpText,
    cancelText: cancelText,
    confirmText: confirmText,
    builder: (context, child) =>
        Theme(data: _pickerTheme(context), child: child!),
  );
}

/// Shared by both pickers, so a date and the time that follows it look like one
/// flow rather than two dialogs from different apps.
ThemeData _pickerTheme(BuildContext context) {
  final theme = Theme.of(context);
  final colors = context.mobo;
  final primary = colors.primary;
  final surface = colors.isDark ? Colors.grey[850]! : Colors.white;
  final onSurface = colors.isDark ? Colors.white : Colors.black;
  final muted = colors.isDark ? Colors.grey[800]! : Colors.grey[100]!;

  /// White on the brand fill, the normal text colour otherwise.
  WidgetStateProperty<Color?> selectedForeground() =>
      WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? Colors.white : onSurface,
      );

  WidgetStateProperty<Color?> selectedBackground() =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? primary
            : Colors.transparent,
      );

  return theme.copyWith(
    colorScheme: theme.colorScheme.copyWith(
      primary: primary,
      onPrimary: Colors.white,
      surface: surface,
      onSurface: onSurface,
      surfaceContainerHighest: muted,
      onSurfaceVariant: colors.isDark ? Colors.grey[300] : Colors.grey[700],
    ),
    dialogTheme: DialogThemeData(backgroundColor: surface),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: primary,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: surface,
      headerBackgroundColor: primary,
      headerForegroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoboRadius.sheetTop),
      ),
      dayForegroundColor: selectedForeground(),
      dayBackgroundColor: selectedBackground(),
      // Today reads as the brand colour until it is the chosen day, at which
      // point it has to invert like any other selected cell.
      todayForegroundColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? Colors.white : primary,
      ),
      todayBackgroundColor: selectedBackground(),
      todayBorder: BorderSide(color: primary),
      yearForegroundColor: selectedForeground(),
      yearBackgroundColor: selectedBackground(),
      rangePickerBackgroundColor: surface,
      rangePickerHeaderBackgroundColor: primary,
      rangePickerHeaderForegroundColor: Colors.white,
      rangeSelectionBackgroundColor: primary.withValues(alpha: 0.1),
      rangeSelectionOverlayColor: WidgetStateProperty.all(
        primary.withValues(alpha: 0.1),
      ),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoboRadius.sheetTop),
      ),
      hourMinuteTextColor: onSurface,
      hourMinuteColor: muted,
      dayPeriodTextColor: onSurface,
      dayPeriodColor: muted,
      dialHandColor: primary,
      dialBackgroundColor: muted,
      dialTextColor: onSurface,
      entryModeIconColor: onSurface,
      hourMinuteTextStyle: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.bold,
        color: onSurface,
      ),
      dayPeriodTextStyle: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w500,
        color: onSurface,
      ),
    ),
  );
}
