import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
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
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[850] : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? Colors.grey[800]! : Colors.grey[200]!,
          ),
          boxShadow: [
            if (!isDark)
              BoxShadow(
                color: const Color(0xFF000000).withOpacity(0.06),
                offset: const Offset(0, 6),
                blurRadius: 16,
                spreadRadius: 2,
              ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    picking.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : theme.primaryColor,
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
                    color: _getStateColor(picking.state).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _getStateLabel(picking.state),
                    style: TextStyle(
                      color: _getStateColor(picking.state),
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (picking.fromLocationName != null &&
                picking.toLocationName != null)
              Row(
                children: [
                  const Icon(
                    Icons.swap_horiz,
                    size: 14,
                    color: Color(0xFF9E9E9E),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Route: ${picking.fromLocationName} → ${picking.toLocationName}',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.grey[400] : Colors.grey[600],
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
                    color: isDark ? Colors.grey[100] : const Color(0xffC5C5C5),
                  ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Date: ${picking.scheduledDate != null ? _formatDateTime(picking.scheduledDate!) : 'N/A'}',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.grey[400] : Colors.grey[600],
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

  Color _getStateColor(String state) {
    switch (state) {
      case 'draft':
        return Colors.grey;
      case 'waiting':
      case 'confirmed':
        return Colors.green;
      case 'to_close':
        return Colors.green;
      case 'assigned':
        return Colors.blue;
      case 'done':
        return Colors.green;
      case 'cancel':
        return Colors.red;
      default:
        return Colors.grey;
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
      case 'to_close':
        return 'To Close';
      case 'cancel':
        return 'Cancelled';
      default:
        return state;
    }
  }

  String _formatDateTime(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }
}
