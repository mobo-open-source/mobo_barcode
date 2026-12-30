import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import '../../count/model/line_form_spec.dart';
import '../../count/providers/count_provider.dart';
import '../../count/widgets/line_form/operation_line_sheet.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// Empty-state placeholder shown inside a manufacturing order detail page when
/// no move lines have been added yet. Displays an icon, a short message, and
/// an "Add Product" button that opens [OperationLineSheet].
class EmptyManufactureState extends StatelessWidget {
  /// The ID of the manufacturing order whose lines are being managed, or null
  /// when creating a new order.
  final int? moid;

  /// The ID of the picking type used to scope the bottom sheet search.
  final int pickingTypeId;

  /// Called with the new order's id once the first product — the one to
  /// produce — has created and confirmed it.
  final ValueChanged<int>? onCreated;

  const EmptyManufactureState({
    super.key,
    this.moid,
    required this.pickingTypeId,
    this.onCreated,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;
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
                    ? Colors.white.withValues(alpha: 0.05)
                    : const Color(0xFFF2F2F2),
                borderRadius: BorderRadius.circular(32),
              ),
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedPackage,
                  size: iconSize,
                  color: surfaces.iconMuted,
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
              moid == null
                  ? 'Start by adding the product\nyou want to produce'
                  : 'Start by adding products or\nscanning barcodes',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: surfaces.textSecondary,
                height: 1.5,
                fontSize: isTablet ? 14 : 12,
              ),
            ),

            const SizedBox(height: 32),

            SizedBox(
              width: buttonWidth,
              child: ElevatedButton.icon(
                onPressed: () async {
                  final saved = await OperationLineSheet.show(
                    context,
                    operation: LineOperation.manufacturing,
                    documentId: moid,
                    pickingTypeId: pickingTypeId,
                  );
                  if (saved != true || !context.mounted) return;
                  // A successful save loaded the new order into the provider.
                  final id = context.read<CountProvider>().manufacturingId;
                  if (id != null) onCreated?.call(id);
                },
                icon: const Icon(Icons.add, size: 20),
                label: Text(moid == null ? 'Add Product to Produce' : 'Add Product'),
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
