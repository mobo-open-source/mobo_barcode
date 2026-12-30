import '../../../core/odoo/odoo_compat.dart';
import '../../../core/utils/base64_utils.dart';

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

  /// The stock.move this row stands for when it is a demand with no move line
  /// yet (see [InventoryItem.fromMove]). A manufacturing-order line carries its
  /// move here too, so a row can be matched to its move after a reload; every
  /// other row leaves it null.
  final int? moveId;

  /// Whether the row belongs to a manufacturing order's by-products rather
  /// than its components. Odoo's Manufacturing screen keeps the two apart —
  /// by-products are produced, not consumed, and are not what a scan of a
  /// component is for — and so does the app.
  final bool isByProduct;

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
    this.moveId,
    this.isByProduct = false,
    this.packagesName,
    this.packageId,
  });

  /// The tracking method a row carries, or null when the row has no such field
  /// at all (a read that did not ask for it). A field that is present but
  /// unset is `'none'` — see [OdooCompat.normalizeTracking].
  static String? _trackingOf(Map<String, dynamic> json, String key) =>
      json.containsKey(key) ? OdooCompat.normalizeTracking(json[key]) : null;

  /// A text field's value, or null when Odoo has none.
  ///
  /// Odoo sends `false` — not null, not an empty string — for a Char or
  /// Selection with no value, and a bare `as String?` on that throws, which
  /// takes the whole list down with it: one product with no internal reference
  /// was enough to make the Count Inventory screen fail to load.
  static String? _text(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  /// The base64 image in an `image_1920` value, or null.
  ///
  /// Odoo 20 sends the field as a map (see [binaryFieldBase64]). The length and
  /// whitespace test is for a `bin_size` read, which answers with a size such
  /// as "12.3 Kb" instead of the data.
  static String? _imageOf(Object? value) {
    final image = binaryFieldBase64(value);
    return (image != null && image.length > 100 && !image.contains(' '))
        ? image
        : null;
  }

  /// The unit-of-measure name from a quant or move-line row. Odoo 20 renamed
  /// the field from `product_uom_id` to `uom_id`; a row only ever carries one,
  /// and it comes either as `[id, name]` or as a nested map.
  static String? _uomName(Map<String, dynamic> json) {
    final uom = json['uom_id'] ?? json['product_uom_id'];
    if (uom is Map) return uom['display_name']?.toString();
    if (uom is List && uom.length > 1) return uom[1]?.toString();
    return null;
  }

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
      barcode: _text(json['product_reference_code']),
      quantity: (json['inventory_quantity'] as num?)?.toDouble() ?? 0.0,
      theoreticalQuantity: (json['quantity'] as num?)?.toDouble() ?? 0.0,
      uom: _uomName(json),
      lotId: lId,
      // `lot_id`'s own name takes priority over the free-text `lot_name`
      // staging field, matching Odoo's own `getlotName()` — `(lot_id &&
      // lot_id.name) || lot_name`, identical on 16 through 19. `stock.quant`
      // has no `lot_name` field at all, so without this a counted lot never
      // showed its name here regardless of version.
      lotName: lName ??
          (json['lot_name'] != false ? json['lot_name']?.toString() : null),
      tracking: _trackingOf(json, 'tracking'),
      image: _imageOf(json['image_1920']),
    );
  }

  /// Creates an [InventoryItem] from a raw [stock.move.line] JSON map returned by Odoo.
  ///
  /// Reads the processed and required quantities in a release-appropriate way
  /// (see the body), and prefers [location_dest_id] for the
  /// resolved location, falling back to [location_id] when the destination is absent.
  /// Also extracts picking and package information for use in picking mode.
  /// The id in a many2one however Odoo sent it — `[id, name]`, `{id: …}` or a bare id —
  /// or null when it is unset (`false`) or not there.
  static int? _moveOf(Object? value) {
    if (value is int) return value;
    if (value is Map && value['id'] is int) return value['id'] as int;
    if (value is List && value.isNotEmpty && value.first is int) return value.first as int;
    return null;
  }

  factory InventoryItem.fromMoveLine(Map<String, dynamic> json) {
    final String displayName = (json['product_id'] is Map)
        ? json['product_id']['display_name']
        : (json['product_id'] is List ? json['product_id'][1] : 'Unknown');

    final regExp = RegExp(r'\[(.*?)\]');
    final match = regExp.firstMatch(displayName);
    final String productCode = match != null ? match.group(0)! : '';
    final String cleanedName = displayName.replaceFirst(regExp, '').trim();

    double toDouble(dynamic v) {
      if (v == null) return 0.0;
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? 0.0;
      return 0.0;
    }

    // Odoo 16 is the only release whose stock.move.line actually carries
    // `reserved_uom_qty`; on 17+ the barcode client computes that value in the
    // browser, so it never appears in an RPC payload. That makes it a reliable
    // marker for which schema this row came from. `qty_done` is not — Odoo 19's
    // stock_barcode re-adds it as a compute/inverse shim over `quantity`.
    final bool isOdoo16Line = json.containsKey('reserved_uom_qty');

    final double qtyDone;
    final double theoretical;

    if (isOdoo16Line) {
      // 16 keeps the two apart: qty_done is what was processed,
      // reserved_uom_qty is the demand — exactly what Odoo 16's own barcode
      // screen shows as "done / demand".
      qtyDone = toDouble(json['qty_done']);
      theoretical = toDouble(json['reserved_uom_qty']);
    } else {
      // 17+ merged the two into `quantity`, pre-filled with the reserved amount
      // and flagged by `picked` once actually processed. Both numbers come off
      // the line itself, exactly as Odoo's own barcode client derives them:
      //
      //   qty_done = line.quantity if line.picked else 0
      //     (stock_barcode/models/stock_move_line.py::_compute_qty_done —
      //      byte-identical on 17, 18 and 19)
      //
      //   reserved_uom_qty = smlData.quantity        // on first load
      //     (stock_barcode/static/src/models/barcode_picking_model.js, whose
      //      own comment calls this "what is the initial reservation for this
      //      move line clientside only")
      //
      // The demand is deliberately NOT read from `stock.move.product_uom_qty`.
      // Odoo treats "what was originally reserved" as a throwaway, per-session
      // value re-seeded from `quantity` every time the transfer is opened, and
      // the move's demand is a different number entirely: it counts the whole
      // move, so a move only partly reserved onto this line showed 10/125
      // instead of 10/10, and a line added from the app — whose move carries
      // no demand at all — showed 2/0 instead of 2/2.
      final bool picked = json['picked'] == true;
      final double quantity = toDouble(json['quantity']);
      qtyDone = picked ? quantity : 0.0;
      theoretical = quantity;
    }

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
      barcode: _text(json['product_reference_code']),
      quantity: qtyDone,
      theoreticalQuantity: theoretical,
      uom: _uomName(json),
      lotId: lId,
      // `lot_id`'s own name takes priority over the free-text `lot_name`
      // staging field, matching Odoo's own `getlotName()` — `(lot_id &&
      // lot_id.name) || lot_name`, identical on 16 through 19. The GS1
      // composite-scan path only writes `lot_id` when it resolves an
      // existing lot (never re-writes `lot_name`), so without this a scanned
      // existing lot showed no name on its line at all.
      lotName: lName ??
          (json['lot_name'] != false ? json['lot_name']?.toString() : null),
      tracking: _trackingOf(json, 'tracking'),
      image: _imageOf(json['image_1920']),
      moveLineId: json['id'] as int,
      // The line's own move, which Odoo sends as `[id, name]` (or a bare id), and as
      // `false` for a line that has none. A transfer's lines used to come without it —
      // only an order's loader added it — so nothing that needs the move of a line
      // (assigning serial numbers to it, matching a demand row to the line made for
      // it) could work on a transfer.
      moveId: _moveOf(json['move_id']),
      pickingId: (json['picking_id'] is Map)
          ? json['picking_id']['id']
          : (json['picking_id'] is List ? json['picking_id'][0] : null),
      // Odoo sends `false` for an unset many2one, but the key is missing
      // entirely when the caller requested a subset of fields — both must be
      // treated as "no package" rather than dereferenced.
      packageId: json["result_package_id"] is List
          ? json["result_package_id"][0]
          : null,
      packagesName:
          (json["result_package_dest_name"] is String &&
              (json["result_package_dest_name"] as String).isNotEmpty)
          ? json["result_package_dest_name"]
          : null,
      packageIfnot:
          (json['result_package_id'] is List &&
              (json['result_package_id'] as List).length > 1)
          ? json['result_package_id'][1]
          : null,
    );
  }

  /// Creates a row for a [stock.move] that has no [stock.move.line] yet.
  ///
  /// Odoo only creates move lines when a transfer is confirmed and reserved,
  /// so a draft receipt — or a delivery still waiting for stock — has its
  /// demand on the move and nothing to list. The Odoo web form shows that
  /// demand as a product line; this gives the app the same row, with nothing
  /// done yet. The id is the move's id negated, so it can never collide with
  /// a move line's.
  factory InventoryItem.fromMove(Map<String, dynamic> json) {
    final product = json['product_id'];
    final String displayName =
        product is List && product.length > 1 ? '${product[1]}' : 'Unknown';

    final regExp = RegExp(r'\[(.*?)\]');
    final match = regExp.firstMatch(displayName);
    final String productCode = match != null ? match.group(0)! : '';
    final String cleanedName = displayName.replaceFirst(regExp, '').trim();

    int? relationId(dynamic value) =>
        value is List && value.isNotEmpty && value.first is int
        ? value.first as int
        : null;
    String? relationName(dynamic value) =>
        value is List && value.length > 1 ? '${value[1]}' : null;

    final destination = json['location_dest_id'];
    final source = json['location_id'];
    final location = relationId(destination) != null ? destination : source;

    final moveId = json['id'] as int;

    return InventoryItem(
      id: -moveId,
      productId: relationId(product) ?? 0,
      locationId: relationId(location) ?? 0,
      locationName: relationName(location),
      name: cleanedName,
      productCode: productCode,
      quantity: 0,
      theoreticalQuantity: (json['product_uom_qty'] as num?)?.toDouble() ?? 0,
      uom: relationName(json['uom_id'] ?? json['product_uom']),
      tracking: _trackingOf(json, 'has_tracking'),
      pickingId: relationId(json['picking_id']),
      moveId: moveId,
    );
  }

  /// The finished-product card of a manufacturing order, built from the order
  /// and its product rather than from a move line.
  ///
  /// Odoo draws the same card from the order record
  /// (`barcode_mrp_model.js::_getFinalProductLine`: the order's product, its
  /// `qty_producing` as done, its `product_qty` as the demand) — it is not a
  /// move line there either. A draft order has no finished-product line at all,
  /// so building the card from one left it blank until the order was confirmed.
  /// The id is the order's, negated, so it cannot collide with a line's.
  factory InventoryItem.fromProduction({
    required int productionId,
    required Map<String, dynamic> product,
    required double qtyProducing,
    required double productQty,
  }) {
    final String displayName = product['display_name'] is String
        ? product['display_name'] as String
        : 'Unknown';

    final regExp = RegExp(r'\[(.*?)\]');
    final match = regExp.firstMatch(displayName);
    final String productCode = match != null ? match.group(0)! : '';

    return InventoryItem(
      id: -productionId,
      productId: product['id'] as int,
      locationId: 0,
      name: displayName.replaceFirst(regExp, '').trim(),
      productCode: productCode,
      barcode: _text(product['barcode']),
      quantity: qtyProducing,
      theoreticalQuantity: productQty,
      uom: _uomName(product),
      tracking: _trackingOf(product, 'tracking'),
      image: _imageOf(product['image_1920']),
    );
  }

  /// Whether this row is only a demand — a [stock.move] with no move line to
  /// read or write yet. The first quantity entered for it creates the line.
  bool get isDemandOnly => moveLineId == null && moveId != null;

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
    int? moveId,
    bool? isByProduct,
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
      moveId: moveId ?? this.moveId,
      isByProduct: isByProduct ?? this.isByProduct,
      packagesName: packagesName ?? this.packagesName,
      packageId: packageId ?? this.packageId,
    );
  }
}
