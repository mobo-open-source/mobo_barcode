import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_access.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/model/line_form_data.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/count/services/line_form_service.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';

/// What the line form asks Odoo and what it writes, on 16 to 20 — against a
/// recorder that answers the way each release's models do.
void main() {
  late List<Map<String, dynamic>> calls;
  late Object? Function(Map<String, dynamic>) respond;

  setUp(() {
    calls = [];
    respond = (_) => [];
    LineFormService.callKw = (payload) async {
      calls.add(payload);
      return respond(payload);
    };
    CountInventoryService.callKw = (payload) async {
      calls.add(payload);
      return respond(payload);
    };
    OperationsService.sessionUserId = () async => 2;
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    LineFormService.callKw = OdooSessionManager.callKwWithCompany;
    CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
    OperationsService.sessionUserId = () async {
      final session = await OdooSessionManager.getCurrentSession();
      return session?.userId;
    };
    OdooAccess.callKw = OdooSessionManager.callKwWithCompany;
  });

  String call(Map<String, dynamic> c) => '${c['model']}.${c['method']}';
  Map<String, dynamic> first(String name) => calls.firstWhere((c) => call(c) == name);
  List domainOf(Map<String, dynamic> c) => (c['args'] as List).first as List;
  List fieldsOf(Map<String, dynamic> c) {
    final args = c['args'] as List;
    // `read` takes its fields as the second argument; `search_read` in the kwargs.
    return args.length > 1 ? args[1] as List : (c['kwargs'] as Map)['fields'] as List;
  }

  group('the groups', () {
    void members(Map<String, bool?> membership) {
      OdooAccess.callKw = (payload) async {
        final group = (payload['args'] as List).last as String;
        final answer = membership[group];
        if (answer == null) throw Exception('no answer');
        return answer;
      };
    }

    test('are each read, and kept apart', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      members({
        'stock.group_stock_multi_locations': true,
        'stock.group_production_lot': false,
        'stock.group_tracking_lot': true,
        'stock.group_tracking_owner': false,
        'uom.group_uom': true,
      });

      final groups = await LineFormService().fetchGroups();

      expect(groups.multiLocations, isTrue);
      expect(groups.lots, isFalse);
      expect(groups.packages, isTrue);
      expect(groups.owners, isFalse);
      expect(groups.uom, isTrue);
    });

    test('a server that does not answer keeps the locations and the lot, not the rest',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      members({});

      final groups = await LineFormService().fetchGroups();

      expect(groups.multiLocations, isTrue);
      expect(groups.lots, isTrue);
      expect(groups.packages, isFalse);
      expect(groups.owners, isFalse);
      expect(groups.uom, isFalse);
    });
  });

  group('what an operation says about its lines', () {
    test('a transfer: its type\'s code and lot settings, its locations', () async {
      respond = (c) {
        switch (call(c)) {
          case 'stock.picking.read':
            return [
              {
                'id': 7,
                'picking_type_id': [3, 'Receipts'],
                'company_id': [1, 'My Company'],
                'location_id': [4, 'Vendors'],
                'location_dest_id': [8, 'WH/Stock'],
              },
            ];
          case 'stock.picking.type.read':
            return [
              {'id': 3, 'code': 'incoming', 'use_create_lots': true, 'use_existing_lots': false},
            ];
        }
        return [];
      };

      final context = await LineFormService().fetchPickingContext(pickingId: 7);

      expect(context.code, 'incoming');
      expect(context.createLots, isTrue);
      expect(context.existingLots, isFalse);
      expect(context.source, const LinePlace(4, 'Vendors'));
      expect(context.destination, const LinePlace(8, 'WH/Stock'));
      expect(context.companyId, 1);
    });

    test('a batch: its type, and no locations of its own', () async {
      respond = (c) {
        switch (call(c)) {
          case 'stock.picking.batch.read':
            return [
              {'id': 2, 'picking_type_id': [3, 'Deliveries'], 'company_id': [1, 'Co']},
            ];
          case 'stock.picking.type.read':
            return [
              {'id': 3, 'code': 'outgoing', 'use_create_lots': false, 'use_existing_lots': true},
            ];
        }
        return [];
      };

      final context = await LineFormService().fetchPickingContext(pickingId: 2, isBatch: true);

      expect(context.code, 'outgoing');
      expect(context.source, isNull);
      expect(fieldsOf(first('stock.picking.batch.read')), isNot(contains('location_id')));
    });

    test('an unreadable transfer says nothing, rather than failing', () async {
      respond = (_) => [];

      final context = await LineFormService().fetchPickingContext(pickingId: 7);

      expect(context.code, isNull);
    });

    for (final version in [17, 18, 19, 20]) {
      test('Odoo $version: an order\'s type says whether component lots are created', () async {
        OdooCompat.debugCurrent = OdooCompat(version);
        respond = (c) {
          switch (call(c)) {
            case 'mrp.production.read':
              return [
                {
                  'id': 5,
                  'picking_type_id': [9, 'Manufacturing'],
                  'company_id': [1, 'Co'],
                  'location_src_id': [8, 'WH/Stock'],
                  'location_dest_id': [8, 'WH/Stock'],
                },
              ];
            case 'stock.picking.type.read':
              return [
                {'id': 9, 'use_create_components_lots': true},
              ];
          }
          return [];
        };

        final context = await LineFormService().fetchOrderContext(5);

        expect(context.code, 'mrp_operation');
        expect(context.createComponentsLots, isTrue);
        expect(context.source, const LinePlace(8, 'WH/Stock'));
      });
    }

    test('Odoo 16 has no such setting, so it is not asked for', () async {
      OdooCompat.debugCurrent = const OdooCompat(16);
      respond = (c) => call(c) == 'mrp.production.read'
          ? [
              {
                'id': 5,
                'picking_type_id': [9, 'Manufacturing'],
                'company_id': [1, 'Co'],
                'location_src_id': [8, 'WH/Stock'],
                'location_dest_id': [8, 'WH/Stock'],
              },
            ]
          : [];

      final context = await LineFormService().fetchOrderContext(5);

      expect(context.createComponentsLots, isFalse);
      expect(calls.map(call), isNot(contains('stock.picking.type.read')));
    });
  });

  group('the records the fields choose between', () {
    test('locations: what is under the document\'s own, in its company', () async {
      respond = (_) => [
        {'id': 8, 'complete_name': 'WH/Stock'},
        {'id': 12, 'complete_name': 'WH/Stock/Shelf 1'},
      ];

      final places = await LineFormService().searchLocations('shelf', childOf: 8, companyId: 1);

      expect(places, [const LinePlace(8, 'WH/Stock'), const LinePlace(12, 'WH/Stock/Shelf 1')]);
      final domain = domainOf(calls.single);
      expect(domain, contains(equals(['id', 'child_of', 8])));
      expect(domain, contains(equals(['company_id', 'in', [1, false]])));
      expect(domain, contains(equals(['complete_name', 'ilike', 'shelf'])));
    });

    test('locations with no document to be under are the internal ones', () async {
      await LineFormService().searchLocations('');

      expect(domainOf(calls.single), contains(equals(['usage', 'in', ['internal', 'transit']])));
    });

    for (final (version, model) in [
      (16, 'stock.quant.package'),
      (17, 'stock.quant.package'),
      (18, 'stock.quant.package'),
      (19, 'stock.package'),
      (20, 'stock.package'),
    ]) {
      test('Odoo $version: packages are on $model', () async {
        OdooCompat.debugCurrent = OdooCompat(version);

        await LineFormService().searchPackages('PACK', companyId: 1);

        expect(calls.single['model'], model);
        expect(domainOf(calls.single), contains(equals(['name', 'ilike', 'PACK'])));
      });
    }

    test('owners are partners', () async {
      respond = (_) => [
        {'id': 21, 'display_name': 'Azure Interior'},
      ];

      final owners = await LineFormService().searchOwners('azure');

      expect(owners.single, const LinePlace(21, 'Azure Interior'));
      expect(calls.single['model'], 'res.partner');
    });

    test('lots are those of the product, in the company', () async {
      respond = (_) => [
        {'id': 41, 'name': 'LOT-A'},
      ];

      final lots = await LineFormService().searchLots('LOT', 11, companyId: 1);

      expect(lots.single, const LinePlace(41, 'LOT-A'));
      expect(domainOf(calls.single), [
        ['product_id', '=', 11],
        ['company_id', 'in', [1, false]],
        ['name', 'ilike', 'LOT'],
      ]);
    });

    test('Quantity in Stock: internal locations with some on hand', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      respond = (_) => [
        {
          'id': 90,
          'location_id': [8, 'WH/Stock'],
          'lot_id': [41, 'LOT-A'],
          'package_id': false,
          'owner_id': false,
          'quantity': 12.0,
        },
      ];

      final quants = await LineFormService().fetchStockQuants(productId: 11, parentLocationId: 4, companyId: 1);

      expect(quants.single.location, const LinePlace(8, 'WH/Stock'));
      expect(quants.single.lot, const LinePlace(41, 'LOT-A'));
      expect(quants.single.package, isNull);
      expect(quants.single.quantity, 12);
      final domain = domainOf(calls.single);
      expect(domain, contains(equals(['location_id.usage', '=', 'internal'])));
      expect(domain, contains(equals(['quantity', '>', 0])));
      expect(domain.map((leaf) => leaf is List ? leaf.first : leaf), isNot(contains('location_id')),
          reason: '18 lists all internal quants of the product');
    });

    test('from Odoo 19, only what is under the transfer\'s source', () async {
      OdooCompat.debugCurrent = const OdooCompat(19);

      await LineFormService().fetchStockQuants(productId: 11, parentLocationId: 4, companyId: 1);

      expect(domainOf(calls.single), contains(equals(['location_id', 'child_of', 4])));
    });
  });

  group('a line as it stands', () {
    test('Odoo 18: its fields, with this release\'s names', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      respond = (_) => [
        {
          'id': 41,
          'location_id': [4, 'WH/Stock'],
          'location_dest_id': [9, 'Customers'],
          'package_id': [5, 'PACK1'],
          'result_package_id': false,
          'owner_id': false,
          'lot_id': false,
          'lot_name': 'NEW-LOT',
          'product_uom_id': [1, 'Units'],
          'quantity': 3.0,
        },
      ];

      final values = await LineFormService().fetchMoveLineValues(41);

      expect(values.source, const LinePlace(4, 'WH/Stock'));
      expect(values.destination, const LinePlace(9, 'Customers'));
      expect(values.package, const LinePlace(5, 'PACK1'));
      expect(values.resultPackage, isNull);
      expect(values.lotName, 'NEW-LOT');
      expect(values.unit, const LinePlace(1, 'Units'));
      expect(values.quantity, 3);
      final fields = fieldsOf(calls.single);
      expect(fields, contains('quantity'));
      expect(fields, isNot(contains('outermost_result_package_id')));
    });

    test('Odoo 16 has qty_done, and Odoo 20 uom_id', () async {
      OdooCompat.debugCurrent = const OdooCompat(16);
      respond = (_) => [<String, dynamic>{'id': 41}];
      await LineFormService().fetchMoveLineValues(41);
      expect(fieldsOf(calls.last), contains('qty_done'));

      OdooCompat.debugCurrent = const OdooCompat(20);
      await LineFormService().fetchMoveLineValues(41);
      expect(fieldsOf(calls.last), contains('uom_id'));
      expect(fieldsOf(calls.last), isNot(contains('product_uom_id')));
    });

    test('the container package is read from 19', () async {
      OdooCompat.debugCurrent = const OdooCompat(19);
      respond = (_) => [
        {
          'id': 41,
          'outermost_result_package_id': [7, 'CONTAINER'],
        },
      ];

      final values = await LineFormService().fetchMoveLineValues(41);

      expect(values.outermostPackage, const LinePlace(7, 'CONTAINER'));
    });

    test('a count\'s quant: its location, package, owner, lot and unit', () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      respond = (_) => [
        {
          'id': 90,
          'location_id': [8, 'WH/Stock'],
          'package_id': [5, 'PACK1'],
          'owner_id': [21, 'Azure'],
          'lot_id': [41, 'LOT-A'],
          'uom_id': [1, 'Units'],
        },
      ];

      final values = await LineFormService().fetchQuantValues(90);

      expect(values.source, const LinePlace(8, 'WH/Stock'));
      expect(values.package, const LinePlace(5, 'PACK1'));
      expect(values.owner, const LinePlace(21, 'Azure'));
      expect(values.lot, const LinePlace(41, 'LOT-A'));
      expect(values.unit, const LinePlace(1, 'Units'));
    });
  });

  group('adding a line to a transfer', () {
    Future<Map<String, dynamic>> add(int version, {
      int? lotId,
      String? lotName,
      int? packageId,
      int? resultPackageId,
      int? outermostPackageId,
      int? ownerId,
      int? uomId,
    }) async {
      OdooCompat.debugCurrent = OdooCompat(version);
      respond = (_) => 55;
      await CountInventoryService().createMoveLineForPicking(
        pickingId: 7,
        productId: 11,
        locationId: 4,
        locationDestId: 9,
        qtyDone: 2,
        companyId: 1,
        lotId: lotId,
        lotName: lotName,
        packageId: packageId,
        resultPackageId: resultPackageId,
        outermostPackageId: outermostPackageId,
        ownerId: ownerId,
        uomId: uomId,
      );
      return Map<String, dynamic>.from(((calls.last['args'] as List).first) as Map);
    }

    test('with a package, a destination package and an owner', () async {
      final values = await add(18, packageId: 5, resultPackageId: 6, ownerId: 21);

      expect(values['package_id'], 5);
      expect(values['result_package_id'], 6);
      expect(values['owner_id'], 21);
    });

    test('with what it was not given, it sends nothing for', () async {
      final values = await add(18);

      expect(values.keys, isNot(contains('package_id')));
      expect(values.keys, isNot(contains('result_package_id')));
      expect(values.keys, isNot(contains('owner_id')));
      expect(values.keys, isNot(contains('lot_name')));
    });

    test('a lot chosen goes as lot_id', () async {
      final values = await add(18, lotId: 41, lotName: 'IGNORED');

      expect(values['lot_id'], 41);
      expect(values.keys, isNot(contains('lot_name')), reason: 'the id wins');
    });

    test('a lot typed goes on the line as lot_name, as Odoo\'s form does', () async {
      final values = await add(18, lotName: '  NEW-LOT ');

      expect(values['lot_name'], 'NEW-LOT');
      expect(values.keys, isNot(contains('lot_id')));
    });

    test('the unit goes to this release\'s field', () async {
      expect((await add(19, uomId: 3))['product_uom_id'], 3);
      expect((await add(20, uomId: 3))['uom_id'], 3);
    });

    test('the container package is Odoo 19\'s', () async {
      expect((await add(18, outermostPackageId: 9)).keys, isNot(contains('outermost_result_package_id')));
      expect((await add(19, outermostPackageId: 9))['outermost_result_package_id'], 9);
      expect((await add(20, outermostPackageId: 9))['outermost_result_package_id'], 9);
    });

    test('the quantity is this release\'s', () async {
      expect((await add(16))['qty_done'], 2);
      final v18 = await add(18);
      expect(v18['quantity'], 2);
      expect(v18['picked'], isTrue);
    });
  });

  group('changing a line', () {
    Future<Map<String, dynamic>?> change(int version, {
      double? quantity,
      LineChange<int>? source,
      LineChange<int>? destination,
      LineChange<int>? package,
      LineChange<int>? resultPackage,
      LineChange<int>? outermost,
      LineChange<int>? owner,
      LineChange<int>? lot,
      LineChange<String>? lotName,
      LineChange<int>? unit,
    }) async {
      OdooCompat.debugCurrent = OdooCompat(version);
      calls.clear();
      respond = (_) => true;
      await CountInventoryService().updateMoveLineFields(
        moveLineId: 41,
        quantity: quantity,
        source: source,
        destination: destination,
        package: package,
        resultPackage: resultPackage,
        outermostPackage: outermost,
        owner: owner,
        lot: lot,
        lotName: lotName,
        unit: unit,
      );
      if (calls.isEmpty) return null;
      expect(call(calls.single), 'stock.move.line.write');
      expect(calls.single['args'][0], [41]);
      return Map<String, dynamic>.from(calls.single['args'][1] as Map);
    }

    test('writes only what changed', () async {
      final values = await change(18, owner: const LineChange(21));

      expect(values, {'owner_id': 21});
    });

    test('nothing changed is nothing written', () async {
      expect(await change(18), isNull);
    });

    test('a field cleared is written false', () async {
      final values = await change(18, package: const LineChange<int>(null), owner: const LineChange<int>(null));

      expect(values, {'package_id': false, 'owner_id': false});
    });

    test('the quantity is this release\'s, and processes the line from 17', () async {
      expect(await change(16, quantity: 4), {'qty_done': 4});
      expect(await change(17, quantity: 4), {'quantity': 4, 'picked': true});
      expect(await change(20, quantity: 4), {'quantity': 4, 'picked': true});
    });

    test('locations, both ways', () async {
      final values = await change(
        19,
        source: const LineChange(4),
        destination: const LineChange(9),
      );

      expect(values, {'location_id': 4, 'location_dest_id': 9});
    });

    test('a chosen lot beats a typed name', () async {
      final values = await change(
        18,
        lot: const LineChange(41),
        lotName: const LineChange('TYPED'),
      );

      expect(values, {'lot_id': 41});
    });

    test('a typed lot name goes to lot_name', () async {
      final values = await change(18, lotName: const LineChange('TYPED'));

      expect(values, {'lot_name': 'TYPED'});
    });

    test('the unit follows this release', () async {
      expect(await change(19, unit: const LineChange(3)), {'product_uom_id': 3});
      expect(await change(20, unit: const LineChange(3)), {'uom_id': 3});
    });

    test('packages: the container is from 19', () async {
      expect(
        await change(18, resultPackage: const LineChange(6), outermost: const LineChange(9)),
        {'result_package_id': 6},
      );
      expect(
        await change(19, resultPackage: const LineChange(6), outermost: const LineChange(9)),
        {'result_package_id': 6, 'outermost_result_package_id': 9},
      );
    });
  });

  group('Odoo Community', () {
    OdooCompat community(int v) => OdooCompat(v, hasStockBarcode: false);

    test('a line is read without the container package, which is not there', () async {
      OdooCompat.debugCurrent = community(19);
      respond = (_) => [<String, dynamic>{'id': 41}];

      await LineFormService().fetchMoveLineValues(41);

      expect(fieldsOf(calls.single), isNot(contains('outermost_result_package_id')));
    });

    test('and with it where `stock_barcode` is installed', () async {
      OdooCompat.debugCurrent = const OdooCompat(19);
      respond = (_) => [<String, dynamic>{'id': 41}];

      await LineFormService().fetchMoveLineValues(41);

      expect(fieldsOf(calls.single), contains('outermost_result_package_id'));
    });

    test('a line is added without it', () async {
      OdooCompat.debugCurrent = community(19);
      respond = (_) => 55;

      await CountInventoryService().createMoveLineForPicking(
        pickingId: 7,
        productId: 11,
        locationId: 4,
        locationDestId: 9,
        qtyDone: 2,
        companyId: 1,
        resultPackageId: 6,
        outermostPackageId: 9,
      );

      final values = Map<String, dynamic>.from(((calls.last['args'] as List).first) as Map);
      expect(values['result_package_id'], 6);
      expect(values.keys, isNot(contains('outermost_result_package_id')));
    });

    test('a line is changed without it', () async {
      OdooCompat.debugCurrent = community(20);
      respond = (_) => true;

      await CountInventoryService().updateMoveLineFields(
        moveLineId: 41,
        resultPackage: const LineChange(6),
        outermostPackage: const LineChange(9),
      );

      expect(Map<String, dynamic>.from(calls.single['args'][1] as Map), {'result_package_id': 6});
    });

    test('a line is deleted, and a count line cleared, with the methods every edition has',
        () async {
      for (final version in [16, 17, 18, 19, 20]) {
        calls.clear();
        OdooCompat.debugCurrent = community(version);
        respond = (_) => true;

        await CountInventoryService().deleteMoveLine(41);
        await CountInventoryService().clearInventoryCount(5);

        expect(calls.map(call), ['stock.move.line.unlink', 'stock.quant.${version >= 17 ? 'action_clear_inventory_quantity' : 'action_set_inventory_quantity_to_zero'}'],
            reason: 'Odoo $version');
      }
    });

    test('the quantity in stock, the packages, the owners and the lots are plain models', () async {
      OdooCompat.debugCurrent = community(19);
      respond = (_) => [];

      await LineFormService().fetchStockQuants(productId: 11, parentLocationId: 4, companyId: 1);
      await LineFormService().searchPackages('P');
      await LineFormService().searchOwners('A');
      await LineFormService().searchLots('L', 11);

      expect(calls.map((c) => c['model']), [
        'stock.quant',
        'stock.package',
        'res.partner',
        'stock.lot',
      ]);
    });
  });
}
