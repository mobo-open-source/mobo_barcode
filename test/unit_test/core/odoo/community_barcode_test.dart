import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';
import 'package:mobo_barcode/features/scan/services/main_menu_scan_service.dart';

/// Covers the paths a server without Enterprise `stock_barcode` takes. The
/// RPC layer is replaced by a recorder, so these run without a server.
void main() {
  group('OdooCompat.hasStockBarcode', () {
    test('defaults to Enterprise so existing tables are unchanged', () {
      expect(const OdooCompat(17).hasStockBarcode, isTrue);
      expect(const OdooCompat(17).hasQuantBarcodeFields, isTrue);
    });

    test('Community drops the quant fields stock_barcode adds', () {
      for (final major in [16, 17, 18, 19]) {
        expect(
          OdooCompat(major, hasStockBarcode: false).hasQuantBarcodeFields,
          isFalse,
          reason: 'Odoo $major without stock_barcode',
        );
      }
    });

    test('Odoo 16 never had them, with or without the module', () {
      expect(const OdooCompat(16).hasQuantBarcodeFields, isFalse);
    });
  });

  group('BarcodeScanResolver Community lookup', () {
    late List<Map<String, dynamic>> calls;
    late Object? Function(Map<String, dynamic> payload) respond;

    setUp(() {
      calls = [];
      respond = (_) => <dynamic>[];
      BarcodeScanResolver.callKw = (payload) async {
        calls.add(payload);
        final answer = respond(payload);
        if (answer is Exception) throw answer;
        return answer;
      };
    });

    tearDown(() {
      BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
    });

    List<dynamic> domainOf(Map<String, dynamic> call) =>
        (call['args'] as List).first as List<dynamic>;

    Map<String, dynamic> callFor(String model) =>
        calls.firstWhere((call) => call['model'] == model);

    test('Odoo 18 searches every model Odoo 18 matches, one record each',
        () async {
      await BarcodeScanResolver.fetchFromModels(
        '4006381333931',
        modelName: false,
        compat: const OdooCompat(18, hasStockBarcode: false),
        isGs1: false,
      );

      expect(
        calls.map((call) => call['model']).toSet(),
        {
          'stock.location',
          'product.product',
          'product.packaging',
          'stock.lot',
          'stock.quant.package',
        },
      );
      expect(domainOf(callFor('product.product')), [
        ['barcode', '=', '4006381333931'],
      ]);
      // Lots and packages are matched on their name, not a barcode column.
      expect(domainOf(callFor('stock.lot')), [
        ['name', '=', '4006381333931'],
      ]);
      expect(domainOf(callFor('stock.quant.package')), [
        ['name', '=', '4006381333931'],
      ]);
      expect(callFor('product.product')['kwargs']['limit'], 1);
    });

    test('Odoo 19 matches product.uom and the package models', () async {
      await BarcodeScanResolver.fetchFromModels(
        'X',
        modelName: false,
        compat: const OdooCompat(19, hasStockBarcode: false),
        isGs1: false,
      );

      expect(
        calls.map((call) => call['model']).toSet(),
        {
          'stock.location',
          'product.product',
          'product.uom',
          'stock.lot',
          'stock.package',
          'stock.package.type',
        },
      );
      // 19 returns every match, so no limit is sent.
      expect(callFor('product.product')['kwargs'].containsKey('limit'), isFalse);
    });

    test('a digits-only GS1 scan matches the zero-stripped value with ilike',
        () async {
      await BarcodeScanResolver.fetchFromModels(
        '00012345678905',
        modelName: 'product.product',
        compat: const OdooCompat(18, hasStockBarcode: false),
        isGs1: true,
      );

      expect(calls, hasLength(1));
      expect(domainOf(calls.single), [
        ['barcode', 'ilike', '12345678905'],
      ]);
      // GS1 searches return every match, on every release.
      expect(calls.single['kwargs'].containsKey('limit'), isFalse);
    });

    test('a GS1 scan with letters in it is matched literally', () async {
      await BarcodeScanResolver.fetchFromModels(
        'LOT-A1',
        modelName: 'stock.lot',
        compat: const OdooCompat(18, hasStockBarcode: false),
        isGs1: true,
      );

      expect(domainOf(calls.single), [
        ['name', '=', 'LOT-A1'],
      ]);
    });

    test('a per-model domain narrows only that model', () async {
      await BarcodeScanResolver.fetchFromModels(
        'LOT1',
        modelName: 'stock.lot',
        compat: const OdooCompat(17, hasStockBarcode: false),
        isGs1: false,
        domainsByModel: {
          'stock.lot': [
            ['product_id', '=', 5],
          ],
        },
      );

      expect(domainOf(calls.single), [
        ['name', '=', 'LOT1'],
        ['product_id', '=', 5],
      ]);
    });

    test('many2one values come back as bare ids, like read(load=False)',
        () async {
      respond = (payload) => payload['model'] == 'product.product'
          ? [
              {
                'id': 7,
                'display_name': 'Desk',
                'uom_id': [1, 'Units'],
                'tracking': 'none',
              },
            ]
          : <dynamic>[];

      final records = await BarcodeScanResolver.fetchFromModels(
        'X',
        modelName: 'product.product',
        compat: const OdooCompat(18, hasStockBarcode: false),
        isGs1: false,
      );

      expect(records['product.product']!.single['uom_id'], 1);
      expect(records['product.product']!.single['display_name'], 'Desk');
    });

    test('a packaging match brings its product along', () async {
      respond = (payload) {
        switch (payload['model']) {
          case 'product.packaging':
            return [
              {
                'id': 3,
                'barcode': 'BOX',
                'qty': 12.0,
                'product_id': [7, 'Desk'],
              },
            ];
          case 'product.product':
            // Nothing carries this barcode itself; only the follow-up read of
            // the packaging's product, by id, finds the product.
            final firstLeaf = ((payload['args'] as List).first as List).first;
            return (firstLeaf as List).first == 'id'
                ? [
                    {'id': 7, 'display_name': 'Desk'},
                  ]
                : <dynamic>[];
        }
        return <dynamic>[];
      };

      final records = await BarcodeScanResolver.fetchFromModels(
        'BOX',
        modelName: false,
        compat: const OdooCompat(18, hasStockBarcode: false),
        isGs1: false,
      );

      expect(records['product.packaging']!.single['product_id'], 7);
      // The resolver reads the product from here, not from the packaging.
      expect(records['product.product']!.map((row) => row['id']), [7]);
      final productRead = calls.lastWhere(
        (call) => call['model'] == 'product.product',
      );
      expect(domainOf(productRead), [
        ['id', 'in', [7]],
      ]);
    });

    test('a model that fails is skipped, not fatal', () async {
      respond = (payload) {
        if (payload['model'] == 'stock.lot') return Exception('no access');
        if (payload['model'] == 'product.product') {
          return [
            {'id': 7},
          ];
        }
        return <dynamic>[];
      };

      final records = await BarcodeScanResolver.fetchFromModels(
        'X',
        modelName: false,
        compat: const OdooCompat(18, hasStockBarcode: false),
        isGs1: false,
      );

      expect(records.keys, ['product.product']);
    });

    test('asks for names without the [code] prefix, as the controller does',
        () async {
      await BarcodeScanResolver.fetchFromModels(
        'X',
        modelName: 'product.product',
        compat: const OdooCompat(17, hasStockBarcode: false),
        isGs1: false,
      );

      expect(
        calls.single['kwargs']['context'],
        {'display_default_code': false},
      );
    });
  });

  group('MainMenuScanService', () {
    late List<Map<String, dynamic>> calls;
    late Object? Function(Map<String, dynamic> payload) respond;

    setUp(() {
      calls = [];
      respond = (_) => <dynamic>[];
      BarcodeScanResolver.callKw = (_) async => <dynamic>[];
      MainMenuScanService.callKw = (payload) async {
        calls.add(payload);
        return respond(payload);
      };
    });

    tearDown(() {
      BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
      MainMenuScanService.callKw = OdooSessionManager.callKwWithCompany;
    });

    test('a transfer reference opens that transfer', () async {
      respond = (payload) =>
          payload['model'] == 'stock.picking' ? [42] : <dynamic>[];

      final result = await MainMenuScanService.resolve('WH/IN/00007');

      expect(result, MainMenuScanService.pickingAction(42));
      final search = calls.first;
      expect(search['method'], 'search');
      expect((search['args'] as List).first, [
        ['name', '=', 'WH/IN/00007'],
      ]);
    });

    test('a batch transfer name opens that batch', () async {
      respond = (payload) =>
          payload['model'] == 'stock.picking.batch' ? [7] : <dynamic>[];

      // Odoo 19 names a batch BATCH/<type>/<number>.
      final result = await MainMenuScanService.resolve('BATCH/OUT/00002');

      expect(result, MainMenuScanService.batchAction(7));
      expect((calls.first['args'] as List).first, [
        ['name', '=', 'BATCH/OUT/00002'],
      ]);
    });

    test('a batch is found without asking which group the user is in',
        () async {
      respond = (payload) =>
          payload['model'] == 'stock.picking.batch' ? [7] : <dynamic>[];

      await MainMenuScanService.resolve('BATCH/OUT/00002');

      expect(
        calls.where((call) => call['model'] == 'res.users'),
        isEmpty,
      );
    });

    test('a server without batch transfers just moves on to the transfers',
        () async {
      respond = (payload) {
        if (payload['model'] == 'stock.picking.batch') {
          throw Exception("Object stock.picking.batch doesn't exist");
        }
        return payload['model'] == 'stock.picking' ? [42] : <dynamic>[];
      };

      final result = await MainMenuScanService.resolve('WH/IN/00007');

      expect(result, MainMenuScanService.pickingAction(42));
    });

    test('the batch action has the shape the scan screen reads', () {
      final action = MainMenuScanService.batchAction(7)['action']
          as Map<String, dynamic>;

      expect(action['tag'], 'stock_barcode_client_action');
      expect(action['res_model'], 'stock.picking.batch');
      expect(action['context'], {'active_id': 7});
    });

    group('manufacturing', () {
      test('an order reference opens that order, not a transfer', () async {
        respond = (payload) =>
            payload['model'] == 'mrp.production' ? [9] : <dynamic>[];

        final result = await MainMenuScanService.resolve('WH/MO/00009');

        expect(result, MainMenuScanService.productionAction(9));
        final search = calls.firstWhere((c) => c['model'] == 'mrp.production');
        expect((search['args'] as List).first, [
          ['name', '=', 'WH/MO/00009'],
        ]);
      });

      test('the Manufacturing operation barcode starts a new order of its type',
          () async {
        respond = (payload) {
          if (payload['model'] != 'stock.picking.type') return <dynamic>[];
          final domain = (payload['args'] as List).first as List;
          final manufacturing = domain.any(
            (leaf) => leaf is List && leaf[0] == 'code' && leaf[2] == 'mrp_operation',
          );
          return manufacturing ? [3] : <dynamic>[];
        };

        final result = await MainMenuScanService.resolve('WHMANUF');

        expect(result, MainMenuScanService.newProductionAction(3));
        final type = calls.firstWhere((c) => c['model'] == 'stock.picking.type');
        expect(
          (type['args'] as List).first,
          contains(equals(['barcode', '=', 'WHMANUF'])),
        );
      });

      test('and does not make a transfer out of the manufacturing type', () async {
        respond = (payload) {
          if (payload['model'] != 'stock.picking.type') return <dynamic>[];
          // Any search for the type, with or without the code, finds it.
          return [3];
        };

        await MainMenuScanService.resolve('WHMANUF');

        expect(
          calls.where(
            (c) => c['model'] == 'stock.picking' && c['method'] != 'search',
          ),
          isEmpty,
          reason: 'a transfer of a manufacturing type is not an order',
        );
      });

      test('a server without manufacturing just moves on', () async {
        respond = (payload) {
          if (payload['model'] == 'mrp.production') {
            throw Exception("Object mrp.production doesn't exist");
          }
          return <dynamic>[];
        };

        final result = await MainMenuScanService.resolve('NOTHING-HERE');

        expect(result['warning'], contains('NOTHING-HERE'));
      });

      test('the actions have the shape the scan screen reads', () {
        final order = MainMenuScanService.productionAction(9)['action']
            as Map<String, dynamic>;
        expect(order['tag'], 'stock_barcode_client_action');
        expect(order['res_model'], 'mrp.production');
        expect(MainMenuScanService.productionTarget(order),
            (orderId: 9, pickingTypeId: null));

        final created = MainMenuScanService.newProductionAction(3)['action']
            as Map<String, dynamic>;
        expect(created['res_model'], 'mrp.production');
        expect(MainMenuScanService.productionTarget(created),
            (orderId: null, pickingTypeId: 3));
      });

      test("the server's own action is read the same way", () {
        // `stock_barcode_mrp` answers an order with `{'active_id': id}` and a new
        // one with the whole request context, ids as the client sent them.
        expect(
          MainMenuScanService.productionTarget({
            'context': {'active_id': '12'},
          }),
          (orderId: 12, pickingTypeId: null),
        );
        expect(
          MainMenuScanService.productionTarget({
            'context': {'default_picking_type_id': 3, 'default_company_id': 1},
          }),
          (orderId: null, pickingTypeId: 3),
        );
        expect(
          MainMenuScanService.productionTarget({}),
          (orderId: null, pickingTypeId: null),
        );
      });

      test('an order is read for what its screen opens with', () async {
        respond = (_) => [
          {
            'id': 9,
            'name': 'WH/MO/00009',
            'state': 'confirmed',
            'picking_type_id': [3, 'WH: Manufacturing'],
          },
        ];

        final order = await MainMenuScanService.productionOf(9);

        expect(order!.name, 'WH/MO/00009');
        expect(order.state, 'confirmed');
        expect(order.pickingTypeId, 3);
      });

      test('an order that cannot be read is null, not an error', () async {
        respond = (_) => throw Exception('no access');

        expect(await MainMenuScanService.productionOf(9), isNull);
      });
    });

    test('the transfer action has the shape the scan screen reads', () {
      final action =
          MainMenuScanService.pickingAction(42)['action'] as Map<String, dynamic>;

      expect(action['type'], 'ir.actions.client');
      expect(action['tag'], 'stock_barcode_client_action');
      expect(action['res_model'], 'stock.picking');
      expect(action['context'], {'active_id': 42});
    });

    test('the product action filters stock by that product', () {
      final action = MainMenuScanService.productStockAction(9)['action']
          as Map<String, dynamic>;

      expect(action['type'], 'ir.actions.act_window');
      expect(action['res_model'], 'stock.quant');
      expect(action['domain'], [
        ['product_id', '=', 9],
      ]);
    });

    test('a lot name opens that lot, as stock_barcode does', () async {
      respond = (payload) => payload['model'] == 'stock.lot'
          ? [
              {'id': 5, 'display_name': 'LOT-0001'},
            ]
          : <dynamic>[];

      final result = await MainMenuScanService.resolve('LOT-0001');

      expect(result, MainMenuScanService.lotAction([5]));
      final search = calls.lastWhere((call) => call['model'] == 'stock.lot');
      expect((search['args'] as List).first, [
        ['name', '=', 'LOT-0001'],
      ]);
    });

    test('a name shared by several lots opens a list of them', () async {
      respond = (payload) => payload['model'] == 'stock.lot'
          ? [
              {'id': 5, 'display_name': 'LOT-0001'},
              {'id': 6, 'display_name': 'LOT-0001'},
            ]
          : <dynamic>[];

      final result = await MainMenuScanService.resolve('LOT-0001');
      final action = result['action'] as Map<String, dynamic>;

      expect(action['res_model'], 'stock.lot');
      expect(action.containsKey('res_id'), isFalse);
      expect(action['domain'], [
        ['id', 'in', [5, 6]],
      ]);
    });

    test('a single lot is named by id, several by domain', () {
      final one = MainMenuScanService.lotAction([5])['action'] as Map;
      final many = MainMenuScanService.lotAction([5, 6])['action'] as Map;

      expect(one['res_id'], 5);
      expect(one.containsKey('domain'), isFalse);
      expect(many.containsKey('res_id'), isFalse);
    });

    test('the product of a lot action comes from its first lot', () async {
      MainMenuScanService.callKw = (payload) async {
        calls.add(payload);
        return [
          {
            'id': 5,
            'product_id': [11, 'Office Lamp'],
          },
        ];
      };

      final byId = await MainMenuScanService.productOfLotAction(
        MainMenuScanService.lotAction([5])['action'] as Map,
      );
      final byDomain = await MainMenuScanService.productOfLotAction(
        MainMenuScanService.lotAction([5, 6])['action'] as Map,
      );

      expect(byId, 11);
      expect(byDomain, 11);
      expect(calls.first['args'], [
        [5],
        ['product_id'],
      ]);
      expect(calls.last['args'], [
        [5, 6],
        ['product_id'],
      ]);
    });

    test('a lot scan resolves to the lot itself, with its product and name',
        () async {
      MainMenuScanService.callKw = (payload) async {
        calls.add(payload);
        return [
          {
            'id': 5,
            'name': 'LOT-0001',
            'product_id': [11, 'Office Lamp'],
          },
        ];
      };

      final scope = await MainMenuScanService.lotScopeOfAction(
        MainMenuScanService.lotAction([5])['action'] as Map,
      );

      expect(scope, isNotNull);
      expect(scope!.lotId, 5);
      expect(scope.productId, 11);
      expect(scope.name, 'LOT-0001');
      expect(calls.single['args'], [
        [5],
        ['name', 'product_id'],
      ]);
    });

    test('Odoo 17 answers a lot with its stock lines, filtered by lot_id',
        () async {
      MainMenuScanService.callKw = (payload) async {
        calls.add(payload);
        return [
          {
            'id': 8,
            'name': 'LOT-0008',
            'product_id': [12, 'Desk'],
          },
        ];
      };

      final scope = await MainMenuScanService.lotScopeOfAction({
        'type': 'ir.actions.act_window',
        'res_model': 'stock.quant',
        'domain': [
          ['lot_id', '=', 8],
        ],
      });

      expect(scope!.lotId, 8);
      expect(scope.productId, 12);
      expect((calls.single['args'] as List).first, [8]);
    });

    test('a name shared by several lots scopes to the first one', () async {
      MainMenuScanService.callKw = (payload) async => [
            {
              'id': 5,
              'name': 'SHARED',
              'product_id': [11, 'Office Lamp'],
            },
            {
              'id': 6,
              'name': 'SHARED',
              'product_id': [12, 'Desk'],
            },
          ];

      final scope = await MainMenuScanService.lotScopeOfAction(
        MainMenuScanService.lotAction([5, 6])['action'] as Map,
      );

      expect(scope!.lotId, 5);
      expect(scope.productId, 11);
    });

    test('a lot that cannot be read has no scope', () async {
      MainMenuScanService.callKw = (_) async => throw Exception('offline');

      expect(
        await MainMenuScanService.lotScopeOfAction(
          MainMenuScanService.lotAction([5])['action'] as Map,
        ),
        isNull,
      );
      expect(
        await MainMenuScanService.lotScopeOfAction({
          'type': 'ir.actions.act_window',
          'res_model': 'stock.lot',
        }),
        isNull,
      );
    });

    test('a lot action with nothing to read has no product', () async {
      expect(
        await MainMenuScanService.productOfLotAction({
          'type': 'ir.actions.act_window',
          'res_model': 'stock.lot',
        }),
        isNull,
      );
    });

    test('a lot whose product cannot be read has no product', () async {
      MainMenuScanService.callKw = (_) async => throw Exception('offline');

      expect(
        await MainMenuScanService.productOfLotAction(
          MainMenuScanService.lotAction([5])['action'] as Map,
        ),
        isNull,
      );
    });

    test('a barcode that is a product opens the product, not a lot', () async {
      BarcodeScanResolver.callKw = (payload) async => payload['model'] ==
              'product.product'
          ? [
              {'id': 9, 'barcode': 'SHARED', 'tracking': 'lot', 'uom_id': 1},
            ]
          : <dynamic>[];
      respond = (payload) => payload['model'] == 'stock.lot'
          ? [
              {'id': 5, 'display_name': 'SHARED'},
            ]
          : <dynamic>[];

      final result = await MainMenuScanService.resolve('SHARED');

      expect(result, MainMenuScanService.productStockAction(9));
    });

    group('a package name', () {
      setUp(() {
        MainMenuScanService.groupOverride =
            (group) async => group == 'stock.group_tracking_lot';
      });

      tearDown(() {
        MainMenuScanService.groupOverride = null;
        OdooCompat.debugCurrent = null;
      });

      Object? Function(Map<String, dynamic>) packageNamed(String model) =>
          (payload) => payload['model'] == model ? [3] : <dynamic>[];

      test('opens that package on Odoo 18 (stock.quant.package)', () async {
        OdooCompat.debugCurrent = const OdooCompat(18, hasStockBarcode: false);
        respond = packageNamed('stock.quant.package');

        final result = await MainMenuScanService.resolve('PACK0007');

        expect(result, MainMenuScanService.packageAction('stock.quant.package', 3));
        final search =
            calls.lastWhere((call) => call['model'] == 'stock.quant.package');
        expect((search['args'] as List).first, [
          ['name', '=', 'PACK0007'],
        ]);
      });

      test('opens that package on Odoo 19 and 20 (stock.package)', () async {
        OdooCompat.debugCurrent = const OdooCompat(19, hasStockBarcode: false);
        respond = packageNamed('stock.package');

        final result = await MainMenuScanService.resolve('PACK0007');

        expect(result, MainMenuScanService.packageAction('stock.package', 3));
      });

      test('is not searched for when packages are not enabled', () async {
        OdooCompat.debugCurrent = const OdooCompat(18, hasStockBarcode: false);
        MainMenuScanService.groupOverride = (group) async => false;
        respond = packageNamed('stock.quant.package');

        final result = await MainMenuScanService.resolve('PACK0007');

        expect(result.containsKey('action'), isFalse);
        expect(result['warning'], contains('PACK0007'));
        expect(
          calls.where((call) => call['model'] == 'stock.quant.package'),
          isEmpty,
        );
      });

      test('comes after a lot of the same name, as in the controller', () async {
        OdooCompat.debugCurrent = const OdooCompat(18, hasStockBarcode: false);
        respond = (payload) {
          if (payload['model'] == 'stock.lot') {
            return [
              {'id': 5, 'display_name': 'SAME'},
            ];
          }
          return packageNamed('stock.quant.package')(payload);
        };

        final result = await MainMenuScanService.resolve('SAME');

        expect(result, MainMenuScanService.lotAction([5]));
      });

      test('an unknown name still warns', () async {
        OdooCompat.debugCurrent = const OdooCompat(18, hasStockBarcode: false);

        final result = await MainMenuScanService.resolve('NOPE-123');

        expect(result['warning'], contains('NOPE-123'));
      });
    });

    test('an unknown barcode warns, naming it', () async {
      final result = await MainMenuScanService.resolve('NOPE-123');

      expect(result.containsKey('action'), isFalse);
      expect(result['warning'], contains('NOPE-123'));
    });

    test('reads a record name from display_name', () async {
      respond = (_) => [
            {'id': 5, 'display_name': 'WH/OUT/00002'},
          ];

      expect(
        await MainMenuScanService.recordName('stock.picking', 5),
        'WH/OUT/00002',
      );
    });

    test('a name that cannot be read is null, not an error', () async {
      MainMenuScanService.callKw = (_) async => throw Exception('offline');

      expect(await MainMenuScanService.recordName('stock.picking', 5), isNull);
    });

    group('location walk', () {
      test('parent_path lists ancestors nearest first, without the location',
          () {
        expect(MainMenuScanService.ancestorsOf('1/7/22/'), [7, 1]);
      });

      test('a top-level location has no ancestors', () {
        expect(MainMenuScanService.ancestorsOf('22/'), isEmpty);
        expect(MainMenuScanService.ancestorsOf(false), isEmpty);
        expect(MainMenuScanService.ancestorsOf(null), isEmpty);
      });

      test('climbs while the parent is internal and stops at the first view',
          () {
        expect(
          MainMenuScanService.outermostInternal(
            22,
            [7, 1],
            {7: 'internal', 1: 'view'},
          ),
          7,
        );
      });

      test('stays put when the parent is not internal', () {
        expect(
          MainMenuScanService.outermostInternal(22, [7, 1], {7: 'view'}),
          22,
        );
      });

      test('climbs all the way when every ancestor is internal', () {
        expect(
          MainMenuScanService.outermostInternal(
            22,
            [7, 1],
            {7: 'internal', 1: 'internal'},
          ),
          1,
        );
      });
    });
  });
}
