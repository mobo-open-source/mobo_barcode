import 'dart:convert';

import 'package:flutter/material.dart';

import '../model/stock_quant.dart';
/// A card widget displaying a single [StockQuant] with product image, name, location, and available quantity.
class ProductCard extends StatelessWidget {
  final StockQuant item;

  const ProductCard({
    super.key,
    required this.item,
  });


  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;


    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark? const Color(0xff1E1E1E):Colors.white70,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color:Colors.grey.shade100, width: 1),

        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),

      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: Colors.grey.shade200,
              borderRadius: BorderRadius.circular(12),
            ),
            child: item.image == null
                ? Icon(Icons.inventory_2_outlined,
                color: Colors.grey.shade400)
                : ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                base64.decode(item.image!),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Icon(
                  Icons.broken_image_outlined,
                  color: Colors.grey.shade400,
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
                    color: theme.primaryColor,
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
                      color: theme.primaryColor.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Lot/series: ${item.lotName}',
                      style: TextStyle(
                        color: theme.primaryColor,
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
                        color: item.availableQuantity!<0? Colors.red:Colors.black
                      ),
                    ),
                    Text(
                      '/${item.quantity}',
                      style: TextStyle(
                        color: item.availableQuantity!<0? Colors.red:Colors.grey.shade600,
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
                      const Icon(Icons.inventory, size: 14),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          item.packageName!,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade600,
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
  }
}