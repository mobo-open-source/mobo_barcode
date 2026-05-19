import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import '../../../core/services/haptics_service.dart';
import '../model/inventory_item_model.dart';
import '../providers/count_provider.dart';

/// Displays a single [InventoryItem] card with a product image, fulfillment
/// badge, lot/serial chip, a quantity stepper, and an edit button.
class InventoryItemWidget extends StatelessWidget {
  final InventoryItem item;
  final VoidCallback? onEdit;
  final ValueChanged<double>? onQuantityChanged;

  const InventoryItemWidget({
    super.key,
    required this.item,
    this.onEdit,
    this.onQuantityChanged,
  });

  Color _getFulfillmentColor() {
    if (item.isFulfilled) return Colors.green.shade200;
    if (item.isPartiallyScanned) return Colors.amber.shade200;
    return Colors.grey;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPickingMode = context.watch<CountProvider>().isPickingMode;
    final fulfillmentColor = _getFulfillmentColor();

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
       color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade100, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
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
                      color: Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: () {
                      if (item.image == null) {
                        return Icon(
                          Icons.inventory_2_outlined,
                          color: Colors.grey.shade400,
                        );
                      }
                      try {
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.memory(
                            base64.decode(item.image!),
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Icon(
                              Icons.broken_image_outlined,
                              color: Colors.grey.shade400,
                            ),
                          ),
                        );
                      } catch (e) {
                        return Icon(
                          Icons.broken_image_outlined,
                          color: Colors.grey.shade400,
                        );
                      }
                    }(),
                  ),
                  if (item.isFulfilled)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Colors.green,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check,
                          color: Colors.white,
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
                              color: theme.primaryColor,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () async {
                            await HapticsService.selection();
                            onEdit?.call();
                          },
                          child: Icon(
                            Icons.edit_outlined,
                            size: 20,
                            color: Colors.grey.shade400,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.name,
                      style: TextStyle(
                        color: Colors.grey.shade600,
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
                          color: theme.primaryColor.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'Lot/Serial: ${item.lotName}',
                          style: TextStyle(
                            color: theme.primaryColor,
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
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                RichText(
                                  text: TextSpan(
                                    children: [
                                      TextSpan(
                                        text: '${item.scannedQuantity.toInt()}',
                                        style: TextStyle(
                                          color: Colors.black,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                        ),
                                      ),
                                      TextSpan(
                                        text: '/${item.demandQuantity.toInt()}',
                                        style: TextStyle(
                                          color: Colors.grey.shade600,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (item.isFulfilled)
                                  Icon(
                                    Icons.check_circle,
                                    color: Colors.green,
                                    size: 18,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isPickingMode ? 'Scanned' : 'Counted',
                              style: TextStyle(
                                color: Colors.grey.shade500,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),

                        Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey.shade200),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              _buildStepperButton(
                                icon: Icons.remove,
                                onTap: () async {
                                  if (item.quantity > 0) {
                                    await HapticsService.light();
                                    onQuantityChanged?.call(item.quantity - 1);
                                  }
                                },
                              ),
                              Container(
                                width: 40,
                                alignment: Alignment.center,
                                child: Text(
                                  '${item.quantity.toInt()}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ),

                              _buildStepperButton(
                                icon: Icons.add,
                                onTap: (isPickingMode && item.isFulfilled)
                                    ? null
                                    : () async {
                                        await HapticsService.light();
                                        onQuantityChanged?.call(
                                          item.quantity + 1,
                                        );
                                      },
                                disabled: isPickingMode && item.isFulfilled,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if(item.packagesName != null)...[
                      SizedBox(height: 8,),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          HugeIcon(icon: HugeIcons.strokeRoundedDeliveryBox02,size: 15,),
                          SizedBox(width: 10,),
                          Expanded(
                            child: Text(item.packagesName!, style: TextStyle(
                              color: Colors.grey.shade600,
                              fontSize: 10,
                            ),),
                          ),
                        ],
                      ),

                    ],
                    if(item.packagesName ==null &&item.packageIfnot!=null)...[

                      SizedBox(height: 8,),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          HugeIcon(icon: HugeIcons.strokeRoundedDeliveryBox02,size: 15,),
                          SizedBox(width: 10,),
                          Expanded(
                            child: Text(item.packageIfnot!, style: TextStyle(
                              color: Colors.grey.shade600,
                              fontSize: 10,
                            ),),
                          ),
                        ],
                      ),

                    ]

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
                backgroundColor: Colors.grey.shade200,
                valueColor: AlwaysStoppedAnimation(fulfillmentColor),
                minHeight: 6,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStepperButton({
    required IconData icon,
    required VoidCallback? onTap,
    bool disabled = false,
  }) {
    return InkWell(
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Icon(
          icon,
          size: 16,
          color: disabled ? Colors.grey.shade300 : Colors.black87,
        ),
      ),
    );
  }
}
