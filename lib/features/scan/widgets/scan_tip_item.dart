import 'package:flutter/material.dart';

/// Renders a single [ScanTip] as an icon with emphasized and normal text segments.
class ScanTipItem extends StatelessWidget {
  final IconData icon;
  final String text;
  final String emphasize;

  const ScanTipItem({
    super.key,
    required this.icon,
    required this.text,
    required this.emphasize,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final baseStyle = theme.textTheme.bodyMedium?.copyWith(
      color: isDark ? Colors.white70 : Colors.black87,
      fontSize: 12,
    );

    final parts = text.split(emphasize);

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withOpacity(0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: theme.colorScheme.primary, size: 15),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: baseStyle,
              children: [
                TextSpan(text: parts.first),
                TextSpan(
                  text: emphasize,
                  style: baseStyle?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black,
                  ),
                ),
                if (parts.length > 1) TextSpan(text: parts[1]),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
