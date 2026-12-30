import 'package:flutter/material.dart';

/// Active filter count badge, matching the Mobo Event reference.
///
/// - Fixed height 36 · horizontal padding 12 · borderRadius 20
/// - Fill: black in light mode, white in dark mode (inverted so it doesn't
///   vanish into the dark background)
/// - Text: "N Active", fontSize 13, w600, inverse of the fill; scales down
///   rather than ellipsising when the row is tight
/// - No filters text: fontSize 12.5, grey[700], w500
///
/// If count == 0 and [hasGroupBy] is true, nothing is rendered (the group-by
/// pill already says something is applied).
class ActiveFiltersBadge extends StatelessWidget {
  final int count;
  final ThemeData theme;
  final bool hasGroupBy;

  const ActiveFiltersBadge({
    super.key,
    required this.count,
    required this.theme,
    this.hasGroupBy = false,
  });

  @override
  Widget build(BuildContext context) {
    if (count == 0) {
      if (hasGroupBy) return const SizedBox.shrink();
      return Text(
        'No filters applied',
        style: TextStyle(
          fontSize: 12.5,
          color: Colors.grey[700],
          fontWeight: FontWeight.w500,
        ),
      );
    }

    final isDark = theme.brightness == Brightness.dark;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: ShapeDecoration(
        color: isDark ? Colors.white : Colors.black,
        shape: const StadiumBorder(),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '$count Active',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.black : Colors.white,
          ),
        ),
      ),
    );
  }
}
