import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_access.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// The Scrap screen's server side on Odoo 16 to 20. Every expectation here was
/// read out of each release's `stock`, `mrp` and `stock_barcode` sources; the RPC
/// layer is a recorder, so these run without a server.
void main() {
  late List<Map<String, dynamic>> calls;
  late Object? Function(Map<String, dynamic> payload) respond;

  setUp(() {
    calls = [];
    respond = (_) => null;
    OperationsService.callKw = (payload) async {
      calls.add(payload);
      return respond(payload);
    };
    OperationsService.sessionUserId = () async => 2;
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    OperationsService.callKw = OdooSessionManager.callKwWithCompany;
    OperationsService.sessionUserId = () async {
      final session = await OdooSessionManager.getCurrentSession();
      return session?.userId;
    };
    OdooAccess.callKw = OdooSessionManager.callKwWithCompany;
  });

  String call(Map<String, dynamic> c) => '${c['model']}.${c['method']}';
  Iterable<Map<String, dynamic>> callsTo(String model, String method) =>
      calls.where((c) => c['model'] == model && c['method'] == method);

  group('the flags that tell the releases apart', () {
    test('the confirming button says Confirm on 17 and Scrap everywhere else', () {
      expect(const OdooCompat(16).scrapButtonLabel, 'Scrap');
      expect(const OdooCompat(17).scrapButtonLabel, 'Confirm');
      expect(const OdooCompat(18).scrapButtonLabel, 'Scrap');
      expect(const OdooCompat(19).scrapButtonLabel, 'Scrap');
      expect(const OdooCompat(20).scrapButtonLabel, 'Scrap');
    });

    test('from 18 the source location follows the order\'s state', () {
      expect(const OdooCompat(16).scrapSourceFollowsOrderState, isFalse);
      expect(const OdooCompat(17).scrapSourceFollowsOrderState, isFalse);
      expect(const OdooCompat(18).scrapSourceFollowsOrderState, isTrue);
      expect(const OdooCompat(19).scrapSourceFollowsOrderState, isTrue);
      expect(const OdooCompat(20).scrapSourceFollowsOrderState, isTrue);
    });

    test('only Odoo 20 takes several lots', () {
      expect(const OdooCompat(19).scrapTakesSeveralLots, isFalse);
      expect(const OdooCompat(20).scrapTakesSeveralLots, isTrue);
    });
  });

  group('where a scrap starts', () {
    Map<String, dynamic> order({String state = 'progress'}) => {
      'id': 5,
      'location_src_id': [8, 'WH/Stock'],
      'location_dest_id': [9, 'WH/Finished'],
      'company_id': [1, 'My Company'],
      'state': state,
    };

    void server({
      required String state,
      int pendingRaw = 0,
      Map<String, dynamic>? companyScrap,
    }) {
      respond = (c) {
        switch (call(c)) {
          case 'mrp.production.read':
            return [order(state: state)];
          case 'stock.move.search_count':
            return pendingRaw;
          case 'stock.location.search_read':
            return [
              {'id': 14, 'name': 'Scrap', 'complete_name': 'Virtual/Scrap'},
            ];
          case 'res.company.read':
            return [
              {'id': 1, 'scrap_location_id': companyScrap?['id'] ?? false},
            ];
          case 'stock.location.read':
            return [companyScrap];
        }
        return null;
      };
    }

    for (final version in [16, 17]) {
      group('Odoo $version works it out from the order\'s moves', () {
        test('raw materials still to consume: from its source location',
            () async {
          OdooCompat.debugCurrent = OdooCompat(version);
          server(state: 'progress', pendingRaw: 2);

          final defaults = await OperationsService().fetchScrapDefaultLocations(5);

          expect((defaults['source'] as Map)['id'], 8);
          expect(callsTo('stock.move', 'search_count'), hasLength(1));
        });

        test('nothing left to consume: from its destination', () async {
          OdooCompat.debugCurrent = OdooCompat(version);
          server(state: 'to_close', pendingRaw: 0);

          final defaults = await OperationsService().fetchScrapDefaultLocations(5);

          expect((defaults['source'] as Map)['id'], 9,
              reason: 'to_close, with every component consumed');
        });
      });
    }

    for (final version in [18, 19, 20]) {
      group('Odoo $version works it out from the order\'s state', () {
        test('not done: from its source location — even with nothing left to consume',
            () async {
          OdooCompat.debugCurrent = OdooCompat(version);
          server(state: 'to_close', pendingRaw: 0, companyScrap: {
            'id': 14,
            'name': 'Scrap',
            'complete_name': 'Virtual/Scrap',
          });

          final defaults = await OperationsService().fetchScrapDefaultLocations(5);

          expect((defaults['source'] as Map)['id'], 8,
              reason: '16/17 would say its destination here');
          expect(callsTo('stock.move', 'search_count'), isEmpty,
              reason: 'the moves are not asked about');
        });

        test('done: from its destination', () async {
          OdooCompat.debugCurrent = OdooCompat(version);
          server(state: 'done', pendingRaw: 5, companyScrap: {
            'id': 14,
            'name': 'Scrap',
            'complete_name': 'Virtual/Scrap',
          });

          final defaults = await OperationsService().fetchScrapDefaultLocations(5);

          expect((defaults['source'] as Map)['id'], 9);
        });
      });
    }

    test('the order\'s own company is carried, to scope everything else', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      server(state: 'progress');

      final defaults = await OperationsService().fetchScrapDefaultLocations(5);

      expect(defaults['companyId'], 1);
    });

    test('the destination is the company\'s scrap location, as each release names it',
        () async {
      for (final (version, leaf) in [
        (16, ['scrap_location', '=', true]),
        (17, ['scrap_location', '=', true]),
        (18, ['scrap_location', '=', true]),
        (19, ['usage', '=', 'inventory']),
      ]) {
        calls.clear();
        OdooCompat.debugCurrent = OdooCompat(version);
        server(state: 'progress', pendingRaw: 1);

        final defaults = await OperationsService().fetchScrapDefaultLocations(5);

        final search = callsTo('stock.location', 'search_read').first;
        expect((search['args'] as List).first, contains(equals(leaf)),
            reason: 'Odoo $version');
        expect((defaults['destination'] as Map)['id'], 14);
      }
    });

    test('Odoo 20: the company\'s own scrap location', () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      server(state: 'progress', companyScrap: {
        'id': 31,
        'name': 'Scrap',
        'complete_name': 'Virtual/Scrapped',
      });

      final defaults = await OperationsService().fetchScrapDefaultLocations(5);

      expect((defaults['destination'] as Map)['id'], 31);
    });
  });

  group('what can be scrapped', () {
    test('only the products of the order are offered', () async {
      respond = (_) => [
        {'id': 3, 'display_name': '[A] Bolt', 'tracking': 'none', 'uom_id': [1, 'Units']},
      ];

      final rows = await OperationsService().fetchMOComponents('', [3, 4]);

      expect(rows.single['id'], 3);
      final domain = (calls.single['args'] as List).first as List;
      expect(domain.first, ['id', 'in', [3, 4]]);
    });

    test('a search matches the name, the reference and the barcode', () async {
      respond = (_) => [];

      await OperationsService().fetchMOComponents('bol', [3]);

      final domain = (calls.single['args'] as List).first as List;
      expect(domain, containsAll([
        '|',
        equals(['name', 'ilike', 'bol']),
        equals(['default_code', 'ilike', 'bol']),
        equals(['barcode', 'ilike', 'bol']),
      ]));
    });

    test('the rows carry the tracking and the unit the form needs next', () async {
      respond = (_) => [];

      await OperationsService().fetchMOComponents('', [3]);

      final fields = (calls.single['kwargs'] as Map)['fields'] as List;
      expect(fields, containsAll(['tracking', 'uom_id', 'display_name']));
    });

    test('no products to offer is nothing, as Odoo\'s [id in []] is', () async {
      final rows = await OperationsService().fetchMOComponents('', []);

      expect(rows, isEmpty);
      expect(calls, isEmpty, reason: 'no question asked');
    });

    test('lots are those of the product, and of the order\'s company', () async {
      respond = (_) => [];

      await OperationsService().fetchLots('LOT', 3, companyId: 1);

      final domain = (calls.single['args'] as List).first as List;
      expect(domain, [
        ['product_id', '=', 3],
        ['company_id', 'in', [1, false]],
        ['name', 'ilike', 'LOT'],
      ]);
    });

    test('locations are searched by their full name', () async {
      respond = (_) => [];

      await OperationsService().fetchLocations('stock', companyId: 1);

      final domain = (calls.single['args'] as List).first as List;
      expect(domain, contains(equals(['complete_name', 'ilike', 'stock'])));
    });
  });

  group('a scanned code, as stock.scrap.on_barcode_scanned reads it', () {
    test('a product\'s barcode names the product', () async {
      respond = (c) => [
        {'id': 3, 'display_name': 'Bolt', 'tracking': 'none'},
      ];

      final result = await OperationsService().resolveScrapScan('4711', [3, 4]);

      expect(result['kind'], 'product');
      expect((result['product'] as Map)['id'], 3);
    });

    test('a product of another order is not one to scrap here', () async {
      respond = (c) => [
        {'id': 99, 'display_name': 'Other', 'tracking': 'none'},
      ];

      final result = await OperationsService().resolveScrapScan('4711', [3, 4]);

      expect(result['kind'], 'notAllowed');
    });

    test('otherwise a lot or serial number names its product too', () async {
      respond = (c) {
        switch (call(c)) {
          case 'product.product.search_read':
            final domain = (c['args'] as List).first as List;
            return domain.first[0] == 'barcode'
                ? <dynamic>[]
                : [
                    {'id': 3, 'display_name': 'Bolt', 'tracking': 'serial'},
                  ];
          case 'stock.lot.search_read':
            return [
              {'id': 21, 'name': 'SN-1', 'product_id': [3, 'Bolt']},
            ];
        }
        return null;
      };

      final result = await OperationsService().resolveScrapScan('SN-1', [3]);

      expect(result['kind'], 'lot');
      expect((result['lot'] as Map)['id'], 21);
      expect((result['product'] as Map)['id'], 3);
    });

    test('a lot of a product that is not part of the order is refused', () async {
      respond = (c) {
        if (call(c) == 'product.product.search_read') return <dynamic>[];
        return [
          {'id': 21, 'name': 'SN-1', 'product_id': [77, 'Elsewhere']},
        ];
      };

      final result = await OperationsService().resolveScrapScan('SN-1', [3]);

      expect(result['kind'], 'notAllowed');
    });

    test('neither a product nor a lot is unknown', () async {
      respond = (_) => <dynamic>[];

      final result = await OperationsService().resolveScrapScan('???', [3]);

      expect(result['kind'], 'unknown');
    });

    test('an empty scan asks nothing', () async {
      final result = await OperationsService().resolveScrapScan('  ', [3]);

      expect(result['kind'], 'unknown');
      expect(calls, isEmpty);
    });
  });

  group('scrapping up to Odoo 19: a stock.scrap, created and validated', () {
    setUp(() {
      respond = (c) => call(c) == 'stock.scrap.create' ? 31 : true;
    });

    Future<Map<String, dynamic>> scrap({
      List<int> lotIds = const [],
      bool replenish = false,
      int? source = 8,
      int? destination = 14,
    }) => OperationsService().scrapProduction(
      productionId: 5,
      productId: 3,
      quantity: 2.5,
      sourceLocationId: source,
      scrapLocationId: destination,
      lotIds: lotIds,
      companyId: 1,
      replenish: replenish,
    );

    for (final version in [16, 17, 18, 19]) {
      test('Odoo $version creates the scrap with what the form holds, then validates it',
          () async {
        OdooCompat.debugCurrent = OdooCompat(version);

        final outcome = await scrap(lotIds: [21], replenish: true);

        expect(outcome['done'], isTrue);
        expect(calls.map(call), ['stock.scrap.create', 'stock.scrap.action_validate']);
        final values = ((calls.first['args'] as List).first as Map);
        expect(values['product_id'], 3);
        expect(values['scrap_qty'], 2.5, reason: 'not rounded to a whole unit');
        expect(values['production_id'], 5);
        expect(values['company_id'], 1, reason: 'the order\'s, not the switcher\'s');
        expect(values['location_id'], 8);
        expect(values['scrap_location_id'], 14);
        expect(values['lot_id'], 21);
        expect(calls.last['args'], [
          [31],
        ]);
      });
    }

    test('Replenish Quantities exists from 17, not on 16', () async {
      OdooCompat.debugCurrent = const OdooCompat(16);
      await scrap(replenish: true);
      expect(((calls.first['args'] as List).first as Map).containsKey('should_replenish'), isFalse);

      calls.clear();
      OdooCompat.debugCurrent = const OdooCompat(17);
      await scrap(replenish: true);
      expect(((calls.first['args'] as List).first as Map)['should_replenish'], isTrue);
    });

    test('what the form leaves unset is left to Odoo\'s own defaults', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);

      await scrap(source: null, destination: null);

      final values = ((calls.first['args'] as List).first as Map);
      expect(values.containsKey('location_id'), isFalse);
      expect(values.containsKey('scrap_location_id'), isFalse);
      expect(values.containsKey('lot_id'), isFalse);
    });

    test('less in stock than scrapped: the wizard\'s context, and the scrap kept pending',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(19);
      respond = (c) {
        if (call(c) == 'stock.scrap.create') return 31;
        return {
          'res_model': 'stock.warn.insufficient.qty.scrap',
          'type': 'ir.actions.act_window',
          'context': {'default_scrap_id': 31, 'default_quantity': 2.5},
        };
      };

      final outcome = await scrap();

      expect(outcome['done'], isFalse);
      expect(outcome['wizardContext'], {'default_scrap_id': 31, 'default_quantity': 2.5});
    });

    test('a scrap that was not created is an error, not a crash', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      respond = (_) => false;

      await expectLater(
        scrap(),
        throwsA(predicate((e) => e.toString().contains('not created'))),
      );
    });

    test('a refusal from Odoo is passed on', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      respond = (c) => switch (call(c)) {
        'stock.scrap.create' => 31,
        'stock.scrap.action_validate' => throw OdooException(
          'You can only enter positive quantities.',
        ),
        _ => true,
      };

      await expectLater(
        scrap(),
        throwsA(predicate((e) => e.toString().contains('positive quantities'))),
      );
      // The draft made for it goes too, or trying again leaves another one.
      expect(callsTo('stock.scrap', 'unlink'), hasLength(1));
    });

    test('a scrap whose answer was lost, but went through, is done', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      respond = (c) => switch (call(c)) {
        'stock.scrap.create' => 31,
        'stock.scrap.action_validate' => throw Exception('connection reset'),
        'stock.scrap.read' => [
          {'id': 31, 'state': 'done'},
        ],
        _ => true,
      };

      expect((await scrap())['done'], isTrue);
      expect(callsTo('stock.scrap', 'unlink'), isEmpty);
    });

    test('when Odoo cannot be asked, the operator is told to look', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      respond = (c) => call(c) == 'stock.scrap.create'
          ? 31
          : throw Exception('connection reset');

      await expectLater(
        scrap(),
        throwsA(predicate((e) => e.toString().contains('check the scrap'))),
      );
    });
  });

  group('scrapping on Odoo 20: a move', () {
    test('goes the way the move form does, with the lots of its many2many',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      respond = (c) => call(c) == 'stock.move.create' ? 31 : true;

      final outcome = await OperationsService().scrapProduction(
        productionId: 5,
        productId: 3,
        quantity: 2,
        sourceLocationId: 8,
        scrapLocationId: 14,
        lotIds: [21, 22],
        companyId: 1,
        replenish: true,
      );

      expect(outcome['done'], isTrue);
      expect(calls.map(call), ['stock.move.create', 'stock.move.action_scrap']);
      final values = ((calls.first['args'] as List).first as Map);
      expect(values['is_scrap'], isTrue);
      expect(values['lot_ids'], [
        [6, 0, [21, 22]],
      ]);
      expect(values['should_replenish_scrapped'], isTrue);
    });
  });

  group('the Insufficient Quantity wizard', () {
    for (final version in [16, 17, 18, 19, 20]) {
      test('Odoo $version: Continue builds the wizard from the context and runs action_done',
          () async {
        OdooCompat.debugCurrent = OdooCompat(version);
        respond = (c) => call(c).endsWith('.create') ? 77 : true;
        final context = {'default_scrap_id': 31, 'default_quantity': 2.0};

        await OperationsService().finishInsufficientScrap(
          wizardContext: context,
          confirm: true,
        );

        expect(calls.map(call), [
          'stock.warn.insufficient.qty.scrap.create',
          'stock.warn.insufficient.qty.scrap.action_done',
        ]);
        expect(calls.first['kwargs'], {'context': context},
            reason: 'the defaults — the scrap — come from the context');
        expect(calls.last['args'], [
          [77],
        ]);
      });

      test('Odoo $version: Cancel runs action_cancel, which deletes the scrap made for the check',
          () async {
        OdooCompat.debugCurrent = OdooCompat(version);
        respond = (c) => call(c).endsWith('.create') ? 77 : true;

        await OperationsService().finishInsufficientScrap(
          wizardContext: const {'default_scrap_id': 31},
          confirm: false,
        );

        expect(calls.last['method'], 'action_cancel');
      });
    }

    test('never asks for an action_confirm, which no release has', () async {
      for (final version in [16, 17, 18, 19, 20]) {
        calls.clear();
        OdooCompat.debugCurrent = OdooCompat(version);
        respond = (c) => call(c).endsWith('.create') ? 1 : true;
        await OperationsService().finishInsufficientScrap(
          wizardContext: const {},
          confirm: true,
        );
        expect(calls.map((c) => c['method']), isNot(contains('action_confirm')));
      }
    });
  });

  group('which blocks of the form Odoo shows', () {
    void groups(Map<String, bool?> membership) {
      OdooAccess.callKw = (payload) async {
        final args = payload['args'] as List;
        final group = args.last as String;
        final answer = membership[group];
        if (answer == null) throw Exception('no answer');
        return answer;
      };
    }

    setUp(() => OdooCompat.debugCurrent = const OdooCompat(18));

    test('the lot field is for Lots & Serial Numbers', () async {
      groups({'stock.group_production_lot': false});
      expect(await OperationsService().hasLotAccess(), isFalse);

      groups({'stock.group_production_lot': true});
      expect(await OperationsService().hasLotAccess(), isTrue);
    });

    test('the unit is for Units of Measure', () async {
      groups({'uom.group_uom': true});
      expect(await OperationsService().hasUomAccess(), isTrue);

      groups({'uom.group_uom': false});
      expect(await OperationsService().hasUomAccess(), isFalse);
    });

    test('the locations are for Storage Locations', () async {
      groups({'stock.group_stock_multi_locations': false});
      expect(await OperationsService().hasMultiLocationAccess(), isFalse);
    });

    test('a server that does not answer: the lot and the locations stay, the unit goes',
        () async {
      groups({});

      expect(await OperationsService().hasLotAccess(), isTrue,
          reason: 'a tracked product cannot be scrapped without it');
      expect(await OperationsService().hasMultiLocationAccess(), isTrue);
      expect(await OperationsService().hasUomAccess(), isFalse,
          reason: 'only a label');
    });

    test('no session: the same', () async {
      OperationsService.sessionUserId = () async => null;

      expect(await OperationsService().hasLotAccess(), isTrue);
      expect(await OperationsService().hasUomAccess(), isFalse);
    });
  });
}
