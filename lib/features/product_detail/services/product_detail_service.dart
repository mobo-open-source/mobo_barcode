import 'package:flutter/foundation.dart';

import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../shared/detail/detail_load_guard.dart';
import '../model/product_detail.dart';

/// Reads what Odoo's product form shows for one `product.product`.
class ProductDetailService {
  ProductDetailService._();

  /// Sends every RPC; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// How many lots are listed. The full count is read separately.
  static const lotLimit = 20;

  /// The product fields the details show.
  ///
  /// Which of them a server has depends on its release — `detailed_type` is
  /// Odoo 16 and 17, `is_storable` 18 and later — and on the user's groups,
  /// which hide the prices from some. [fetch] asks `fields_get`, which leaves
  /// out fields the user may not read, and reads only those it finds: one
  /// refused field would otherwise fail the whole read.
  @visibleForTesting
  static const optionalFields = [
    'display_name',
    'name',
    'default_code',
    'barcode',
    'categ_id',
    'uom_id',
    'detailed_type',
    'type',
    'is_storable',
    'tracking',
    'active',
    'qty_available',
    'free_qty',
    'incoming_qty',
    'outgoing_qty',
    'virtual_available',
    'list_price',
    'standard_price',
    'currency_id',
    'weight',
    'weight_uom_name',
    'volume',
    'volume_uom_name',
    'company_id',
    'responsible_id',
    'description',
    'image_256',
  ];

  /// The product [productId], with its lots when it is tracked by lot or serial.
  ///
  /// The product itself must read; its lots are an extra, left out when they
  /// cannot be read. Throws [RecordNotFoundException] when the product is gone,
  /// and what [DetailLoadGuard.run] raises with no network or a silent server.
  static Future<ProductDetail> fetch(int productId) =>
      DetailLoadGuard.run(() => _fetch(productId));

  static Future<ProductDetail> _fetch(int productId) async {
    final compat = await OdooCompat.current();
    final meta = await _fieldsMeta();
    final fields = [
      for (final field in optionalFields)
        if (meta.containsKey(field)) field,
    ];

    final dynamic rows;
    try {
      rows = await callKw({
        'model': 'product.product',
        'method': 'read',
        'args': [
          [productId],
          fields,
        ],
        // Archived products open too: a scanned or listed product may have been
        // archived since.
        'kwargs': const {
          'context': {'active_test': false},
        },
      });
    } catch (e) {
      if (isMissingRecordError(e)) {
        throw RecordNotFoundException('product.product', productId);
      }
      rethrow;
    }
    if (rows is! List || rows.isEmpty) {
      throw RecordNotFoundException('product.product', productId);
    }
    if (rows.first is! Map) throw StateError('Product $productId could not be read');
    final row = rows.first as Map;

    final typeField = compat.hasDetailedType ? 'detailed_type' : 'type';
    final labels = {
      for (final entry in meta.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };

    // Lots, for a product tracked by lot or serial number only.
    final tracking = row['tracking'];
    final tracked = tracking == 'lot' || tracking == 'serial';
    List<ProductLot>? lots;
    var lotCount = 0;
    if (tracked) {
      final result = await _lots(productId);
      lots = result.lots;
      lotCount = result.count;
    }

    return ProductDetail.fromJson(
      row,
      typeField: typeField,
      selectionLabels: labels,
      lots: lots,
      lotCount: lotCount,
    );
  }

  /// For each of [optionalFields] the server has and the user may read, the
  /// labels of its selection values (`{value: label}`; empty for any other
  /// kind of field). `fields_get` leaves out fields the user has no group for,
  /// and the labels come from the server, so they match its release and
  /// language.
  static Future<Map<String, Map<String, String>>> _fieldsMeta() async {
    final fields = await callKw({
      'model': 'product.product',
      'method': 'fields_get',
      'args': [
        optionalFields,
        ['type', 'selection'],
      ],
      'kwargs': const {},
    });
    if (fields is! Map) throw StateError('product.product fields could not be read');
    return {
      for (final entry in fields.entries)
        entry.key.toString(): _selectionLabels(entry.value),
    };
  }

  static Map<String, String> _selectionLabels(Object? field) {
    if (field is! Map || field['type'] != 'selection') return const {};
    final selection = field['selection'];
    if (selection is! List) return const {};
    return {
      for (final option in selection)
        if (option is List && option.length > 1)
          option[0].toString(): option[1].toString(),
    };
  }

  /// The product's latest [lotLimit] lots and how many it has; `lots` is null
  /// when they cannot be read, so the screen can tell "no lots" from "unknown".
  static Future<({List<ProductLot>? lots, int count})> _lots(int productId) async {
    final domain = [
      ['product_id', '=', productId],
    ];
    try {
      final count = await callKw({
        'model': 'stock.lot',
        'method': 'search_count',
        'args': [domain],
        'kwargs': const {},
      });
      final rows = await callKw({
        'model': 'stock.lot',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': ['name', 'product_qty'],
          'order': 'id desc',
          'limit': lotLimit,
        },
      });
      if (rows is! List) return (lots: null, count: 0);
      final lots = [
        for (final row in rows.whereType<Map>())
          if (row['id'] is int) ProductLot.fromJson(row),
      ];
      return (lots: lots, count: count is int ? count : lots.length);
    } catch (_) {
      return (lots: null, count: 0);
    }
  }
}
