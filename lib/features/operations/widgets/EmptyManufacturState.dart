import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/features/operations/widgets/manufacture_bottom_sheet.dart';

/// Empty-state placeholder shown inside a manufacturing order detail page when
/// no move lines have been added yet. Displays an icon, a short message, and
/// an "Add Product" button that opens [ManufactureBottomSheet].
class EmptyManufactureState extends StatelessWidget {
  /// The ID of the manufacturing order whose lines are being managed, or null
  /// when creating a new order.
  final int? moid;

  /// The ID of the picking type used to scope the bottom sheet search.
  final int pickingTypeId;

  const EmptyManufactureState({super.key, this.moid, required this.pickingTypeId});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final size = MediaQuery.of(context).size;
    final isTablet = size.width >= 600;

    final double iconBoxSize = isTablet ? 180 : 140;
    final double iconSize = isTablet ? 96 : 80;
    final double buttonWidth = isTablet ? 320 : size.width * 0.7;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          children: [
            Container(
              width: iconBoxSize,
              height: iconBoxSize,
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.05)
                    : const Color(0xFFF2F2F2),
                borderRadius: BorderRadius.circular(32),
              ),
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedPackage,
                  size: iconSize,
                  color: isDark ? Colors.white38 : Colors.black26,
                ),
              ),
            ),

            const SizedBox(height: 20),

            Text(
              'No Products Yet',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                fontSize: isTablet ? 18 : 16,
              ),
            ),

            const SizedBox(height: 8),

            Text(
              'Start by adding products or\nscanning barcodes',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isDark ? Colors.white60 : Colors.black54,
                height: 1.5,
                fontSize: isTablet ? 14 : 12,
              ),
            ),

            const SizedBox(height: 32),

            SizedBox(
              width: buttonWidth,
              child: ElevatedButton.icon(
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (context) => ManufactureBottomSheet(
                      pickingId: moid,
                      pickingTypeid: pickingTypeId,
                    ),
                  );
                },
                icon: const Icon(Icons.add, size: 20),
                label: const Text('Add Product'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.primaryColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
