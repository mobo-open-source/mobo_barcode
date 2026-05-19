/// A lightweight representation of an Odoo product record used by the
/// example field-delay feature.
class Product {
  /// The Odoo database ID of the product.
  final int id;

  /// The product's short name.
  final String name;

  /// The fully qualified display name (may include variant attributes).
  final String displayName;

  /// The internal reference code (SKU) for the product.
  final String defaultCode;

  /// The barcode assigned to the product, or an empty string if none.
  final String barcode;

  /// The sales price of the product.
  final double listPrice;

  /// The current on-hand quantity in stock.
  final double qtyAvailable;

  /// A base-64 encoded 128 × 128 product image, or null when unavailable.
  final String? image128;

  /// Creates a [Product] with all fields explicitly provided.
  Product({
    required this.id,
    required this.name,
    required this.displayName,
    required this.defaultCode,
    required this.barcode,
    required this.listPrice,
    required this.qtyAvailable,
    this.image128,
  });

  /// Deserialises an Odoo `search_read` result map into a [Product].
  ///
  /// Missing or type-mismatched fields fall back to safe defaults (empty
  /// strings, zero, or null) so that a single malformed record does not
  /// break an entire page of results.
  factory Product.fromOdoo(Map<String, dynamic> json) {
    return Product(
      id: json['id'] as int,
      name: json['name'] as String? ?? '',
      displayName: json['display_name'] as String? ?? '',
      defaultCode: (json['default_code'] is String) ? json['default_code'] : '',
      barcode: (json['barcode'] is String) ? json['barcode'] : '',
      listPrice: (json['list_price'] is num)
          ? (json['list_price'] as num).toDouble()
          : 0.0,
      qtyAvailable: (json['qty_available'] is num)
          ? (json['qty_available'] as num).toDouble()
          : 0.0,
      image128: (json['image_128'] is String) ? json['image_128'] : null,
    );
  }
}
