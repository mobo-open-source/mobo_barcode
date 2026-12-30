import 'package:flutter/foundation.dart';

import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../shared/detail/detail_load_guard.dart';
import '../../../shared/detail/detail_models.dart';
import '../model/package_detail.dart';

/// Reads what Odoo's package form shows for one package.
class PackageDetailService {
  PackageDetailService._();

  /// Sends every RPC; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// How many quants and how many transfers are listed. The full totals are
  /// read separately, so a package that holds or has been through a great many
  /// shows its true count next to the first few.
  static const contentLimit = 50;
  static const transferLimit = 20;

  /// The package [packageId], with what it holds and the transfers it is in.
  ///
  /// The package and its content must read: a package whose content could not
  /// be read must not be shown as empty. The transfers are an extra, and the
  /// details are shown without them when they cannot be read. Throws
  /// [RecordNotFoundException] when the package is gone, and what
  /// [DetailLoadGuard.run] raises with no network or a silent server.
  static Future<PackageDetail> fetch(int packageId) =>
      DetailLoadGuard.run(() => _fetch(packageId));

  static Future<PackageDetail> _fetch(int packageId) async {
    // The model, the content field and the unit-of-measure field all change
    // with the release — Odoo 19 renamed the package model, 20 the UoM field.
    final compat = await OdooCompat.current();
    final model = compat.packageModel;
    final contentField = compat.packageContentField;

    final dynamic rows;
    try {
      rows = await callKw({
        'model': model,
        'method': 'read',
        'args': [
          [packageId],
          [
            'name',
            'package_type_id',
            'location_id',
            'company_id',
            'owner_id',
            'pack_date',
            if (compat.hasPackageContainer) 'parent_package_id',
            contentField,
          ],
        ],
        'kwargs': const {},
      });
    } catch (e) {
      if (isMissingRecordError(e)) throw RecordNotFoundException(model, packageId);
      rethrow;
    }
    if (rows is! List || rows.isEmpty) {
      throw RecordNotFoundException(model, packageId);
    }
    if (rows.first is! Map) throw StateError('Package $packageId could not be read');
    final row = rows.first as Map;

    final quantIds = row[contentField] is List
        ? (row[contentField] as List).whereType<int>().toList()
        : const <int>[];

    final extras = await Future.wait<Object?>([
      quantIds.isEmpty
          ? Future.value(const <PackageContent>[])
          : _contents(quantIds, compat.lineUomField, packageId),
      _transferCount(packageId),
      _transfers(packageId),
    ]);

    return PackageDetail.fromJson(
      row,
      contents: extras[0] as List<PackageContent>,
      contentCount: quantIds.length,
      transferCount: extras[1] as int,
      transfers: extras[2] as List<DetailTransfer>,
    );
  }

  /// The first [contentLimit] quants of [ids]. Not best-effort: see [fetch].
  static Future<List<PackageContent>> _contents(
    List<int> ids,
    String uomField,
    int packageId,
  ) async {
    final rows = await callKw({
      'model': 'stock.quant',
      'method': 'search_read',
      'args': [
        [
          ['id', 'in', ids],
        ],
      ],
      'kwargs': {
        'fields': ['product_id', 'lot_id', 'quantity', 'package_id', uomField],
        'order': 'id',
        'limit': contentLimit,
      },
    });
    if (rows is! List) throw StateError('Package $packageId content could not be read');
    return [
      for (final row in rows.whereType<Map>())
        if (row['id'] is int)
          PackageContent.fromQuant(row, uomField: uomField, packageId: packageId),
    ];
  }

  /// The transfers Odoo's "Package Transfers" button lists: those with a move
  /// line that takes the package from somewhere or puts things into it.
  static List<dynamic> _transfersDomain(int packageId) => [
        '|',
        ['move_line_ids.result_package_id', '=', packageId],
        ['move_line_ids.package_id', '=', packageId],
      ];

  static Future<int> _transferCount(int packageId) async {
    try {
      final count = await callKw({
        'model': 'stock.picking',
        'method': 'search_count',
        'args': [_transfersDomain(packageId)],
        'kwargs': const {},
      });
      return count is int ? count : 0;
    } catch (_) {
      return 0;
    }
  }

  /// The latest [transferLimit] transfers, newest first; empty when they
  /// cannot be read.
  static Future<List<DetailTransfer>> _transfers(int packageId) async {
    try {
      final rows = await callKw({
        'model': 'stock.picking',
        'method': 'search_read',
        'args': [_transfersDomain(packageId)],
        'kwargs': {
          'fields': ['name', 'partner_id', 'state', 'scheduled_date', 'date_done'],
          'order': 'scheduled_date desc, id desc',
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
