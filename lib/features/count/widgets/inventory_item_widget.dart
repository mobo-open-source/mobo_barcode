import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import '../../../core/services/haptics_service.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import '../model/inventory_item_model.dart';
import 'quantity_stepper.dart';
import '../../../shared/widgets/images/base64_image.dart';
import '../providers/count_provider.dart';

/// What the card's menu offers.
enum ItemMenuAction { edit, delete }

/// Displays a single [InventoryItem] card with a product image, fulfillment
/// badge, lot/serial chip, a quantity stepper, and a menu — Edit, and Delete where
/// Odoo allows it.
class InventoryItemWidget extends StatelessWidget {
  final InventoryItem item;
  final VoidCallback? onEdit;

  /// Deletes the line; null where the line cannot be deleted (Odoo hides the
  /// trash button for a line that was reserved), so the menu has no Delete.
  final VoidCallback? onDelete;

  /// Saves the new quantity; a returned future keeps the stepper busy until it
  /// is done.
  final FutureOr<void> Function(double)? onQuantityChanged;

  /// Shows the quantity without the edit button and the stepper — for the rows
  /// of a finished or cancelled order, which Odoo's barcode screen does not let
  /// the operator change either.
  final bool readOnly;

  const InventoryItemWidget({
    super.key,
    required this.item,
    this.onEdit,
    this.onDelete,
    this.onQuantityChanged,
    this.readOnly = false,
  });

