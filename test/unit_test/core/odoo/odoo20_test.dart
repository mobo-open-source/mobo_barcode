import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/odoo/odoo_version.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:mobo_barcode/features/scan/services/main_menu_scan_service.dart';

/// Odoo 20 support. Every expectation here was read out of the Odoo 19 and 20
/// sources (`stock`, `mrp`, `stock_barcode`); the RPC layer is a recorder, so
/// these run without a server.
void main() {
  group('version range', () {
    test('Odoo 20 is a supported release', () {
      expect(OdooVersion.maxSupported, 20);
      expect(const OdooCompat(20).isUntested, isFalse);
      expect(const OdooCompat(21).isUntested, isTrue);
    });

    test('a 20.0 server version string parses to 20', () {
      expect(OdooVersion.parseMajor('20.0'), 20);
      expect(OdooVersion.parseMajor('20.0+e'), 20);
      expect(OdooVersion.parseMajor('saas~20.1'), 20);
    });
  });

  group('OdooCompat for Odoo 20', () {
    test('units of measure were renamed to uom_id', () {
      expect(const OdooCompat(19).moveUomField, 'product_uom');
      expect(const OdooCompat(20).moveUomField, 'uom_id');
      expect(const OdooCompat(19).lineUomField, 'product_uom_id');
      expect(const OdooCompat(20).lineUomField, 'uom_id');
    });

    test('manual_consumption exists on 17 to 19 only; 20 follows picked', () {
      expect(const OdooCompat(16).hasManualConsumption, isFalse);
      expect(const OdooCompat(17).hasManualConsumption, isTrue);
      expect(const OdooCompat(19).hasManualConsumption, isTrue);
      expect(const OdooCompat(20).hasManualConsumption, isFalse);
      expect(const OdooCompat(19).consumptionFollowsPicked, isFalse);
      expect(const OdooCompat(20).consumptionFollowsPicked, isTrue);
    });

    test('returns, scrap and the zero-demand wizard changed in 20', () {
      expect(const OdooCompat(19).returnsOnPicking, isFalse);
      expect(const OdooCompat(20).returnsOnPicking, isTrue);
      expect(const OdooCompat(19).scrapIsMove, isFalse);
      expect(const OdooCompat(20).scrapIsMove, isTrue);
      expect(const OdooCompat(19).hasZeroDemandWizard, isFalse);
      expect(const OdooCompat(20).hasZeroDemandWizard, isTrue);
    });

    test('what 19 introduced is unchanged in 20', () {
      const compat = OdooCompat(20);
      expect(compat.packageModel, 'stock.package');
      expect(compat.packagingModel, 'product.uom');
      expect(compat.packagingCarriesQty, isFalse);
      expect(compat.uomFactorIsAbsolute, isTrue);
      expect(compat.hasTrackConfirmation, isFalse);
      expect(compat.hasMoveNameField, isFalse);
      expect(compat.hasScrapLocationFlag, isFalse);
      expect(compat.usesIsStorable, isTrue);
      expect(compat.moveLineQty, 'quantity');
      expect(compat.hasPicked, isTrue);
    });

    test('Enterprise 20 still carries the quant fields stock_barcode adds', () {
      expect(const OdooCompat(20).hasQuantBarcodeFields, isTrue);
      expect(
        const OdooCompat(20, hasStockBarcode: false).hasQuantBarcodeFields,
        isFalse,
      );
    });
  });

  group('reading rows from Odoo 20', () {
    test('a move line names its unit in uom_id', () {
      final item = InventoryItem.fromMoveLine({
        'id': 3,
        'product_id': [11, '[FURN_8888] Office Lamp'],
        'quantity': 5,
        'picked': true,
        'location_dest_id': [8, 'WH/Stock'],
        'uom_id': [1, 'Units'],
      });

      expect(item.uom, 'Units');
    });

    test('a move line on 19 still names it in product_uom_id', () {
      final item = InventoryItem.fromMoveLine({
        'id': 3,
        'product_id': [11, '[FURN_8888] Office Lamp'],
        'quantity': 5,
        'picked': true,
        'location_dest_id': [8, 'WH/Stock'],
        'product_uom_id': [1, 'Units'],
      });

      expect(item.uom, 'Units');
    });

    test('a saved quant names its unit in uom_id, as a nested record', () {
      final item = InventoryItem.fromOdoo({
        'id': 9,
        'product_id': {'id': 11, 'display_name': 'Office Lamp'},
        'location_id': {'id': 8, 'display_name': 'WH/Stock'},
        'inventory_quantity': 2,
        'quantity': 4,
        'uom_id': {'id': 1, 'display_name': 'Units'},
      });

      expect(item.uom, 'Units');
    });

    test('a demand row names its unit in uom_id', () {
      final item = InventoryItem.fromMove({
        'id': 7,
        'product_id': [11, '[FURN_8888] Office Lamp'],
        'product_uom_qty': 50,
        'uom_id': [1, 'Units'],
        'location_dest_id': [8, 'WH/Stock'],
        'picking_id': [5, 'WH/IN/00005'],
      });

      expect(item.uom, 'Units');
      expect(item.theoreticalQuantity, 50);
    });

    test('a row with no unit has none', () {
      final item = InventoryItem.fromMoveLine({
        'id': 3,
        'product_id': [11, 'Office Lamp'],
        'quantity': 1,
        'picked': false,
        'location_dest_id': [8, 'WH/Stock'],
      });

      expect(item.uom, isNull);
    });
  });

  group('Community barcode lookup on Odoo 20', () {
    late List<Map<String, dynamic>> calls;

    setUp(() {
      calls = [];
      BarcodeScanResolver.callKw = (payload) async {
        calls.add(payload);
        return <dynamic>[];
      };
    });

    tearDown(() {
      BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
    });

    test('searches the same models as 19', () async {
      await BarcodeScanResolver.fetchFromModels(
        'X',
        modelName: false,
        compat: const OdooCompat(20, hasStockBarcode: false),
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
    });
  });

  group('MainMenuScanService on Odoo 20', () {
    test('a batch transfer opens through the same client action', () {
      final action =
          MainMenuScanService.batchAction(12)['action'] as Map<String, dynamic>;

      expect(action['type'], 'ir.actions.client');
      expect(action['tag'], 'stock_barcode_client_action');
      expect(action['res_model'], 'stock.picking.batch');
      expect(action['context'], {'active_id': 12});
    });
  });

  group('return on Odoo 20 (no wizard)', () {
    late List<Map<String, dynamic>> calls;
    late Object? Function(Map<String, dynamic> payload) respond;

    setUp(() {
      calls = [];
      respond = (_) => true;
      CountInventoryService.callKw = (payload) async {
        calls.add(payload);
        final answer = respond(payload);
        if (answer is Exception) throw answer;
        return answer;
      };
    });

    tearDown(() {
      CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
    });

    List<String> methods() =>
        calls.map((call) => '${call['model']}.${call['method']}').toList();

    Object? returnsPicking(
      Map<String, dynamic> payload, {
      num demand = 4,
    }) {
      switch (payload['method']) {
        case 'action_return':
          return {'res_model': 'stock.picking', 'res_id': 77};
        case 'search_read':
          return [
            {'id': 1, 'product_uom_qty': demand},
          ];
      }
      return true;
    }

    test('creates the return, fills it, confirms and reserves it', () async {
      respond = returnsPicking;

      final id = await CountInventoryService().returnOnPicking(5);

      expect(id, 77);
      expect(methods(), [
        'stock.picking.action_return',
        'stock.picking.action_return_all',
        'stock.move.search_read',
        'stock.picking.action_confirm',
        'stock.picking.action_assign',
      ]);
      // The first call returns the done picking; the rest work on the new one.
      expect(calls[0]['args'], [
        [5],
      ]);
      for (final call in calls.where((c) => c['model'] == 'stock.picking').skip(1)) {
        expect(call['args'], [
          [77],
        ]);
      }
    });

    test('confirms without the zero-demand wizard getting in the way', () async {
      respond = returnsPicking;

      await CountInventoryService().returnOnPicking(5);

      final confirm =
          calls.firstWhere((call) => call['method'] == 'action_confirm');
      expect(confirm['kwargs']['context'], {'skip_zero_demand_check': true});
    });

    test('with nothing left to return, deletes the empty draft and says so',
        () async {
      respond = (payload) => returnsPicking(payload, demand: 0);

      await expectLater(
        CountInventoryService().returnOnPicking(5),
        throwsA(
          predicate(
            (e) => e.toString().contains('All products have been returned'),
          ),
        ),
      );

      expect(methods(), contains('stock.picking.unlink'));
      expect(methods(), isNot(contains('stock.picking.action_confirm')));
      final unlink = calls.firstWhere((call) => call['method'] == 'unlink');
      expect(unlink['args'], [
        [77],
      ]);
    });

    test('a failed cleanup does not hide the real answer', () async {
      respond = (payload) => payload['method'] == 'unlink'
          ? Exception('cannot delete')
          : returnsPicking(payload, demand: 0);

      await expectLater(
        CountInventoryService().returnOnPicking(5),
        throwsA(
          predicate(
            (e) => e.toString().contains('All products have been returned'),
          ),
        ),
      );
    });

    test('an answer without the new picking is an error, not a crash',
        () async {
      respond = (_) => true;

      await expectLater(
        CountInventoryService().returnOnPicking(5),
        throwsA(
          predicate((e) => e.toString().contains('The return was not created')),
        ),
      );
    });
  });

  group('scrap on Odoo 20 (a move, not a stock.scrap)', () {
    late List<Map<String, dynamic>> calls;
    late Object? Function(Map<String, dynamic> payload) respond;

    setUp(() {
      calls = [];
      respond = (payload) => payload['method'] == 'create' ? 31 : true;
      OperationsService.callKw = (payload) async {
        calls.add(payload);
        return respond(payload);
      };
    });

    tearDown(() {
      OperationsService.callKw = OdooSessionManager.callKwWithCompany;
    });

    test('creates a scrap move the way the Scrap form does, then scraps it',
        () async {
      final outcome = await OperationsService().scrapOnMove(
        productionId: 4,
        productId: 11,
        quantity: 3,
        sourceLocationId: 8,
        scrapLocationId: 15,
        lotIds: [21],
        companyId: 1,
        replenish: true,
      );

      expect(outcome['done'], isTrue);
      expect(calls.map((c) => '${c['model']}.${c['method']}'), [
        'stock.move.create',
        'stock.move.action_scrap',
      ]);

      final values = (calls[0]['args'] as List).first as Map;
      expect(values['is_scrap'], isTrue);
      expect(values['product_id'], 11);
      expect(values['quantity'], 3);
      expect(values['production_id'], 4);
      expect(values['company_id'], 1);
      expect(values['location_id'], 8);
      expect(values['location_dest_id'], 15);
      expect(values['lot_ids'], [
        [6, 0, [21]],
      ]);
      expect(values['should_replenish_scrapped'], isTrue);

      // The context `mrp.production.action_scrap` hands the Scrap form.
      final context = calls[0]['kwargs']['context'] as Map;
      expect(context['default_is_scrap'], isTrue);
      expect(context['default_production_id'], 4);
      expect(context['from_order'], isTrue);

      expect(calls[1]['args'], [
        [31],
      ]);
    });

    test('leaves out what was not chosen', () async {
      await OperationsService().scrapOnMove(
        productionId: 4,
        productId: 11,
        quantity: 1,
      );

      final values = (calls[0]['args'] as List).first as Map;
      expect(values.containsKey('lot_ids'), isFalse);
      expect(values.containsKey('location_id'), isFalse);
      expect(values.containsKey('location_dest_id'), isFalse);
      expect(values.containsKey('company_id'), isFalse);
    });

    test('with too little stock, hands back the wizard to answer', () async {
      respond = (payload) {
        if (payload['method'] == 'create') return 31;
        return {
          'res_model': 'stock.warn.insufficient.qty.scrap',
          'context': {'default_scrap_move_id': 31, 'default_quantity': 3},
        };
      };

      final outcome = await OperationsService().scrapOnMove(
        productionId: 4,
        productId: 11,
        quantity: 3,
      );

      expect(outcome['done'], isFalse);
      expect(outcome['moveId'], 31);
      expect(
        outcome['wizardContext'],
        {'default_scrap_move_id': 31, 'default_quantity': 3},
      );
    });

    test('an answer without a new move is an error', () async {
      respond = (_) => true;

      await expectLater(
        OperationsService().scrapOnMove(
          productionId: 4,
          productId: 11,
          quantity: 1,
        ),
        throwsA(predicate((e) => e.toString().contains('not created'))),
      );
    });

    test('"scrap anyway" builds the wizard from its context and finishes it',
        () async {
      respond = (payload) => payload['method'] == 'create' ? 55 : true;
      const wizardContext = {'default_scrap_move_id': 31};

      await OperationsService().finishInsufficientScrap(
        wizardContext: wizardContext,
        confirm: true,
      );

      expect(calls.map((c) => '${c['model']}.${c['method']}'), [
        'stock.warn.insufficient.qty.scrap.create',
        'stock.warn.insufficient.qty.scrap.action_done',
      ]);
      expect(calls[0]['kwargs']['context'], wizardContext);
      expect(calls[1]['args'], [
        [55],
      ]);
    });

    test('"cancel" discards the pending scrap move through the wizard',
        () async {
      respond = (payload) => payload['method'] == 'create' ? 55 : true;

      await OperationsService().finishInsufficientScrap(
        wizardContext: const {'default_scrap_move_id': 31},
        confirm: false,
      );

      expect(calls.last['method'], 'action_cancel');
      expect(calls.last['args'], [
        [55],
      ]);
    });
  });
}
