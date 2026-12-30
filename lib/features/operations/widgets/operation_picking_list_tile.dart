import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import '../models/picking_model.dart';

/// A list tile that displays summary information for a single [Picking] record,
/// including its reference name, state badge, route, and scheduled date.
class OperationPickingListTile extends StatelessWidget {
  /// The picking record to display.
  final Picking picking;

  /// Whether the host page is in dark mode, used to select appropriate colours.
  final bool isDark;

  /// Called when the user taps the tile, or null to disable interaction.
  final VoidCallback? onTap;

  const OperationPickingListTile({
    super.key,
    required this.picking,
    required this.isDark,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final stateColor = _getStateColor(picking.state, surfaces);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: surfaces.card,
          borderRadius: BorderRadius.circular(12),
          boxShadow: surfaces.sectionShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (picking.isStarred) ...[
                  Icon(Icons.star_rounded, size: 18, color: surfaces.warning),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    picking.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: surfaces.accent,
                      letterSpacing: -0.1,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: stateColor.withValues(alpha: isDark ? 0.22 : 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _getStateLabel(picking.state),
                    style: TextStyle(
                      color: stateColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // A manufacturing order: what is being made and how much — the line
            // Odoo's own barcode card shows under the order's name.
            if (picking.productName != null) ...[
              Row(
                children: [
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 14,
                    color: surfaces.iconMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _productLine(picking),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: surfaces.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
            if (picking.fromLocationName != null &&
                picking.toLocationName != null)
              Row(
                children: [
                  Icon(
                    Icons.swap_horiz,
                    size: 14,
                    color: surfaces.iconMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Route: ${picking.fromLocationName} → ${picking.toLocationName}',
                      style: TextStyle(
                        fontSize: 12,
                        color: surfaces.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                    ),
                  ),
                ],
              ),
            if (picking.fromLocationName != null &&
                picking.toLocationName != null)
              const SizedBox(height: 4),
            Row(
              children: [
                if (picking.scheduledDate != null)
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedCalendar03,
                    size: 14,
                    color: surfaces.iconMuted,
                  ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Date: ${picking.scheduledDate != null ? _formatDateTime(picking.scheduledDate!) : 'N/A'}',
                    style: TextStyle(
                      fontSize: 12,
                      color: surfaces.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Color _getStateColor(String state, AppSurfaces surfaces) {
    switch (state) {
      case 'waiting':
      case 'confirmed':
      case 'progress':
      case 'to_close':
      case 'done':
        return surfaces.success;
      case 'assigned':
        return isDark ? Colors.blue.shade300 : Colors.blue;
      case 'cancel':
        return surfaces.danger;
      case 'draft':
      default:
        return surfaces.iconMuted;
    }
  }

  String _getStateLabel(String state) {
    switch (state) {
      case 'draft':
        return 'Draft';
      case 'waiting':
        return 'Waiting Another Operation';
      case 'confirmed':
        return 'Confirmed';
      case 'assigned':
        return 'Ready';
      case 'done':
        return 'Done';
      case 'progress':
        return 'In Progress';
      case 'to_close':
        return 'To Close';
      case 'cancel':
        return 'Cancelled';
      default:
        return state;
    }
  }

  /// "Bike - 4 Units": the product, then the quantity ordered and its unit.
  String _productLine(Picking picking) {
    final qty = picking.productQty;
    if (qty == null) return picking.productName!;
    final shown = qty == qty.roundToDouble() ? '${qty.toInt()}' : '$qty';
    final unit = picking.uom != null ? ' ${picking.uom}' : '';
    return '${picking.productName} - $shown$unit';
  }

  String _formatDateTime(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }
}
