import 'package:flutter/material.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import '../models/picking_type_model.dart';

/// A card widget that displays a single [PickingType] (e.g. Receipts, Delivery
/// Orders, Manufacturing) in the operations list, including its name, warehouse,
/// and a pending-count badge when applicable.
class OperationCard extends StatelessWidget {
  /// The operation type to display.
  final PickingType pickingType;

  /// Called when the user taps the card.
  final VoidCallback onTap;

  /// How tall a card is at least. The loading placeholders of the Operations
  /// screen are this tall too, so the cards take their places without the list
  /// changing size.
  static const double height = 84;

  const OperationCard({
    super.key,
    required this.pickingType,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;

    final operationInfo = _getOperationInfo(pickingType.code, theme);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      constraints: const BoxConstraints(minHeight: height),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(15),
        // No outline: the card lifts off the page with a soft shadow instead.
        boxShadow: [
          BoxShadow(
            color: surfaces.shadow,
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pickingType.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                          color: surfaces.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        pickingType.warehouseName.toString(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                          color: surfaces.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),

                // The count changes as work is done; it fades to its new value
                // rather than snapping, and to the chevron when it reaches none.
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: pickingType.count > 0
                      ? Container(
                          key: ValueKey('count-${pickingType.count}'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: operationInfo.color.withValues(
                              alpha: theme.brightness == Brightness.dark
                                  ? 0.22
                                  : 0.15,
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${pickingType.count}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: operationInfo.color,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        )
                      : Icon(
                          Icons.chevron_right_rounded,
                          key: const ValueKey('chevron'),
                          color: surfaces.iconMuted,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  _OperationInfo _getOperationInfo(String code, ThemeData theme) {
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    switch (code) {
      case 'incoming':
        return _OperationInfo(
          icon: Icons.arrow_downward_rounded,
          color: cs.tertiary,
        );

      case 'outgoing':
        return _OperationInfo(
          icon: Icons.arrow_upward_rounded,
          color: cs.primary,
        );

      case 'mrp_operation':
        return _OperationInfo(
          icon: Icons.precision_manufacturing_rounded,
          color: isDark ? Colors.deepOrange.shade300 : Colors.deepOrange,
        );

      default:
        return _OperationInfo(
          icon: Icons.inventory_2_outlined,
          color: cs.primary,
        );
    }
  }
}

/// The icon and colour of a kind of operation.
class _OperationInfo {
  final IconData icon;
  final Color color;

  _OperationInfo({required this.icon, required this.color});
}
