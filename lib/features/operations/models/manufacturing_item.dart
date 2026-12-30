import '../../../core/odoo/odoo_compat.dart';

/// Represents a single component line (stock.move.line) within an Odoo
/// manufacturing order, carrying the required and already-done quantities.
class ManufacturingItem {
  /// The Odoo database ID of this move line.
  final int id;

  /// The database ID of the component product.
  final int productId;

  /// The display name of the component product.
  final String productName;

  /// The barcode assigned to the product, or null when none is set.
  final String? barcode;

  /// The total quantity required by the bill of materials.
  final double requiredQty;

  /// The quantity that has already been processed/consumed.
  double doneQty;

  /// The lot/serial tracking mode: 'none', 'lot', or 'serial'.
  final String tracking;

  /// The bill-of-materials line ID, or null when not applicable.
  final int? bomLineId;

  ManufacturingItem({
    required this.id,
    required this.productId,
    required this.productName,
    required this.barcode,
    required this.requiredQty,
    required this.doneQty,
    required this.tracking,
    required this.bomLineId,
  });

  /// Deserialises an Odoo `search_read` result map into a [ManufacturingItem].
  factory ManufacturingItem.fromJson(Map<String, dynamic> json) {
    return ManufacturingItem(
      id: json['id'],
      productId: json['product_id']?[0],
      productName: json['product_id']?[1],
      barcode: json['product_barcode']?.toString(),
      requiredQty: (json['product_uom_qty'] ?? 0).toDouble(),
      doneQty: (json['quantity'] ?? 0).toDouble(),
      tracking: OdooCompat.normalizeTracking(json['has_tracking']),
      bomLineId: (json['bom_line_id'] is List)
          ? json['bom_line_id'][0]
          : null,
    );
  }
}
