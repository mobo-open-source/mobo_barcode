import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// The app-wide bottom navigation bar with Operations, Scan, and Count Inventory tabs.
class AppBottomNav extends StatelessWidget {
  /// How far the round scan button rises above the bar's top edge. It is painted
  /// over whatever sits directly above the bar, so a screen that puts something
  /// there — a bar of buttons — has to clear this much.
  static const double scanButtonOverhang = 40;

  final int currentIndex;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onScanPressed;

  const AppBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTabSelected,
    required this.onScanPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;
    final primary = theme.colorScheme.primary;
    // The bar's colour runs under the system gesture/navigation area, with the
    // tabs kept above it.
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      height: 90 + bottomInset,
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 20,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _NavItem(
                label: 'Operations',
                icon: HugeIcons.strokeRoundedPackage,
                isActive: currentIndex == 0,
                onTap: () => onTabSelected(0),
              ),
              const SizedBox(width: 80),
              _NavItem(
                label: 'Count Inventory',
                icon: HugeIcons.strokeRoundedTask01,
                isActive: currentIndex == 2,
                onTap: () => onTabSelected(2),
              ),
            ],
          ),

          Positioned(
            top: -scanButtonOverhang,
            left: 0,
            right: 0,
            child: Center(
              // A single pink disc, no outer ring. The ring was nearly the same
              // colour as the bar in light mode, so its faint edge showed as
              // scattered pixels.
              child: Material(
                color: primary,
                shape: const CircleBorder(),
                elevation: 4,
                shadowColor: primary.withValues(alpha: 0.4),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onScanPressed,
                  child: const SizedBox(
                    height: 72,
                    width: 72,
                    child: Center(
                      child: Icon(
                        Icons.qr_code_scanner,
                        color: Colors.white,
                        size: 32,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One entry of the bottom navigation bar.
class _NavItem extends StatelessWidget {
  final String label;
  final List<List<dynamic>> icon;
  final bool isActive;
  final VoidCallback onTap;

  const _NavItem({
    required this.label,
    required this.icon,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;

    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 70,
              height: 4,
              decoration: BoxDecoration(
                color: isActive ? primary : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 14),
            HugeIcon(
              icon: icon,
              color: isActive
                  ? primary
                  : (isDark ? Colors.white38 : const Color(0xFF9E9E9E)),
              size: 28,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                color: isActive
                    ? primary
                    : (isDark ? Colors.white38 : const Color(0xFF9E9E9E)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
