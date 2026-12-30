import 'package:flutter/foundation.dart';

import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../operations/services/operations_service.dart';
import '../model/line_form_data.dart';
import '../model/line_form_spec.dart';

/// What the line form asks the server — the groups that decide its blocks, the
/// operation's settings, and the records its fields choose between — for Odoo 16
/// to 20.
class LineFormService {
  /// Sends the calls below; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// The groups of the signed-in user that show the form's blocks. A group that
  /// could not be read follows [LineGroups.unknown].
  Future<LineGroups> fetchGroups({OperationsService? operations}) async {
    final service = operations ?? OperationsService();
    final answers = await Future.wait([
      service.hasMultiLocationAccess(),
      service.hasLotAccess(),
      service.hasPackageAccess(),
      service.hasOwnerAccess(),
      service.hasUomAccess(),
    ]);
    return LineGroups(
      multiLocations: answers[0],
      lots: answers[1],
      packages: answers[2],
      owners: answers[3],
      uom: answers[4],
    );
  }

  /// What a product row carries for the form: its name, reference and barcode,
  /// tracking, unit and picture. All fields every edition has.
  static const productFields = [
    'id',
    'display_name',
    'default_code',
    'barcode',
    'tracking',
    'uom_id',
    'image_128',
  ];

  /// Products whose name, reference or barcode match [query] — the storable ones —
  /// leaving out [excludeId], such as the product an order makes (it is not one of
  /// its own components).
  Future<List<LineProduct>> searchProducts(String query, {int? excludeId}) async {
    final compat = await OdooCompat.current();
    final rows = await callKw({
      'model': 'product.product',
      'method': 'search_read',
      'args': [
        [
          compat.storableLeaf,
          if (excludeId != null) ['id', '!=', excludeId],
          if (query.isNotEmpty) ...[
            '|',
            '|',
            ['name', 'ilike', query],
            ['default_code', 'ilike', query],
            ['barcode', 'ilike', query],
          ],
        ],
      ],
      'kwargs': {
        'fields': productFields,
        'limit': 30,
        'context': compat.storableDefaultsContext,
      },
    });
    return [
      for (final row in (rows as List? ?? const []).cast<Map>())
        LineProduct.fromOdoo(
          Map<String, dynamic>.from(row),
          (v) => OdooCompat.normalizeTracking(v),
        ),
    ];
  }

  /// The product [id] as the form shows it, or null when it cannot be read.
  Future<LineProduct?> fetchProduct(int id) async {
    final row = await _readOne('product.product', id, productFields.where((f) => f != 'id').toList());
    if (row == null) return null;
    return LineProduct.fromOdoo(
      {'id': id, ...row},
      (v) => OdooCompat.normalizeTracking(v),
    );
  }

  Future<Map<String, dynamic>?> _readOne(
    String model,
    int id,
    List<String> fields,
  ) async {
    final rows = await callKw({
      'model': model,
      'method': 'read',
      'args': [
        [id],
        fields,
      ],
      'kwargs': const {},
    });
    return (rows is List && rows.isNotEmpty) ? Map<String, dynamic>.from(rows.first as Map) : null;
  }

  /// What a transfer says about its lines: its operation type's code and lot
  /// settings, its two locations and its company. For a batch, the batch's type
  /// (a batch has no locations of its own).
  Future<LineContext> fetchPickingContext({
    required int pickingId,
    bool isBatch = false,
  }) async {
    final document = await _readOne(
      isBatch ? 'stock.picking.batch' : 'stock.picking',
      pickingId,
      [
        'picking_type_id',
        'company_id',
        if (!isBatch) ...['location_id', 'location_dest_id'],
      ],
    );
    if (document == null) return const LineContext();

    final typeId = LinePlace.from(document['picking_type_id'])?.id;
    final type = typeId == null
        ? null
        : await _readOne('stock.picking.type', typeId, [
            'code',
            'use_create_lots',
            'use_existing_lots',
          ]);

    return LineContext(
      code: type?['code'] as String?,
      createLots: type?['use_create_lots'] == true,
      existingLots: type?['use_existing_lots'] != false,
      source: LinePlace.from(document['location_id']),
      destination: LinePlace.from(document['location_dest_id']),
      companyId: LinePlace.from(document['company_id'])?.id,
    );
  }

