
import 'package:flutter/material.dart';
import 'package:mobo_barcode/shared/widgets/images/base64_image.dart';

import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import '../model/stock_quant.dart';
/// A card widget displaying a single [StockQuant] with product image, name, location, and available quantity.
class ProductCard extends StatelessWidget {
  final StockQuant item;

  /// Opens the product's details. The card is not tappable without it.
  final VoidCallback? onTap;

  const ProductCard({
    super.key,
    required this.item,
    this.onTap,
  });


  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = context.surfaces;
    final isDark = theme.brightness == Brightness.dark;

    final card = Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: surfaces.border, width: 1),
        boxShadow: surfaces.cardShadow,
      ),

      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: surfaces.cardMuted,
              borderRadius: BorderRadius.circular(12),
            ),
            child: item.image == null
                ? Icon(Icons.inventory_2_outlined,
                color: surfaces.iconMuted)
                : ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Base64Image(
                data: item.image!,
                width: 80,
                height: 80,
                errorBuilder: (_) => Icon(
                  Icons.broken_image_outlined,
                  color: surfaces.iconMuted,
                ),
              ),
            ),
          ),

          const SizedBox(width: 16),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.productName!.replaceAll(RegExp(r'\[.*?\]\s*'), ''),
                  style: TextStyle(
                    // The title is black (white in the dark theme), not the brand
                    // colour: that is for the lot chip and the actions.
                    color: surfaces.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),

                const SizedBox(height: 4),


                if (item.lotName != null &&
                    item.lotName!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.primaryColor.withValues(alpha: isDark ? 0.22 : 0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Lot/series: ${item.lotName}',
                      style: TextStyle(
                        color: surfaces.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 10),

                Row(
                  children: [
                    Text(
                      '${item.availableQuantity}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: item.availableQuantity! < 0
                            ? surfaces.danger
                            : surfaces.textPrimary,
                      ),
                    ),
                    Text(
                      '/${item.quantity}',
                      style: TextStyle(
                        color: item.availableQuantity! < 0
                            ? surfaces.danger
                            : surfaces.textSecondary,
                        fontSize: 14,


                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 4),


                if (item.packageName != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.inventory, size: 14, color: surfaces.iconMuted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          item.packageName!,
                          style: TextStyle(
                            fontSize: 11,
                            color: surfaces.textTertiary,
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
    );
    if (onTap == null) return card;
    // The margin sits inside the card, so the ripple stops at its edge and the
    // gap between cards is not tappable.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: card,
    );
  }
}