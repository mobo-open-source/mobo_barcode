/// What a scanned location means inside a transfer.
enum LocationScanRole {
  /// Where the operator is taking stock from — later scans pick from here.
  source,

  /// Where the lines scanned so far are being put.
  destination,
}

/// Decisions a scan makes that need no server, kept apart from the provider
/// that issues the RPCs so each one can be tested on its own.
///
/// Each rule mirrors the Enterprise `stock_barcode` client of Odoo 20
/// (`barcode_picking_model.js` / `lazy_barcode_cache.js`), which is where the
/// app's scan screens take their behaviour from.
class ScanRules {
  ScanRules._();

  /// Whether a scanned location is the transfer's source or its destination.
  ///
  /// `_setLocationFromBarcode` decides by the operation type: a delivery
  /// (`outgoing`) can only scan where to take from, a receipt (`incoming`)
  /// only where to put to, and anything else — an internal transfer — scans
  /// the source first and the destination once there are lines to put away.
  /// [hasPendingLines] is that last condition: lines have been processed and
  /// have not been given a destination yet.
  static LocationScanRole locationRole({
    required String? pickingTypeCode,
    required bool hasPendingLines,
  }) {
    switch (pickingTypeCode) {
      case 'outgoing':
        return LocationScanRole.source;
      case 'incoming':
        return LocationScanRole.destination;
    }
    return hasPendingLines
        ? LocationScanRole.destination
        : LocationScanRole.source;
  }

  /// Whether [childPath] lies at or below [parentPath].
  ///
  /// Both are `stock.location.parent_path` values (`"1/7/22/"`), so a location
  /// is inside another exactly when its path starts with the other's. A path
  /// that could not be read does not count against the location — the check
  /// exists to catch a wrong bin, not to refuse a scan over missing data.
  static bool isSublocation(Object? childPath, Object? parentPath) {
    if (childPath is! String || parentPath is! String) return true;
    if (childPath.isEmpty || parentPath.isEmpty) return true;
    return childPath.startsWith(parentPath);
  }

  /// Orders the `stock.lot` rows a barcode matched, best first.
  ///
  /// A lot name is unique per product and company, not globally, so one
  /// barcode can name several lots. Odoo's client picks the lot of the line the
  /// operator is on; this app has no selected line, so the same intent is read
  /// from what the operator has been doing:
  ///
  /// 1. a lot whose name is exactly the scan beats one an `ilike` widened in;
  /// 2. then the lot of the product scanned last ([lastProductId]) — a bare
  ///    lot number belongs to the product just scanned;
  /// 3. then a lot of any product the transfer is moving
  ///    ([transferProductIds]);
  /// 4. otherwise the server's own order stands.
  static List<Map<String, dynamic>> rankLots(
    List<Map<String, dynamic>> candidates, {
    required String scanned,
    int? lastProductId,
    Set<int> transferProductIds = const {},
  }) {
    int score(Map<String, dynamic> row) {
      final product = _id(row['product_id']);
      var points = 0;
      if (row['name'] == scanned) points += 4;
      if (product != null && product == lastProductId) points += 2;
      if (product != null && transferProductIds.contains(product)) points += 1;
      return points;
    }

    final indexed =
        [for (var i = 0; i < candidates.length; i++) (i, candidates[i])]
          ..sort((a, b) {
            final byScore = score(b.$2) - score(a.$2);
            return byScore != 0 ? byScore : a.$1 - b.$1;
          });
    return [for (final entry in indexed) entry.$2];
  }

  /// What to tell the operator when a scan matched no product, location, lot
  /// or package and there is no tracked product for it to become the number of.
  ///
  /// Says which code was read, so a misread or a label from another system is
  /// recognisable at a glance; a long GS1 label is cut short.
  static String unknownBarcodeMessage(String barcode) {
    final scanned = barcode.trim();
    final shown =
        scanned.length > 40 ? '${scanned.substring(0, 40)}…' : scanned;
    return 'No product, location, lot or package found for barcode $shown.';
  }

  /// A many2one as a bare id, whether it arrived as `id` or `[id, name]`.
  static int? _id(Object? value) {
    if (value is int) return value;
    if (value is List && value.isNotEmpty && value.first is int) {
      return value.first as int;
    }
    return null;
  }
}
