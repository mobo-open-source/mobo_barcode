import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import '../model/line_form_spec.dart';
import '../providers/count_provider.dart';
import 'line_form/operation_line_sheet.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// Shown when the inventory item list is empty, with a prompt to add the first product.
class EmptyInventoryState extends StatelessWidget {
  const EmptyInventoryState({super.key, this.topAligned = false});

  /// Sit right under whatever is above (the camera preview) instead of being
  /// centred in the free space, which leaves a gap between the two.
  final bool topAligned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;
    final size = MediaQuery.of(context).size;
    final isTablet = size.width >= 600;

    final double iconSize = isTablet ? 96 : 80;
    final double buttonWidth = isTablet ? 320 : size.width * 0.7;

    final scroll = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, topAligned ? 24 : 32, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedPackage,
            size: iconSize,
            color: surfaces.iconMuted,
          ),
          const SizedBox(height: 12),

          Text(
            'No Products Yet',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
              fontSize: isTablet ? 18 : 16,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Start by adding products or\nscanning barcodes',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: surfaces.textSecondary,
              height: 1.5,
              fontSize: isTablet ? 14 : 12,
            ),
          ),

          const SizedBox(height: 28),

          SizedBox(
            width: buttonWidth,
            child: ElevatedButton.icon(
              onPressed: () {
                final provider = context.read<CountProvider>();
                OperationLineSheet.show(
                  context,
                  operation: provider.isPickingMode
                      ? LineOperation.picking
                      : LineOperation.count,
                  documentId: provider.isPickingMode
                      ? provider.currentPickingId
                      : null,
                  isBatch: provider.isPickingMode && provider.isBatch,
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
    );
    return topAligned
        ? Align(alignment: Alignment.topCenter, child: scroll)
        : Center(child: scroll);
  }
}
