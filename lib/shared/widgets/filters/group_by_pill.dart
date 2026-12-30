import 'package:flutter/material.dart';

/// Group By pill styled to match
/// lib/features/inventory/pages/inventory_products_list_screen.dart
/// Usage: compute the label in the feature (e.g., via _groupByLabel)
/// and pass it here for consistent theming.
class GroupByPill extends StatelessWidget {
  final String label;
  final ThemeData theme;

  const GroupByPill({super.key, required this.label, required this.theme});

  @override
  Widget build(BuildContext context) {
    // The twin of ActiveFiltersBadge beside it: same height, same fill, same
    // type, and fully rounded ends so the two read as one pair of capsules.
    final isDark = theme.brightness == Brightness.dark;
    final fill = isDark ? Colors.white : Colors.black;
    final onFill = isDark ? Colors.black : Colors.white;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: ShapeDecoration(
        color: fill,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.layers_outlined, size: 16, color: onFill),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: onFill,
            ),
          ),
        ],
      ),
    );
  }
}