  /// Whether serial numbers can be assigned to [moveId] in one go, and how many it
  /// still needs.
  ///
  /// `display_assign_serial` is the field Odoo's own **Assign Serial Numbers**
  /// button is shown by, on every release from 16 to 20 — so the app offers it
  /// exactly where Odoo does, rather than guessing from the operation type. Any
  /// failure reads as "not offered": the button is an extra, never a reason for
  /// the form not to open.
  Future<SerialAssignment> fetchSerialAssignment(int moveId) async {
    try {
      final move = await _readOne('stock.move', moveId, [
        'display_assign_serial',
        'product_uom_qty',
      ]);
      if (move == null || move['display_assign_serial'] != true) {
        return SerialAssignment.none;
      }
      final numbered = await callKw({
        'model': 'stock.move.line',
        'method': 'search_count',
        'args': [
          [
            ['move_id', '=', moveId],
            '|',
            ['lot_id', '!=', false],
            ['lot_name', '!=', false],
          ],
        ],
        'kwargs': const {},
      });
      final demand = (move['product_uom_qty'] as num?)?.ceil() ?? 0;
      final left = demand - (numbered is int ? numbered : 0);
      return SerialAssignment(allowed: true, remaining: left < 1 ? 1 : left);
    } catch (_) {
      return SerialAssignment.none;
    }
  }

  /// What a manufacturing order says about its lines: its type's component-lot
  /// setting (17 and later), the locations a component comes from and a by-product
  /// goes to, and its company.
  Future<LineContext> fetchOrderContext(int productionId) async {
    final compat = await OdooCompat.current();
    final order = await _readOne('mrp.production', productionId, [
      'picking_type_id',
      'company_id',
      'location_src_id',
      'location_dest_id',
    ]);
    if (order == null) return const LineContext(code: 'mrp_operation');

    var createComponentsLots = false;
    final typeId = LinePlace.from(order['picking_type_id'])?.id;
    if (typeId != null && compat.major >= 17) {
      final type = await _readOne('stock.picking.type', typeId, [
        'use_create_components_lots',
      ]);
      createComponentsLots = type?['use_create_components_lots'] == true;
    }

    return LineContext(
      code: 'mrp_operation',
      createComponentsLots: createComponentsLots,
      source: LinePlace.from(order['location_src_id']),
      destination: LinePlace.from(order['location_dest_id']),
      companyId: LinePlace.from(order['company_id'])?.id,
    );
  }

  /// Locations whose name matches [query]. [childOf] limits them to a document's
  /// own location and what is under it, as Odoo's `child_of parent_location_id`
  /// does; [companyId] to that company's (and the shared ones).
  Future<List<LinePlace>> searchLocations(
    String query, {
    int? childOf,
    int? companyId,
  }) async {
    final rows = await callKw({
      'model': 'stock.location',
      'method': 'search_read',
      'args': [
        [
          if (childOf != null) ['id', 'child_of', childOf],
          if (childOf == null) ['usage', 'in', ['internal', 'transit']],
          if (companyId != null) ['company_id', 'in', [companyId, false]],
          if (query.isNotEmpty) ['complete_name', 'ilike', query],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'complete_name'],
        'limit': 20,
      },
    });
    return _places(rows, 'complete_name');
  }

