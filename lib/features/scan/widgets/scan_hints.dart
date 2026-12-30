import 'package:flutter/material.dart';

import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// The panel at the bottom of the scanner that says what can be scanned.
///
/// The main scan screen reads four kinds of barcode — a product, a tracking
/// number, an operation type, a picking. The scanner is also opened only to pick
/// a product (adding one to a transfer, or to a scrap), and there it hands the
/// scanned code straight back whatever it is; [productOnly] shows just the one
/// hint that applies, instead of three that would not do anything.
class ScanHints extends StatelessWidget {
  const ScanHints({super.key, this.productOnly = false});

  /// Whether the scanner was opened to pick a product and nothing else.
  final bool productOnly;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 64),
      decoration: BoxDecoration(
        // White in light mode, the dark card colour in dark mode.
        color: context.surfaces.card.withValues(alpha: 0.95),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 20,
            offset: const Offset(0, -5),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _Hint(
            icon: Icons.inventory_2_outlined,
            text: 'Scan A Product Or Its Packaging To Locate It',
            boldText: 'Product',
          ),
          if (!productOnly) ...const [
            _Hint(
              icon: Icons.local_shipping_outlined,
              text: 'Scan A Tracking Number To Find A Transfer',
              boldText: 'Tracking Number',
            ),
            _Hint(
              icon: Icons.settings_outlined,
              text: 'Scan An Operation Type To Start It',
              boldText: 'Operation Type',
            ),
            _Hint(
              icon: Icons.assignment_outlined,
              text: 'Scan A Picking To Open It',
              boldText: 'Picking',
            ),
          ],
        ],
      ),
    );
  }
}

/// One line of advice on the scan screen.
class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text, required this.boldText});

  final IconData icon;
  final String text;
  final String boldText;

  @override
  Widget build(BuildContext context) {
    final parts = text.split(boldText);
    final surfaces = context.surfaces;
    final isDark = context.isDarkMode;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              // A pale pink chip on the light panel; a tint of the brand colour
              // on the dark one, where pale pink would glare.
              color: isDark
                  ? Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: 0.22)
                  : const Color(0xFFFFEBEB),
              borderRadius: BorderRadius.circular(8),
            ),
            // `accent` is the brand red lightened to stay readable on the dark
            // card; the raw red only reaches ~2.4:1 there.
            child: Icon(
              icon,
              color: isDark ? surfaces.accent : const Color(0xFFB71C1C),
              size: 20,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(
                  color: isDark
                      ? surfaces.textSecondary
                      : const Color(0xFF444444),
                  fontSize: 14,
                  height: 1.3,
                ),
                children: [
                  TextSpan(text: parts[0]),
                  TextSpan(
                    text: boldText,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isDark ? surfaces.textPrimary : Colors.black,
                    ),
                  ),
                  if (parts.length > 1) TextSpan(text: parts[1]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
