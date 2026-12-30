/// The `stock.move` records Odoo counts as belonging to one manufacturing
/// order, read from the order itself, plus the few header fields the barcode
/// screen needs.
///
/// Odoo's own Manufacturing barcode screen lists `move_raw_ids` (components)
/// and `move_byproduct_ids` (by-products) and nothing else
/// (`stock_barcode_mrp/models/mrp_production.py`, 17 through 20). Those two
/// fields carry a domain that leaves scrap moves out — and the domain is not
/// the same in every release:
///
/// * 16, 17, 18 — `[('scrapped', '=', False)]`
/// * 19 — `[('location_dest_usage', '!=', 'inventory')]`
/// * 20 — `[('is_scrap', '=', False)]`
///
/// A scrap move still carries the order in `raw_material_production_id` (or
/// `production_id` for the finished product), so a query on those two fields
/// finds it, and a scrapped component then shows up as a row — or as the line
/// a scan increments. Asking the order for its own move ids avoids having to
/// know which release's domain applies, and keeps working for the next one.
class ManufacturingScope {
  /// The `mrp.production` id.
  final int id;

  /// `draft`, `confirmed`, `progress`, `to_close`, `done` or `cancel`.
  final String state;

  /// The product being produced, or null on an order without one yet.
  final int? productId;

  /// The quantity the order is for (`product_qty`).
  final double productQty;

  /// The quantity produced so far in this run (`qty_producing`).
  final double qtyProducing;

  /// Component moves (`move_raw_ids`).
  final List<int> rawMoveIds;

  /// By-product moves (`move_byproduct_ids`).
  final List<int> byProductMoveIds;

  /// The move(s) of the finished product itself — `move_finished_ids` without
  /// the by-products.
  final List<int> finishedMoveIds;

  /// The lot(s) or serial(s) being produced: `lot_producing_id` in 16 to 18,
  /// `lot_producing_ids` from 19.
  final List<int> lotProducingIds;

  const ManufacturingScope({
    required this.id,
    required this.state,
    this.productId,
    this.productQty = 0,
    this.qtyProducing = 0,
    this.rawMoveIds = const [],
    this.byProductMoveIds = const [],
    this.finishedMoveIds = const [],
    this.lotProducingIds = const [],
  });

  /// Whether the order has not been confirmed yet. Until it is, it has moves
  /// (the BoM's demand) but no move lines: lines come from reservation.
  bool get isDraft => state == 'draft';

  /// Every move whose lines belong on the screen — the finished product's too,
  /// since its line carries the lot being produced.
  List<int> get allMoveIds => [
    ...rawMoveIds,
    ...byProductMoveIds,
    ...finishedMoveIds,
  ];

  /// The fields [ManufacturingScope.fromRead] needs from `mrp.production`.
  /// Every release has all of them; only the produced lot's field — [lotField],
  /// see `OdooCompat.moLotProducingField` — is named differently.
  static List<String> readFields(String lotField) => [
    'state',
    'product_id',
    'product_qty',
    'qty_producing',
    'move_raw_ids',
    'move_finished_ids',
    'move_byproduct_ids',
    lotField,
  ];

  /// Builds the scope from one `mrp.production` row read with [readFields].
  factory ManufacturingScope.fromRead(Map<String, dynamic> row) {
    List<int> ids(Object? value) => value is List
        ? [
            for (final id in value)
              if (id is int) id,
          ]
        : const [];

    int? relationId(Object? value) {
      if (value is List && value.isNotEmpty && value.first is int) {
        return value.first as int;
      }
      return value is int ? value : null;
    }

    double number(Object? value) => value is num ? value.toDouble() : 0;

    final byProducts = ids(row['move_byproduct_ids']);
    final lots = row['lot_producing_ids'] != null
        ? ids(row['lot_producing_ids'])
        : [
            if (relationId(row['lot_producing_id']) != null)
              relationId(row['lot_producing_id'])!,
          ];
    final finished = [
      for (final id in ids(row['move_finished_ids']))
        if (!byProducts.contains(id)) id,
    ];

    return ManufacturingScope(
      id: row['id'] as int,
      state: row['state'] is String ? row['state'] as String : '',
      productId: relationId(row['product_id']),
      productQty: number(row['product_qty']),
      qtyProducing: number(row['qty_producing']),
      rawMoveIds: ids(row['move_raw_ids']),
      byProductMoveIds: byProducts,
      finishedMoveIds: finished,
      lotProducingIds: lots,
    );
  }
}
