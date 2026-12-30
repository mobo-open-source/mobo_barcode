import 'package:flutter/material.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';

import '../../core/theme/app_surfaces.dart';

/// The bar of buttons fixed to the foot of a screen — Validate, Produce, Put in
/// Pack, Add Component — one look for all of them: buttons side by side on a card
/// surface with a hairline above and a soft lift, clear of the home indicator.
///
/// Use as a `Scaffold.bottomNavigationBar`, so the buttons stay put while the list
/// scrolls. Each child takes an equal share of the width; build them with
/// [BottomActionBar.outlined] and [BottomActionBar.filled] so they match (the
/// inventory count uses those two on their own, in its list).
class BottomActionBar extends StatelessWidget {
  /// The buttons, left to right.
  final List<Widget> children;

  const BottomActionBar({super.key, required this.children});

  static const _padding = EdgeInsets.symmetric(vertical: 14);
  static final _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );

  /// A secondary action: outlined, in the theme's primary colour for border and
  /// label (the theme sets both).
  static Widget outlined({
    Key? key,
    required VoidCallback? onPressed,
    required Widget icon,
    required String label,
  }) {
    return OutlinedButton.icon(
      key: key,
      onPressed: onPressed,
      icon: icon,
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        padding: _padding,
        shape: _shape,
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    );
  }

  /// The main action: filled with the primary colour. While [working] it keeps
  /// that colour, slightly softened, so a spinner in [icon] reads as the button
  /// working; when it is merely unavailable it greys out.
  static Widget filled(
    BuildContext context, {
    Key? key,
    required VoidCallback? onPressed,
    required Widget icon,
    required String label,
    bool working = false,
  }) {
    final theme = Theme.of(context);
    final style = ElevatedButton.styleFrom(
      backgroundColor: theme.primaryColor,
      foregroundColor: Colors.white,
      disabledBackgroundColor: working
          ? theme.primaryColor.withValues(alpha: 0.75)
          : (theme.brightness == Brightness.dark
                ? const Color(0xFF666868)
                : const Color(0xFFA6A6AB)),
      disabledForegroundColor: theme.brightness == Brightness.dark
          ? const Color(0xFFE6E6E6)
          : Colors.white,
      elevation: 0,
      padding: _padding,
      shape: _shape,
      textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    );
    return ElevatedButton.icon(
      key: key,
      onPressed: onPressed,
      icon: icon,
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: style,
    );
  }

  /// The app's staggered-dots wave, sized to sit inside a button.
  ///
  /// Built straight from the animation rather than through `LoadingWidget`,
  /// which wraps itself in a `Center` — in a button's icon slot that grows to
  /// fill the whole height available and stretches the button down the screen.
  static Widget dotsWave(Color color) => SizedBox(
    width: 28,
    height: 20,
    child: FittedBox(
      child: LoadingAnimationWidget.staggeredDotsWave(color: color, size: 24),
    ),
  );

  /// The loading mark for a button's icon slot — the dots wave, everywhere.
  static Widget spinner(Color color) => dotsWave(color);

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;

    return Material(
      color: surfaces.card,
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: surfaces.border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: children[i]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
