/// Represents a single inventory item, sourced from either a [stock.quant]
/// (inventory count mode) or a [stock.move.line] (picking / manufacturing mode).
class InventoryItem {
  /// Odoo record ID — either a stock.quant ID or a stock.move.line ID.
  final int id;

  /// The Odoo product ID (res.product or product.product).
  final int productId;

  /// The ID of the storage location for this item.
  final int locationId;

  /// Human-readable name of the storage location, if available.
  final String? locationName;

  /// Display name of the product, with the internal reference code stripped.
  final String name;

  /// Product barcode / reference code, if set on the product.
  final String? barcode;

  /// Counted quantity: [inventory_quantity] in count mode, [qty_done] in picking mode.
  final double quantity;

  /// On-hand / demand quantity: [quantity] in count mode, [product_uom_qty] in picking mode.
  final double theoreticalQuantity;

  /// Unit of measure display name, if available.
  final String? uom;

  /// Lot ID for lot- or serial-tracked products.
  final int? lotId;

  /// Lot or serial number name.
  final String? lotName;

  /// Tracking type of the product: [none], [lot], or [serial].
  final String? tracking;

  /// Base-64 encoded product image, or null if unavailable / too small.
  final String? image;

  /// Internal reference code extracted from the product display name (e.g. [REF]).
  final String productCode;

  /// The stock.move.line ID used in picking mode; null in inventory-count mode.
  final int? moveLineId;

  /// The stock.picking ID used in picking mode; null in inventory-count mode.
  final int? pickingId;

  /// The destination package ID, if the item has been put in a pack.
  final int? packageId;

  /// Display name of the destination package.
  final String? packagesName;

  /// Package reference when the item is not yet in a package.
  final String? packageIfnot;

  /// Creates an [InventoryItem] with all required and optional fields.
  InventoryItem({
    required this.id,
    required this.productId,
    required this.locationId,
    this.locationName,
    required this.name,
    this.barcode,
    this.packageIfnot,
    required this.quantity,
    required this.theoreticalQuantity,
    this.uom,
    this.lotId,
    this.lotName,
    this.tracking,
    this.image,
    required this.productCode,
    this.moveLineId,
    this.pickingId,
    this.packagesName,
    this.packageId,
  });

  /// Creates an [InventoryItem] from a raw [stock.quant] JSON map returned by Odoo.
  ///
  /// Parses the product display name to extract the internal reference code, resolves
  /// the location and lot fields from either Map or List format, and reads
  /// [inventory_quantity] as the counted quantity.
  factory InventoryItem.fromOdoo(Map<String, dynamic> json) {
    final String displayName = (json['product_id'] is Map)
        ? json['product_id']['display_name']
        : (json['product_id'] is List ? json['product_id'][1] : 'Unknown');

    final regExp = RegExp(r'\[(.*?)\]');
    final match = regExp.firstMatch(displayName);
    final String productCode = match != null ? match.group(0)! : '';
    final String cleanedName = displayName.replaceFirst(regExp, '').trim();

    final location = json['location_id'];
    int locId = 0;
    String? locName;
    if (location is Map) {
      locId = location['id'] as int;
      locName = (location['display_name'] ?? location['name'])?.toString();
    } else if (location is List && location.isNotEmpty) {
      locId = location[0] as int;
      if (location.length > 1) locName = location[1]?.toString();
    }

    final lot = json['lot_id'];
    int? lId;
    String? lName;
    if (lot is Map) {
      lId = lot['id'] as int;
      lName = (lot['display_name'] ?? lot['name'])?.toString();
    } else if (lot is List && lot.isNotEmpty) {
      lId = lot[0] as int;
      if (lot.length > 1) lName = lot[1]?.toString();
    }

    return InventoryItem(
      id: json['id'] as int,
      productId: (json['product_id'] is Map)
          ? json['product_id']['id']
          : (json['product_id'] is List ? json['product_id'][0] : 0),
      locationId: locId,
      locationName: locName,
      name: cleanedName,
      productCode: productCode,
      barcode: json['product_reference_code'] as String?,
      quantity: (json['inventory_quantity'] as num?)?.toDouble() ?? 0.0,
      theoreticalQuantity: (json['quantity'] as num?)?.toDouble() ?? 0.0,
      uom: (json['product_uom_id'] is Map)
          ? json['product_uom_id']['display_name']
          : (json['product_uom_id'] is List ? json['product_uom_id'][1] : null),
      lotId: lId,
      lotName: json['lot_name'] != false ? json['lot_name'] : null,
      tracking: json['tracking'] as String?,
      image:
          (json['image_1920'] is String &&
              json['image_1920'].toString().length > 100 &&
              !json['image_1920'].toString().contains(' '))
          ? json['image_1920']
          : null,
    );
  }

