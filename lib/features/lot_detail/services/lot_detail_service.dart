import 'package:flutter/foundation.dart';

import '../../../core/services/odoo_session_manager.dart';
import '../../../core/utils/base64_utils.dart';
import '../../../shared/detail/detail_load_guard.dart';
import '../../../shared/detail/detail_models.dart';
import '../model/lot_detail.dart';

/// Reads what Odoo's lot form shows for one `stock.lot`.
class LotDetailService {
  LotDetailService._();

  /// Sends every RPC; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// How many deliveries are listed. The lot's full count is read separately
  /// (`delivery_count`), so a lot that has left in hundreds shows its true
  /// total next to the latest few.
  static const transferLimit = 20;

  /// The lot fields the details show, besides the unit of measure.
  ///
  /// Which of them a server has depends on its release and on the modules
  /// installed, so [fetch] asks `fields_get` and reads only those it finds:
  /// `location_id` is Odoo 17 and later, and the four dates belong to
  /// `product_expiry`, a module a database may not have.
  @visibleForTesting
  static const optionalFields = [
    'name',
    'product_id',
    'ref',
    'company_id',
    'product_qty',
    'location_id',
    'note',
    'delivery_count',
    'delivery_ids',
    'expiration_date',
    'use_date',
    'removal_date',
    'alert_date',
  ];

  /// The lot [lotId], with its product's picture and its latest deliveries.
  ///
  /// The lot itself must read; the picture and the deliveries are extras, and
  /// the details are shown without them when they cannot be read. Throws when
  /// the lot cannot be read, for the caller to report: [RecordNotFoundException]
  /// when it is gone, and what [DetailLoadGuard.run] raises with no network or a
  /// silent server.
  static Future<LotDetail> fetch(int lotId) =>
      DetailLoadGuard.run(() => _fetch(lotId));

  static Future<LotDetail> _fetch(int lotId) async {
    final available = await _lotFields();
    // Renamed with the rest of the unit-of-measure fields in Odoo 20.
    final uomField = available.contains('uom_id') ? 'uom_id' : 'product_uom_id';
    final fields = [
      for (final field in optionalFields)
        if (available.contains(field)) field,
      if (available.contains(uomField)) uomField,
    ];

    final dynamic rows;
    try {
      rows = await callKw({
        'model': 'stock.lot',
        'method': 'read',
        'args': [
          [lotId],
          fields,
        ],
        'kwargs': const {},
      });
    } catch (e) {
      if (isMissingRecordError(e)) throw RecordNotFoundException('stock.lot', lotId);
      rethrow;
    }
    if (rows is! List || rows.isEmpty) {
      throw RecordNotFoundException('stock.lot', lotId);
    }
    if (rows.first is! Map) throw StateError('Lot $lotId could not be read');
    final row = rows.first as Map;

    final productId = OdooValue.many2oneId(row['product_id']);
    final deliveryIds = row['delivery_ids'];

    final extras = await Future.wait<Object?>([
      productId == null ? Future.value(null) : _productImage(productId),
      deliveryIds is List && deliveryIds.isNotEmpty
          ? _transfers(deliveryIds.whereType<int>().toList())
          : Future.value(const <DetailTransfer>[]),
    ]);

    return LotDetail.fromJson(
      row,
      uomField: uomField,
      productImage: extras[0] as String?,
      transfers: extras[1] as List<DetailTransfer>,
    );
  }

  /// The names of the fields `stock.lot` has on this server. `fields_get`
  /// needs no access rights, so every user gets the true answer.
  static Future<Set<String>> _lotFields() async {
    final fields = await callKw({
      'model': 'stock.lot',
      'method': 'fields_get',
      'args': const [],
      'kwargs': {
        'attributes': ['type'],
      },
    });
    if (fields is! Map) throw StateError('stock.lot fields could not be read');
    return {for (final key in fields.keys) key.toString()};
  }

  /// The product's picture as base64 text, or null when it has none or cannot
  /// be read — a missing picture must never stop the details showing.
  static Future<String?> _productImage(int productId) async {
    try {
      final rows = await callKw({
        'model': 'product.product',
        'method': 'read',
        'args': [
          [productId],
          ['image_256'],
        ],
        'kwargs': const {},
      });
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        return binaryFieldBase64((rows.first as Map)['image_256']);
      }
    } catch (_) {
      // The page shows its placeholder picture.
    }
    return null;
  }

  /// The latest [transferLimit] of the deliveries [ids], newest first; empty
  /// when they cannot be read.
  static Future<List<DetailTransfer>> _transfers(List<int> ids) async {
    try {
      final rows = await callKw({
        'model': 'stock.picking',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', ids],
          ],
        ],
        'kwargs': {
          'fields': ['name', 'partner_id', 'date_done'],
          'order': 'date_done desc, id desc',
          'limit': transferLimit,
        },
      });
      if (rows is! List) return const [];
      return [
        for (final row in rows.whereType<Map>())
          if (row['id'] is int) DetailTransfer.fromPicking(row),
      ];
    } catch (_) {
      return const [];
    }
  }
}
