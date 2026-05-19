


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



  test('updateInventoryQuantity sets error on failure', () async {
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

    expect(
          () async => await provider.updateInventoryQuantity(
        item: item,
        quantity: 5,
        companyId: 1,
      ),
      throwsException,
    );

    expect(provider.error, isNotNull);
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

  test('scanBarcode returns error if pickingId is 0', () async {
    final result = await provider.scanBarcode(
      barcode: '123',
      pickingId: 0,
      companyId: 1,
    );

    expect(result['success'], false);
    expect(result['reason'], 'invalid_mode');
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

  test('validatePicking calls service and refreshes data', () async {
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
    )).thenAnswer((_) async => []);

    when(() => mockService.isPackingEnabled())
        .thenAnswer((_) async => true);

    await provider.validatePicking(
      pickingId: 1,
      companyId: 1,
    );

    expect(provider.isLoading, false);
  });
  test('addToBuffer stores barcodes', () {
    provider.addToBuffer('ABC');
    expect(provider.receivedRFIDs.contains('ABC'), true);
    expect(provider.totalRFIDs.contains('ABC'), true);
  });
  test('blockUI and unblockUI works', () {
    provider.blockUI(3);

    expect(provider.isUIBlocked, true);

    provider.unblockUI();

    expect(provider.isUIBlocked, false);
  });
  test('clearRFIDCounts clears list', () {
    provider.addToBuffer('123');
    provider.clearRFIDCounts();
    expect(provider.receivedRFIDs.isEmpty, true);
  });


}