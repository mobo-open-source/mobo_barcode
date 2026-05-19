/// Represents a single Odoo stock.quant record with product, location, and quantity information.
class StockQuant {
  final int? id;
  final int? productId;
  final String? productName;
  final double? quantity;
  final int? locationId;
  final String? locationName;
  final double? availableQuantity;
  final String? image;
  final String? lotName;
  final String? packageName;


  StockQuant({
    this.id,
    this.productId,
    this.productName,
    this.quantity,
    this.locationId,
    this.locationName,
    this.image,
    this.availableQuantity,
    this.lotName,
    this.packageName,
  });

  factory StockQuant.fromJson(Map<String, dynamic> json) {
    return StockQuant(
      id: json['id'] as int?,

      productId: (json['product_id'] != null &&
          json['product_id'] is List &&
          json['product_id'].isNotEmpty)
          ? json['product_id'][0] as int?
          : null,

      productName: (json['product_id'] != null &&
          json['product_id'] is List &&
          json['product_id'].length > 1)
          ? json['product_id'][1] as String?
          : null,

      quantity: (json['quantity'] != null)
          ? (json['quantity'] as num).toDouble()
          : null,

      locationId: (json['location_id'] != null &&
          json['location_id'] is List &&
          json['location_id'].isNotEmpty)
          ? json['location_id'][0] as int?
          : null,

      locationName: (json['location_id'] != null &&
          json['location_id'] is List &&
          json['location_id'].length > 1)
          ? json['location_id'][1] as String?
          : null,

      availableQuantity: (json['available_quantity'] != null)
          ? (json['available_quantity'] as num).toDouble()
          : null,
      image:
      (json['image_1920'] is String &&
          json['image_1920'].toString().length > 100 &&
          !json['image_1920'].toString().contains(' '))
          ? json['image_1920']
          : null,
      lotName: json['lot_id']!= false?json['lot_id'][1]:null,
      packageName: json["package_id"]!=false ?json["package_id"][1]:null,
    );
  }
}