import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/shared/services/warehouse_services.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// Cases where the count screen said one thing and Odoo held another.
void main() {
  late CountProvider provider;
  late MockCountServices service;

  Map<String, dynamic> quant(int id) => {
    'id': id,
    'product_id': [id, 'Product $id'],
    'location_id': [8, 'WH/Stock'],
    'quantity': 5.0,
    'inventory_quantity': 4.0,
  };

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
  });

  tearDown(() {
    WarehouseService.callKw = OdooSessionManager.callKwWithCompany;
  });

  test('a count Odoo refused for a conflict is not reported as applied', () async {
    when(
      () => service.fetchInventoryCounts(companyId: 1),
    ).thenAnswer((_) async => [quant(1), quant(2)]);
    when(
      () => service.validateQuant(quantId: 1, companyId: 1),
    ).thenAnswer((_) async => true);
    when(
      () => service.validateQuant(quantId: 2, companyId: 1),
    ).thenAnswer((_) async => {'res_model': 'stock.inventory.conflict'});
    await provider.fetchItems(companyId: 1);

    await expectLater(
      provider.validateAll(companyId: 1),
      throwsA(predicate((e) => e.toString().contains('One count was not'))),
    );

    expect(provider.isLoading, isFalse);
    verify(() => service.fetchInventoryCounts(companyId: 1)).called(2);
  });

  group('a new count', () {
    void stub(Object? defaultLocation) {
      when(
        () => service.getOnchangeDefaults(locationId: null, companyId: 1),
      ).thenAnswer((_) async => {'location_id': defaultLocation});
      when(
        () => service.findQuantId(
          productId: 3,
          locationId: any(named: 'locationId'),
          companyId: 1,
          lotId: null,
          packageId: null,
          ownerId: null,
        ),
      ).thenAnswer((_) async => null);
      when(
        () => service.saveInventoryCount(
          productId: 3,
          locationId: any(named: 'locationId'),
          quantity: 1,
          lotId: null,
          quantId: null,
          companyId: 1,
          inventoryDate: any(named: 'inventoryDate'),
          packageId: null,
          ownerId: null,
        ),
      ).thenAnswer((_) async => {});
      when(
        () => service.fetchInventoryCounts(companyId: 1),
      ).thenAnswer((_) async => []);
    }

    int savedLocation() =>
        verify(
              () => service.saveInventoryCount(
                productId: 3,
                locationId: captureAny(named: 'locationId'),
                quantity: 1,
                lotId: null,
                quantId: null,
                companyId: 1,
                inventoryDate: any(named: 'inventoryDate'),
                packageId: null,
                ownerId: null,
              ),
            ).captured.single
            as int;

    test('without a location goes to the warehouse\'s own stock', () async {
      stub(false);
      WarehouseService.callKw = (_) async => [
        {
          'id': 2,
          'name': 'Second',
          'lot_stock_id': [31, 'WH2/Stock'],
        },
      ];

      await provider.addInventoryCount(productId: 3, quantity: 1, companyId: 1);

      expect(savedLocation(), 31);
    });

    test('is refused when there is no location to write to', () async {
      stub(false);
      WarehouseService.callKw = (_) async => <dynamic>[];

      await expectLater(
        provider.addInventoryCount(productId: 3, quantity: 1, companyId: 1),
        throwsA(predicate((e) => e.toString().contains('Choose a location'))),
      );
    });
  });

  group('a slow load', () {
    setUp(() {
      when(() => service.isPackingEnabled()).thenAnswer((_) async => false);
      when(
        () => service.fetchPickingDetails(pickingId: any(named: 'pickingId')),
      ).thenAnswer((_) async => {'state': 'assigned'});
      when(
        () => service.fetchMovesWithoutLines(
          pickingId: any(named: 'pickingId'),
          isBatch: false,
        ),
      ).thenAnswer((_) async => []);
    });

    Map<String, dynamic> moveLine(int id) => {
      'id': id,
      'product_id': [id, 'Product $id'],
      'location_id': [8, 'WH/Stock'],
      'quantity': 2.0,
      'picked': false,
    };

    test('does not replace the transfer opened after it', () async {
      final slow = Completer<List<Map<String, dynamic>>>();
      when(
        () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
      ).thenAnswer((_) => slow.future);
      when(
        () => service.fetchPickingMoveLines(pickingId: 6, isBatch: false),
      ).thenAnswer((_) async => [moveLine(60)]);

      final first = provider.fetchPickingItems(pickingId: 5, newVisit: true);
      await pumpEventQueue();
      await provider.fetchPickingItems(pickingId: 6, newVisit: true);
      slow.complete([moveLine(50)]);
      await first;

      expect(provider.items.map((i) => i.id), [60]);
    });

    test('that fails late does not put its error on the next one', () async {
      final slow = Completer<List<Map<String, dynamic>>>();
      when(
        () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
      ).thenAnswer((_) => slow.future);
      when(
        () => service.fetchPickingMoveLines(pickingId: 6, isBatch: false),
      ).thenAnswer((_) async => [moveLine(60)]);

      final first = provider.fetchPickingItems(pickingId: 5, newVisit: true);
      await pumpEventQueue();
      await provider.fetchPickingItems(pickingId: 6, newVisit: true);
      slow.completeError(Exception('offline'));
      await first;

      expect(provider.loadError, isNull);
      expect(provider.items.map((i) => i.id), [60]);
    });

    test('overtaken by a refresh keeps what the lines were asked for', () async {
      final slow = Completer<List<Map<String, dynamic>>>();
      var reads = 0;
      when(
        () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
      ).thenAnswer((_) => ++reads == 1 ? slow.future : _just(moveLine(50)));

      final first = provider.fetchPickingItems(pickingId: 5, newVisit: true);
      await pumpEventQueue();
      await provider.fetchPickingItems(pickingId: 5, silent: true);
      slow.complete([]);
      await first;

      expect(provider.items.single.theoreticalQuantity, 2);
      expect(provider.isLoading, isFalse);
    });
  });
}

Future<List<Map<String, dynamic>>> _just(Map<String, dynamic> row) async => [
  row,
];
