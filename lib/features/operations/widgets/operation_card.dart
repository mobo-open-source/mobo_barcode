import 'package:flutter/material.dart';
import '../models/picking_type_model.dart';

/// A card widget that displays a single [PickingType] (e.g. Receipts, Delivery
/// Orders, Manufacturing) in the operations list, including its name, warehouse,
/// and a pending-count badge when applicable.
class OperationCard extends StatelessWidget {
  /// The operation type to display.
  final PickingType pickingType;

  /// Called when the user taps the card.
  final VoidCallback onTap;

  const OperationCard({
    super.key,
    required this.pickingType,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final operationInfo = _getOperationInfo(pickingType.code, theme);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.grey.shade200,
          width: 1,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(12),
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
                          fontSize: 15,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pickingType.warehouseName.toString(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.textTheme.bodySmall?.color?.withOpacity(
                            0.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                if (pickingType.count > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: operationInfo.color.withOpacity(0.15),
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
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    color: theme.colorScheme.outline,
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
          color: Colors.deepOrange,
        );

      default:
        return _OperationInfo(
          icon: Icons.inventory_2_outlined,
          color: cs.primary,
        );
    }
  }
}

class _OperationInfo {
  final IconData icon;
  final Color color;

  _OperationInfo({required this.icon, required this.color});
}
