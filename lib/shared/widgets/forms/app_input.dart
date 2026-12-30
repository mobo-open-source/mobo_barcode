import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/theme/app_surfaces.dart';

/// How every text field in the app looks: the profile screen's.
///
/// A 12-radius box filled with the input colour, **no outline** at rest and the
/// brand colour's 1px outline while it is being typed in. An icon sits at its left,
/// the text is 14px semibold, and the hint is grey italic.
///
/// Two ways to build one, both the same to the eye:
///
/// * [decoration] — an [InputDecoration] for a plain `TextField`/`TextFormField`,
///   the way a login form is made; errors and validators work as usual.
/// * [AppInputBox] — a box to put a bare field in ([bare]), for fields with
///   something more in them: a unit, a button, a lock.
abstract final class AppInput {
  static const double radius = 12;
  static const double iconSize = 20;

  /// The room around a field's text.
  static const EdgeInsets contentPadding = EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 14,
  );

  /// What the operator types: 16px regular.
  static TextStyle textStyle(BuildContext context, {bool muted = false}) {
    final surfaces = context.surfaces;
    return TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      height: 1.2,
      letterSpacing: 0,
      color: muted ? surfaces.textSecondary : surfaces.textPrimary,
    );
  }

  /// What an empty field says: grey italic.
  static TextStyle hintStyle(BuildContext context) => TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w400,
    fontStyle: FontStyle.italic,
    height: 1.2,
    letterSpacing: 0,
    color: Colors.grey[500],
  );

  /// The colour of a field's icon.
  static Color iconColor(BuildContext context) => context.surfaces.textPrimary;

  /// The colour of a field's box.
  static Color fill(BuildContext context, {bool muted = false}) =>
      muted ? context.surfaces.cardMuted : context.surfaces.inputFill;

  /// The box's outline: none at rest; the brand colour when [focused]; red for an
  /// [error].
  static Color outline(
    BuildContext context, {
    bool focused = false,
    bool error = false,
  }) {
    if (error) return context.surfaces.danger;
    if (focused) return Theme.of(context).primaryColor;
    return Colors.transparent;
  }

  static OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(radius),
    borderSide: BorderSide(color: color, width: 1),
  );

  /// The decoration of a plain text field.
  static InputDecoration decoration(
    BuildContext context, {
    String? hint,
    List<List<dynamic>>? icon,
    Widget? suffixIcon,
    String? suffixText,
    bool enabled = true,
  }) {
    final surfaces = context.surfaces;
    final primary = Theme.of(context).primaryColor;
    return InputDecoration(
      hintText: hint,
      hintStyle: hintStyle(context),
      isDense: true,
      filled: true,
      fillColor: fill(context, muted: !enabled),
      // With an icon, the text starts where the profile's does: 16 + 20 + 12.
      contentPadding: icon == null
          ? contentPadding
          : const EdgeInsets.fromLTRB(0, 14, 16, 14),
      prefixIcon: icon == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(left: 16, right: 12),
              child: HugeIcon(
                icon: icon,
                size: iconSize,
                color: iconColor(context),
              ),
            ),
      prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
      suffixIcon: suffixIcon,
      suffixText: suffixText,
      suffixStyle: textStyle(context, muted: true),
      border: border(Colors.transparent),
      enabledBorder: border(Colors.transparent),
      disabledBorder: border(Colors.transparent),
      focusedBorder: border(primary),
      errorBorder: border(surfaces.danger),
      focusedErrorBorder: border(surfaces.danger),
      errorStyle: TextStyle(fontSize: 12, color: surfaces.danger),
    );
  }

  /// The decoration of a field that sits in an [AppInputBox]: nothing of its own,
  /// whatever the theme's input style is.
  static InputDecoration bare(BuildContext context, {String? hint}) =>
      InputDecoration(
        hintText: hint,
        hintStyle: hintStyle(context),
        isDense: true,
        isCollapsed: true,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      );
}

/// The box of a field: the profile screen's — filled, 12-radius, no outline until
/// the field in it has the focus. Put a field decorated with [AppInput.bare] in it.
///
/// A [muted] box is a field the operator cannot change; an [error] one has a red
/// outline.
class AppInputBox extends StatelessWidget {
  /// The icon at the left, or none.
  final List<List<dynamic>>? icon;

  /// The field.
  final Widget child;

  /// What sits at the right of the field: a unit, a clear button, a lock.
  final Widget? trailing;

  final bool muted;
  final bool error;

  /// Called when the box is tapped — for a box whose field is not a text field.
  final VoidCallback? onTap;

  const AppInputBox({
    super.key,
    required this.child,
    this.icon,
    this.trailing,
    this.muted = false,
    this.error = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // A box that is not a field to type in has nothing to focus.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          final box = Container(
            padding: AppInput.contentPadding,
            decoration: BoxDecoration(
              color: AppInput.fill(context, muted: muted),
              borderRadius: BorderRadius.circular(AppInput.radius),
              border: Border.all(
                color: AppInput.outline(
                  context,
                  focused: focused,
                  error: error,
                ),
                width: 1,
              ),
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  HugeIcon(
                    icon: icon!,
                    size: AppInput.iconSize,
                    color: muted
                        ? context.surfaces.textTertiary
                        : AppInput.iconColor(context),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(child: child),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          );
          return onTap == null
              ? box
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: box,
                );
        },
      ),
    );
  }
}