  /// Creates an [InventoryItem] from a raw [stock.move.line] JSON map returned by Odoo.
  ///
  /// Reads [qty_done] as the counted quantity and prefers [location_dest_id] for the
  /// resolved location, falling back to [location_id] when the destination is absent.
  /// Also extracts picking and package information for use in picking mode.
  factory InventoryItem.fromMoveLine(Map<String, dynamic> json) {
    final String displayName = (json['product_id'] is Map)
        ? json['product_id']['display_name']
        : (json['product_id'] is List ? json['product_id'][1] : 'Unknown');

    final regExp = RegExp(r'\[(.*?)\]');
    final match = regExp.firstMatch(displayName);
    final String productCode = match != null ? match.group(0)! : '';
    final String cleanedName = displayName.replaceFirst(regExp, '').trim();

    double _toDouble(dynamic v) {
      if (v == null) return 0.0;
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? 0.0;
      return 0.0;
    }

    final double qtyDone = _toDouble(json['qty_done']);
    final double theoretical = _toDouble(json['product_uom_qty']) != 0.0
        ? _toDouble(json['product_uom_qty'])
        : (_toDouble(json['quantity']) != 0.0
              ? _toDouble(json['quantity'])
              : _toDouble(json['product_qty']));

    int resolvedLocationId;
    String? resolvedLocationName;
    final locDest = json['location_dest_id'];
    final locSrc = json['location_id'];

    if (locDest is Map) {
      resolvedLocationId = locDest['id'] as int;
      resolvedLocationName = (locDest['display_name'] ?? locDest['name'])
          ?.toString();
    } else if (locDest is List && locDest.isNotEmpty) {
      resolvedLocationId = locDest[0] as int;
      if (locDest.length > 1) resolvedLocationName = locDest[1]?.toString();
    } else if (locSrc is Map) {
      resolvedLocationId = locSrc['id'] as int;
      resolvedLocationName = (locSrc['display_name'] ?? locSrc['name'])
          ?.toString();
    } else if (locSrc is List && locSrc.isNotEmpty) {
      resolvedLocationId = locSrc[0] as int;
      if (locSrc.length > 1) resolvedLocationName = locSrc[1]?.toString();
    } else {
      resolvedLocationId = 0;
    }

    final lot = json['lot_id'];
    int? lId;
    String? lName;
    if (lot is Map) {
      lId = lot['id'] as int;
      lName = (lot['display_name'] ?? lot['name'])?.toString();
    } else if (lot is List && lot.isNotEmpty) {
      lId = lot[0] as int;
      if (lot.length > 1) lName = lot[1]?.toString();
    }

    return InventoryItem(
      id: json['id'] as int,
      productId: (json['product_id'] is Map)
          ? json['product_id']['id']
          : (json['product_id'] is List ? json['product_id'][0] : 0),
      locationId: resolvedLocationId,
      locationName: resolvedLocationName,
      name: cleanedName,
      productCode: productCode,
      barcode: json['product_reference_code'] != false
          ? json['product_reference_code'] as String?
          : null,
      quantity: qtyDone,
      theoreticalQuantity: theoretical,
      uom: (json['product_uom_id'] is Map)
          ? json['product_uom_id']['display_name']
          : (json['product_uom_id'] is List ? json['product_uom_id'][1] : null),
      lotId: lId,
      lotName: json['lot_name'] != false ? json['lot_name'] : null,
      tracking: json['tracking'] as String?,
      image:
          (json['image_1920'] is String &&
              json['image_1920'].toString().length > 100 &&
              !json['image_1920'].toString().contains(' '))
          ? json['image_1920']
          : null,
      moveLineId: json['id'] as int,
      pickingId: (json['picking_id'] is Map)
          ? json['picking_id']['id']
          : (json['picking_id'] is List ? json['picking_id'][0] : null),
      packageId: json["result_package_id"] != false
          ? json["result_package_id"][0]
          : null,
      packagesName: json["result_package_dest_name"] != false
          ? json["result_package_dest_name"]
          : null,
      packageIfnot: json['result_package_id'] != false
          ? json['result_package_id'][1]
          : null,
    );
  }

  /// The scanned quantity, equivalent to [quantity].
  double get scannedQuantity => quantity;

  /// The demand quantity, equivalent to [theoreticalQuantity].
  double get demandQuantity => theoreticalQuantity;

  /// Whether the scanned quantity meets or exceeds the demand quantity.
  bool get isFulfilled => scannedQuantity >= demandQuantity;

  /// The remaining quantity that still needs to be scanned; clamped to zero.
  double get remainingQuantity => demandQuantity - scannedQuantity > 0
      ? demandQuantity - scannedQuantity
      : 0;

  /// Fulfillment ratio in the range [0.0, 1.0].
  double get fulfillmentPercentage => demandQuantity > 0
      ? (scannedQuantity / demandQuantity).clamp(0.0, 1.0)
      : 0.0;

  /// Whether the item has been partially scanned (some quantity done, not yet fulfilled).
  bool get isPartiallyScanned => scannedQuantity > 0 && !isFulfilled;

  /// Whether no quantity has been scanned for this item yet.
  bool get isNotScanned => scannedQuantity == 0;

  /// Returns a copy of this item with the given fields replaced.
  InventoryItem copyWith({
    int? id,
    int? productId,
    int? locationId,
    String? locationName,
    String? name,
    String? barcode,
    double? quantity,
    double? theoreticalQuantity,
    String? uom,
    int? lotId,
    String? lotName,
    String? tracking,
    String? image,
    String? productCode,
    int? moveLineId,
    int? pickingId,
    int? packageId,
    String? packagesName,
  }) {
    return InventoryItem(
      id: id ?? this.id,
      productId: productId ?? this.productId,
      locationId: locationId ?? this.locationId,
      locationName: locationName ?? this.locationName,
      name: name ?? this.name,
      barcode: barcode ?? this.barcode,
      quantity: quantity ?? this.quantity,
      theoreticalQuantity: theoreticalQuantity ?? this.theoreticalQuantity,
      uom: uom ?? this.uom,
      lotId: lotId ?? this.lotId,
      lotName: lotName ?? this.lotName,
      tracking: tracking ?? this.tracking,
      image: image ?? this.image,
      productCode: productCode ?? this.productCode,
      moveLineId: moveLineId ?? this.moveLineId,
      pickingId: pickingId ?? this.pickingId,
      packagesName: packagesName ?? this.packagesName,
      packageId: pickingId ?? this.packageId,
    );
  }
}
