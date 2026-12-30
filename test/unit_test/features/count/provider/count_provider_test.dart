


import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/features/count/services/return_errors.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

void main() {
  late CountProvider provider;
  late MockCountServices mockService;

  setUp(() {
    mockService = MockCountServices();
    provider = CountProvider(mockService);
  });
  test('fetchItems success updates items', () async {

    when(() => mockService.fetchInventoryCounts(companyId: 1))
        .thenAnswer((_) async => [
      {
        'id': 1,
        'name': 'Product A',
        'barcode': '123'
      }
    ]);
    await provider.fetchItems(companyId: 1);
    expect(provider.items.isNotEmpty, true);
    expect(provider.isLoading, false);
    expect(provider.error, null);
  });

  test('fetchItems failure sets error', () async {
    when(() => mockService.fetchInventoryCounts(companyId: 1))
        .thenThrow(Exception('API error'));

    await provider.fetchItems(companyId: 1);

    expect(provider.error, isNotNull);
    expect(provider.isLoading, false);
  });



  test('updateInventoryQuantity updates local item', () async {
    final item = InventoryItem(
      id: 1,
      name: 'Test',
      barcode: '111',
      productId: 10,
      locationId: 5,
      quantity: 1,
      productCode: "ss",
      theoreticalQuantity: 2
    );

    provider.addItem(item);

    when(() => mockService.saveInventoryCount(
      productId: any(named: 'productId'),
      locationId: any(named: 'locationId'),
      quantity: any(named: 'quantity'),
      lotId: any(named: 'lotId'),
      quantId: any(named: 'quantId'),
      companyId: any(named: 'companyId'),
      inventoryDate: any(named: 'inventoryDate'),
    )).thenAnswer((_) async => {
      'id': 1,
      'product_id': [10, 'Test Product'],
      'location_id': [5, 'Stock'],
      'quantity': 5,
      'inventory_quantity': 5,
      'lot_id': false,
      'lot_name': '',
    });

    await provider.updateInventoryQuantity(
      item: item,
      quantity: 5,
      companyId: 1,
    );

    expect(provider.items.first.quantity, 5);
  });



  test('a failed updateInventoryQuantity is the caller\'s to report', () async {
    final item = InventoryItem(
      id: 1,
      name: 'Test',
      barcode: '111',
      productId: 10,
      locationId: 5,
      quantity: 1,
      theoreticalQuantity: 2,
      productCode: "sss",
    );

    provider.addItem(item);

    when(() => mockService.saveInventoryCount(
      productId: any(named: 'productId'),
      locationId: any(named: 'locationId'),
      quantity: any(named: 'quantity'),
      lotId: any(named: 'lotId'),
      quantId: any(named: 'quantId'),
      companyId: any(named: 'companyId'),
      inventoryDate: any(named: 'inventoryDate'),
    )).thenThrow(Exception('Update failed'));

    await expectLater(
      provider.updateInventoryQuantity(
        item: item,
        quantity: 5,
        companyId: 1,
      ),
      throwsException,
    );

    // Not on `error` as well: that would show a second message, worded as a
    // failed load.
    expect(provider.error, isNull);
  });

  test('loading state works correctly', () async {
    when(() => mockService.fetchInventoryCounts(companyId: 1))
        .thenAnswer((_) async => []);

    final future = provider.fetchItems(companyId: 1);

    expect(provider.isLoading, true);

    await future;

    expect(provider.isLoading, false);
  });
  test('addItem adds item to list', () {
    final item = InventoryItem(
      id: 1,
      name: 'Test',
      barcode: '111',
      productId: 1,
      locationId: 1,
      theoreticalQuantity: 2,
      quantity: 2,
      productCode: "sss",
    );
    provider.addItem(item);

    expect(provider.items.length, 1);
  });


  test('validateAll should call service for each item', () async {
    final item = InventoryItem(
      id: 1,
      name: 'Test',
      barcode: '111',
      productId: 10,
      locationId: 5,
      quantity: 1,
      theoreticalQuantity: 2,
      productCode: "ss"
    );
    provider.addItem(item);
    when(() => mockService.validateQuant(
      quantId: any(named: 'quantId'),
      companyId: any(named: 'companyId'),
    )).thenAnswer((_) async => {});

    when(() => mockService.fetchInventoryCounts(companyId: 1))
        .thenAnswer((_) async => []);

    await provider.validateAll(companyId: 1);

    expect(provider.isLoading, false);
  });



  test('scanBarcode invalid mode', () async {
    final result = await provider.scanBarcode(
      barcode: '123',
      pickingId: 0,
      companyId: 1,
    );
    expect(result['success'], false);
  });

  test('scanBarcode with pickingId 0 runs a count-mode scan and fails '
      'cleanly without a session', () async {
    // pickingId 0 is the Inventory Adjustment (count) screen. The scan is
    // resolved like Odoo's barcode Inventory mode; with no Odoo session in a
    // unit test the resolver finds nothing, so the scan reports an
    // unrecognised barcode instead of throwing.
    final result = await provider.scanBarcode(
      barcode: '123',
      pickingId: 0,
      companyId: 1,
    );

    expect(result['success'], false);
    expect(result['reason'], 'invalid');
  });

  test('fulfilledItemsCount and unfulfilledItemsCount', () {
    final item1 = InventoryItem(
      id: 1,
      name: 'Item1',
      barcode: '111',
      productId: 10,
      locationId: 5,
      quantity: 5,
      theoreticalQuantity: 5,
      productCode: "sss",
    );

    final item2 = InventoryItem(
      id: 2,
      name: 'Item2',
      barcode: '222',
      productId: 11,
      locationId: 5,
      quantity: 2,
      theoreticalQuantity: 5,
      productCode: "sss",
    );

    provider.addItem(item1);
    provider.addItem(item2);

    expect(provider.fulfilledItemsCount, 1);
    expect(provider.unfulfilledItemsCount, 1);
  });

  test('isEmpty returns true when list is empty', () {
    expect(provider.isEmpty, true);
  });

  test('isEmpty returns false when items exist', () {
    provider.addItem(
        InventoryItem(
      id: 1,
      name: 'Test',
      barcode: '111',
      productId: 10,
      locationId: 5,
      quantity: 1,
      theoreticalQuantity: 4,
      productCode: "ss"
    ));

    expect(provider.isEmpty, false);
  });

  test('validateQuantAndRefresh refreshes items', () async {
    when(() => mockService.validateQuant(
      quantId: any(named: 'quantId'),
      companyId: any(named: 'companyId'),
    )).thenAnswer((_) async => {});

    when(() => mockService.fetchInventoryCounts(companyId: 1))
        .thenAnswer((_) async => []);

    await provider.validateQuantAndRefresh(
      quantId: 1,
      companyId: 1,
    );

    expect(provider.isLoading, false);
    expect(provider.error, null);
  });

  test('validatePicking calls the service and does not reload the list', () async {
    when(() => mockService.validatePicking(
      pickingId: any(named: 'pickingId'),
      companyId: any(named: 'companyId'),
      skipBackorder: any(named: 'skipBackorder'),
      barcodeTrigger: any(named: 'barcodeTrigger'),
    )).thenAnswer((_) async {});

    when(() => mockService.fetchPickingDetails(
      pickingId: any(named: 'pickingId'),
    )).thenAnswer((_) async => {
      'location_id': [1],
      'location_dest_id': [2],
      'state': 'done'
    });

    when(() => mockService.fetchPickingMoveLines(
      pickingId: any(named: 'pickingId'),
      isBatch: any(named: 'isBatch'),
    )).thenAnswer((_) async => []);

    when(() => mockService.isPackingEnabled())
        .thenAnswer((_) async => true);

    await provider.validatePicking(
      pickingId: 1,
      companyId: 1,
    );

    expect(provider.isLoading, false);
    // The screen closes on success; reloading it would only blink.
    verifyNever(() => mockService.fetchPickingMoveLines(
      pickingId: any(named: 'pickingId'),
      isBatch: any(named: 'isBatch'),
    ));
  });

  group('command barcodes recognised on every Odoo version', () {
    // Odoo 16 and 17 print and recognise only the long form for every
    // command below except Validate and Pack (`O-BTN.validate`/`O-BTN.pack`,
    // which 18/19 alias to their short form). The short `OBTxxxx`/`OCDxxxx`
    // codes were only introduced as native JS commands in Odoo 18, and 18/19
    // never alias Cancel, Print or Scrap back to the long form — so a 16/17
    // server's own printed barcode sheet only works if the long literal is
    // recognised directly, verified against `barcode_model.js` and
    // `barcode_picking_model.js` on all four releases.

    test('O-CMD.cancel (16/17) cancels the picking exactly like OCDCANC',
        () async {
      when(() => mockService.cancelPicking(
            pickingId: any(named: 'pickingId'),
          )).thenAnswer((_) async => true);

      final result = await provider.scanBarcode(
        barcode: 'O-CMD.cancel',
        pickingId: 12,
        companyId: 1,
      );

      expect(result['success'], true);
      expect(result['reason'], 'Cancel');
      verify(() => mockService.cancelPicking(pickingId: 12)).called(1);
    });

    test(
        'O-BTN.print-slip (16/17) downloads the delivery slip, not the '
        'operations PDF', () async {
      when(() => mockService.downloadDeliveryPDF(any()))
          .thenAnswer((_) async => null);
      when(() => mockService.downloadPickingPDF(any()))
          .thenAnswer((_) async => null);

      await provider.scanBarcode(
        barcode: 'O-BTN.print-slip',
        pickingId: 3,
        companyId: 1,
      );

      verify(() => mockService.downloadDeliveryPDF(3)).called(1);
      verifyNever(() => mockService.downloadPickingPDF(any()));
    });

    test(
        'O-BTN.print-op (16/17) downloads the operations PDF, not the '
        'delivery slip', () async {
      when(() => mockService.downloadDeliveryPDF(any()))
          .thenAnswer((_) async => null);
      when(() => mockService.downloadPickingPDF(any()))
          .thenAnswer((_) async => null);

      await provider.scanBarcode(
        barcode: 'O-BTN.print-op',
        pickingId: 3,
        companyId: 1,
      );

      verify(() => mockService.downloadPickingPDF(3)).called(1);
      verifyNever(() => mockService.downloadDeliveryPDF(any()));
    });

    test('O-CMD.MAIN-MENU (16/17) behaves like OCDMENU', () async {
      final result = await provider.scanBarcode(
        barcode: 'O-CMD.MAIN-MENU',
        pickingId: 1,
        companyId: 1,
      );
      expect(result['success'], true);
      expect(result['reason'], 'main_menu');
    });

    test('O-BTN.scrap (16/17) behaves like OBTSCRA in manufacturing mode',
        () async {
      final result = await provider.scanBarcode(
        barcode: 'O-BTN.scrap',
        pickingId: 1,
        companyId: 1,
        isManufacture: true,
      );
      expect(result['success'], true);
      expect(result['reason'], 'scrap');
    });

    test('O-BTN.return / OBTRETU creates a return and switches to it',
        () async {
      when(() => mockService.returnOperation(any(),
          reason: any(named: 'reason'))).thenAnswer((_) async => 55);

      final result = await provider.scanBarcode(
        barcode: 'O-BTN.return',
        pickingId: 1,
        companyId: 1,
      );

      expect(result['success'], true);
      expect(result['reason'], 'return');
      expect(result['newPickingId'], 55);
      verify(() => mockService.returnOperation(1, reason: null)).called(1);
    });

    test('a refused Return says why in words, not as "Scan failed: …"',
        () async {
      when(() => mockService.returnOperation(any(),
              reason: any(named: 'reason')))
          .thenThrow(const ReturnException(ReturnMessages.notDone));

      final result = await provider.scanBarcode(
        barcode: 'O-BTN.return',
        pickingId: 1,
        companyId: 1,
      );

      expect(result['success'], false);
      expect(result['reason'], 'return');
      expect(result['message'], ReturnMessages.notDone);
    });

    test('Odoo\'s own refusal of a scanned Return is worded the same way',
        () async {
      when(() => mockService.returnOperation(any(),
          reason: any(named: 'reason'))).thenThrow(
        OdooException(
          '{code: 200, message: Odoo Server Error, data: {name: '
          'odoo.exceptions.UserError, debug: Traceback..., message: Please '
          'specify at least one non-zero quantity., arguments: [x], '
          'context: {}}}',
        ),
      );

      final result = await provider.scanBarcode(
        barcode: 'OBTRETU',
        pickingId: 1,
        companyId: 1,
      );

      expect(result['success'], false);
      expect(result['message'], ReturnMessages.nothingLeft);
    });

    test('Return is refused in manufacturing and batch modes', () async {
      final manufactureResult = await provider.scanBarcode(
        barcode: 'OBTRETU',
        pickingId: 1,
        companyId: 1,
        isManufacture: true,
      );
      expect(manufactureResult['success'], false);
      expect(manufactureResult['message'],
          'A manufacturing order cannot be returned.');

      final batchResult = await provider.scanBarcode(
        barcode: 'OBTRETU',
        pickingId: 1,
        companyId: 1,
        isBatch: true,
      );
      expect(batchResult['success'], false);
      expect(batchResult['message'], contains('batch transfer cannot be returned'));

      verifyNever(() =>
          mockService.returnOperation(any(), reason: any(named: 'reason')));
    });

    test('Odoo 20: OBTRETU:<id> returns with that return reason, as text',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      addTearDown(() => OdooCompat.debugCurrent = null);
      when(() => mockService.returnOperation(any(),
          reason: any(named: 'reason'))).thenAnswer((_) async => 55);

      final result = await provider.scanBarcode(
        barcode: 'OBTRETU:3',
        pickingId: 1,
        companyId: 1,
      );

      expect(result['success'], true);
      expect(result['newPickingId'], 55);
      // Text, not 3: Odoo's `_create_return` calls `.isdigit()` on it.
      verify(() => mockService.returnOperation(1, reason: '3')).called(1);
    });
  });

  group('batch transfers', () {
    test(
        'fetchPickingItems(isBatch: true) reads the batch header instead of '
        'a picking, and never resolves source/destination locations',
        () async {
      when(() => mockService.isPackingEnabled()).thenAnswer((_) async => true);
      when(() => mockService.fetchBatchDetails(
            batchId: any(named: 'batchId'),
          )).thenAnswer((_) async => {'id': 42, 'state': 'in_progress'});
      when(() => mockService.fetchPickingMoveLines(
            pickingId: any(named: 'pickingId'),
            isBatch: any(named: 'isBatch'),
          )).thenAnswer((_) async => []);

      await provider.fetchPickingItems(pickingId: 42, isBatch: true);

      verify(() => mockService.fetchBatchDetails(batchId: 42)).called(1);
      verifyNever(
        () => mockService.fetchPickingDetails(
          pickingId: any(named: 'pickingId'),
        ),
      );
      verify(() => mockService.fetchPickingMoveLines(
            pickingId: 42,
            isBatch: true,
          )).called(1);

      expect(provider.currentPickingState, 'in_progress');
      // A batch spans several pickings, so there is no single source/
      // destination pair — the auto-location heuristics must stay off.
      expect(provider.pickingLocationId, null);
      expect(provider.pickingLocationDestId, null);
    });

    test('validatePicking(isBatch: true) validates the batch, not a picking',
        () async {
      when(() => mockService.validateBatch(
            batchId: any(named: 'batchId'),
            companyId: any(named: 'companyId'),
            skipBackorder: any(named: 'skipBackorder'),
            barcodeTrigger: any(named: 'barcodeTrigger'),
          )).thenAnswer((_) async {});
      when(() => mockService.isPackingEnabled()).thenAnswer((_) async => true);
      when(() => mockService.fetchBatchDetails(
            batchId: any(named: 'batchId'),
          )).thenAnswer((_) async => {'id': 7, 'state': 'done'});
      when(() => mockService.fetchPickingMoveLines(
            pickingId: any(named: 'pickingId'),
            isBatch: any(named: 'isBatch'),
          )).thenAnswer((_) async => []);

      await provider.validatePicking(
        pickingId: 7,
        companyId: 1,
        isBatch: true,
      );

      verify(() => mockService.validateBatch(
            batchId: 7,
            companyId: 1,
            skipBackorder: any(named: 'skipBackorder'),
            barcodeTrigger: any(named: 'barcodeTrigger'),
          )).called(1);
      verifyNever(() => mockService.validatePicking(
            pickingId: any(named: 'pickingId'),
            companyId: any(named: 'companyId'),
            skipBackorder: any(named: 'skipBackorder'),
            barcodeTrigger: any(named: 'barcodeTrigger'),
          ));
    });

    test('OCDCANC cancels the batch, not the picking, when isBatch', () async {
      when(() => mockService.cancelPickingBatch(
            batchId: any(named: 'batchId'),
          )).thenAnswer((_) async => true);

      final result = await provider.scanBarcode(
        barcode: 'OCDCANC',
        pickingId: 99,
        companyId: 1,
        isBatch: true,
      );

      expect(result['success'], true);
      expect(result['reason'], 'Cancel');
      verify(() => mockService.cancelPickingBatch(batchId: 99)).called(1);
      verifyNever(
        () => mockService.cancelPicking(pickingId: any(named: 'pickingId')),
      );
      verifyNever(() => mockService.cancelPickingManufacture(
            pickingId: any(named: 'pickingId'),
          ));
    });

    test('Print and Put in Pack report unsupported for batch transfers',
        () async {
      final printSlip = await provider.scanBarcode(
        barcode: 'OBTPRSL',
        pickingId: 5,
        companyId: 1,
        isBatch: true,
      );
      expect(printSlip['success'], false);

      final printOp = await provider.scanBarcode(
        barcode: 'OBTPROP',
        pickingId: 5,
        companyId: 1,
        isBatch: true,
      );
      expect(printOp['success'], false);

      final putInPack = await provider.scanBarcode(
        barcode: 'OBTPACK',
        pickingId: 5,
        companyId: 1,
        isBatch: true,
      );
      expect(putInPack['success'], false);
    });
  });
  test('addToBuffer records the barcode and still runs it through a scan',
      () async {
    // pickingId 0 runs a count-mode scan; with no session the resolver
    // finds nothing and the scan fails cleanly, which still exercises the
    // buffer -> scan plumbing end to end.
    final result =
        await provider.addToBuffer('ABC', pickingId: 0, companyId: 1);

    expect(provider.receivedRFIDs.contains('ABC'), true);
    expect(provider.totalRFIDs.contains('ABC'), true);
    expect(result['success'], false);
    expect(result['reason'], 'invalid');
  });

  test('isUIBlocked reflects whether the scan queue is busy', () async {
    expect(provider.isUIBlocked, false);

    final future =
        provider.scanBarcode(barcode: 'X', pickingId: 0, companyId: 1);
    // The queue marks itself busy synchronously when a scan is enqueued, so
    // this is true immediately — before the scan has had a chance to finish.
    expect(provider.isUIBlocked, true);

    await future;
    expect(provider.isUIBlocked, false);
  });

  test('clearRFIDCounts clears list', () async {
    await provider.addToBuffer('123', pickingId: 0, companyId: 1);
    provider.clearRFIDCounts();
    expect(provider.receivedRFIDs.isEmpty, true);
  });

  test('scans queued back to back run one at a time, each returning its own '
      'result', () async {
    final results = await Future.wait([
      provider.scanBarcode(barcode: 'A', pickingId: 0, companyId: 1),
      provider.scanBarcode(barcode: 'B', pickingId: 0, companyId: 1),
      provider.scanBarcode(barcode: 'C', pickingId: 0, companyId: 1),
    ]);

    // All three run the same sessionless count-mode scan; the point is that
    // every caller gets back a result instead of one being lost or the calls
    // deadlocking each other.
    expect(results.length, 3);
    for (final result in results) {
      expect(result['reason'], 'invalid');
    }
    expect(provider.isUIBlocked, false);
  });
}