  /// Packages whose name matches [query], on whichever model this release keeps
  /// them (`stock.quant.package`, `stock.package` from 19).
  Future<List<LinePlace>> searchPackages(String query, {int? companyId}) async {
    final compat = await OdooCompat.current();
    final rows = await callKw({
      'model': compat.packageModel,
      'method': 'search_read',
      'args': [
        [
          if (companyId != null) ['company_id', 'in', [companyId, false]],
          if (query.isNotEmpty) ['name', 'ilike', query],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name'],
        'limit': 20,
      },
    });
    return _places(rows, 'name');
  }

  /// Partners whose name matches [query], for the owner field.
  Future<List<LinePlace>> searchOwners(String query) async {
    final rows = await callKw({
      'model': 'res.partner',
      'method': 'search_read',
      'args': [
        [
          if (query.isNotEmpty) ['name', 'ilike', query],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'display_name'],
        'limit': 20,
      },
    });
    return _places(rows, 'display_name');
  }

  /// Lots and serial numbers of [productId] whose name matches [query].
  Future<List<LinePlace>> searchLots(
    String query,
    int productId, {
    int? companyId,
  }) async {
    final rows = await callKw({
      'model': 'stock.lot',
      'method': 'search_read',
      'args': [
        [
          ['product_id', '=', productId],
          if (companyId != null) ['company_id', 'in', [companyId, false]],
          if (query.isNotEmpty) ['name', 'ilike', query],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name'],
        'limit': 20,
      },
    });
    return _places(rows, 'name');
  }

  List<LinePlace> _places(Object? rows, String nameKey) => [
    for (final row in (rows as List? ?? const []).cast<Map>())
      if (row['id'] is int) LinePlace(row['id'] as int, '${row[nameKey] ?? row['name'] ?? row['id']}'),
  ];

  /// Where else [productId] is in stock — Odoo's "Quantity in Stock": internal
  /// locations of the company with some on hand. From Odoo 19 only what is under
  /// [parentLocationId], the transfer's source (`child_of parent_location_id`).
  Future<List<StockQuant>> fetchStockQuants({
    required int productId,
    int? parentLocationId,
    int? companyId,
  }) async {
    final compat = await OdooCompat.current();
    final rows = await callKw({
      'model': 'stock.quant',
      'method': 'search_read',
      'args': [
        [
          ['product_id', '=', productId],
          ['location_id.usage', '=', 'internal'],
          ['quantity', '>', 0],
          if (companyId != null) ['company_id', '=', companyId],
          if (compat.major >= 19 && parentLocationId != null)
            ['location_id', 'child_of', parentLocationId],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'location_id', 'lot_id', 'package_id', 'owner_id', 'quantity'],
        'order': 'quantity desc',
        'limit': 20,
      },
    });
    return [
      for (final row in (rows as List? ?? const []).cast<Map>())
        StockQuant.fromOdoo(Map<String, dynamic>.from(row)),
    ];
  }

  /// A transfer's move line as it stands, for its form to start from.
  Future<LineValues> fetchMoveLineValues(int moveLineId) async {
    final compat = await OdooCompat.current();
    final line = await _readOne('stock.move.line', moveLineId, [
      'location_id',
      'location_dest_id',
      'package_id',
      'result_package_id',
      'owner_id',
      'lot_id',
      'lot_name',
      compat.lineUomField,
      compat.moveLineQty,
      if (compat.hasOutermostPackage) 'outermost_result_package_id',
    ]);
    if (line == null) return const LineValues();
    final lotName = line['lot_name'];
    return LineValues(
      source: LinePlace.from(line['location_id']),
      destination: LinePlace.from(line['location_dest_id']),
      package: LinePlace.from(line['package_id']),
      resultPackage: LinePlace.from(line['result_package_id']),
      outermostPackage: LinePlace.from(line['outermost_result_package_id']),
      owner: LinePlace.from(line['owner_id']),
      lot: LinePlace.from(line['lot_id']),
      lotName: lotName is String && lotName.isNotEmpty ? lotName : null,
      unit: LinePlace.from(line[compat.lineUomField]),
      quantity: (line[compat.moveLineQty] as num?)?.toDouble(),
    );
  }

  /// An inventory count's quant as it stands.
  Future<LineValues> fetchQuantValues(int quantId) async {
    final compat = await OdooCompat.current();
    final quant = await _readOne('stock.quant', quantId, [
      'location_id',
      'package_id',
      'owner_id',
      'lot_id',
      compat.lineUomField,
    ]);
    if (quant == null) return const LineValues();
    return LineValues(
      source: LinePlace.from(quant['location_id']),
      package: LinePlace.from(quant['package_id']),
      owner: LinePlace.from(quant['owner_id']),
      lot: LinePlace.from(quant['lot_id']),
      unit: LinePlace.from(quant[compat.lineUomField]),
    );
  }
}