  Color _getFulfillmentColor(AppSurfaces surfaces) {
    if (item.isFulfilled) return surfaces.success;
    if (item.isPartiallyScanned) return surfaces.warning;
    return surfaces.iconMuted;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;
    final isDark = theme.brightness == Brightness.dark;
    final isPickingMode = context.watch<CountProvider>().isPickingMode;
    final fulfillmentColor = _getFulfillmentColor(surfaces);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: surfaces.border, width: 1),
        boxShadow: surfaces.cardShadow,
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: surfaces.cardMuted,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: item.image == null
                        ? Icon(
                            Icons.inventory_2_outlined,
                            color: surfaces.iconMuted,
                          )
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            // Decoded once and kept, so a tap on the stepper does
                            // not reload the picture.
                            child: Base64Image(
                              data: item.image!,
                              width: 80,
                              height: 80,
                              errorBuilder: (context) => Icon(
                                Icons.broken_image_outlined,
                                color: surfaces.iconMuted,
                              ),
                            ),
                          ),
                  ),
                  if (item.isFulfilled)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: surfaces.success,
                          shape: BoxShape.circle,
                          border: Border.all(color: surfaces.card, width: 2),
                        ),
                        child: Icon(
                          Icons.check,
                          color: isDark ? Colors.black87 : Colors.white,
                          size: 16,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 16),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            item.productCode,
                            style: TextStyle(
                              color: surfaces.accent,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (!readOnly && (onEdit != null || onDelete != null))
                          _ItemMenu(
                            canEdit: onEdit != null,
                            canDelete: onDelete != null,
                            onSelected: (action) {
                              unawaited(HapticsService.selection());
                              switch (action) {
                                case ItemMenuAction.edit:
                                  onEdit?.call();
                                case ItemMenuAction.delete:
                                  onDelete?.call();
                              }
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.name,
                      style: TextStyle(
                        color: surfaces.textSecondary,
                        fontSize: 13,
                      ),
                    ),

                    if (item.lotName != null && item.lotName!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.primaryColor.withValues(
                            alpha: isDark ? 0.22 : 0.1,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'Lot/Serial: ${item.lotName}',
                          style: TextStyle(
                            color: surfaces.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: RichText(
                                      overflow: TextOverflow.ellipsis,
                                      text: TextSpan(
                                        children: [
                                          TextSpan(
                                            text:
                                                '${item.scannedQuantity.toInt()}',
                                            style: TextStyle(
                                              color: surfaces.textPrimary,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 16,
                                            ),
                                          ),
                                          TextSpan(
                                            text:
                                                '/${item.demandQuantity.toInt()}',
                                            style: TextStyle(
                                              color: surfaces.textSecondary,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 16,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (item.isFulfilled)
                                    Icon(
                                      Icons.check_circle,
                                      color: surfaces.success,
                                      size: 18,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isPickingMode ? 'Scanned' : 'Counted',
                                style: TextStyle(
                                  color: surfaces.textTertiary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),

                        if (readOnly)
                          Text(
                            '${item.quantity.toInt()}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: surfaces.textPrimary,
                            ),
                          )
                        else
                          QuantityStepper(
                            value: item.quantity,
                            onChanged: onQuantityChanged,
                            // No cap at the demand. A line holding a serial
                            // number is one unit: Odoo rejects more on it.
                            canIncrement:
                                !(item.tracking == 'serial' &&
                                    (item.lotName?.isNotEmpty ?? false) &&
                                    item.quantity >= 1),
                          ),
                      ],
                    ),
                    if (item.packagesName != null) ...[
                      SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedDeliveryBox02,
                            size: 15,
                            color: surfaces.iconMuted,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.packagesName!,
                              style: TextStyle(
                                color: surfaces.textTertiary,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (item.packagesName == null &&
                        item.packageIfnot != null) ...[
                      SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedDeliveryBox02,
                            size: 15,
                            color: surfaces.iconMuted,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.packageIfnot!,
                              style: TextStyle(
                                color: surfaces.textTertiary,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          if (isPickingMode) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: item.fulfillmentPercentage,
                backgroundColor: surfaces.cardMuted,
                valueColor: AlwaysStoppedAnimation(fulfillmentColor),
                minHeight: 6,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The three dots on a card: a small popup with Edit and, where allowed, Delete.
class _ItemMenu extends StatelessWidget {
  final bool canEdit;
  final bool canDelete;
  final ValueChanged<ItemMenuAction> onSelected;

  const _ItemMenu({
    required this.canEdit,
    required this.canDelete,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;

    PopupMenuItem<ItemMenuAction> entry(
      ItemMenuAction action,
      Key key,
      List<List<dynamic>> icon,
      String label, {
      Color? color,
    }) => PopupMenuItem<ItemMenuAction>(
      key: key,
      value: action,
      height: 46,
      child: Row(
        children: [
          HugeIcon(
            icon: icon,
            size: 18,
            color: color ?? surfaces.textSecondary,
          ),
          const SizedBox(width: 12),
          Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color ?? surfaces.textPrimary,
            ),
          ),
        ],
      ),
    );

    return PopupMenuButton<ItemMenuAction>(
      key: const Key('item-menu'),
      tooltip: 'More',
      padding: EdgeInsets.zero,
      offset: const Offset(0, 28),
      color: surfaces.dialog,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: surfaces.border),
      ),
      onSelected: onSelected,
      itemBuilder: (context) => [
        if (canEdit)
          entry(
            ItemMenuAction.edit,
            const Key('item-edit'),
            HugeIcons.strokeRoundedPencilEdit02,
            'Edit',
          ),
        if (canDelete)
          entry(
            ItemMenuAction.delete,
            const Key('item-delete'),
            HugeIcons.strokeRoundedDelete02,
            'Delete',
            color: surfaces.danger,
          ),
      ],
      // A child rather than `icon`: the icon form is an IconButton with a 48pt
      // minimum, which left the dots floating well inside the card's edge.
      // Right-aligned so they sit flush with the card's own padding.
      child: SizedBox(
        width: 32,
        height: 32,
        child: Align(
          alignment: Alignment.centerRight,
          child: HugeIcon(
            icon: HugeIcons.strokeRoundedMoreVertical,
            size: 24,
            color: surfaces.textPrimary,
          ),
        ),
      ),
    );
  }
}
