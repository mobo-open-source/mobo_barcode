import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// A draft transfer has its demand on the stock.move and no stock.move.line,
/// which is why Odoo's web form lists a product the app used to leave out.
void main() {
  Map<String, dynamic> move({
    int id = 7,
    dynamic product = const [11, '[FURN_8888] Office Lamp'],
    num demand = 50,
  }) =>
      {
        'id': id,
        'product_id': product,
        'product_uom_qty': demand,
        'product_uom': [1, 'Units'],
        'location_id': [4, 'Partners/Vendors'],
        'location_dest_id': [8, 'WH/Stock'],
        'picking_id': [5, 'WH/IN/00005'],
        'has_tracking': 'none',
      };

  group('InventoryItem.fromMove', () {
    test('shows the move as a product with its demand and nothing done', () {
      final item = InventoryItem.fromMove(move());

      expect(item.name, 'Office Lamp');
      expect(item.productCode, '[FURN_8888]');
      expect(item.productId, 11);
      expect(item.theoreticalQuantity, 50);
      expect(item.quantity, 0);
      expect(item.uom, 'Units');
      expect(item.pickingId, 5);
      expect(item.moveId, 7);
      expect(item.tracking, 'none');
      expect(item.isFulfilled, isFalse);
    });

    test('is flagged as a demand with no line to write to', () {
      final item = InventoryItem.fromMove(move());

      expect(item.moveLineId, isNull);
      expect(item.isDemandOnly, isTrue);
    });

    test('takes its location from the destination, as move lines do', () {
      final item = InventoryItem.fromMove(move());

      expect(item.locationId, 8);
      expect(item.locationName, 'WH/Stock');
    });

    test('its id cannot collide with a move line id', () {
      expect(InventoryItem.fromMove(move(id: 7)).id, -7);
    });

    test('an item with a line is not a demand', () {
      final item = InventoryItem.fromMove(move()).copyWith(moveLineId: 99);

      expect(item.isDemandOnly, isFalse);
    });
  });

  group('CountProvider', () {
    late CountProvider provider;
    late MockCountServices service;

    setUp(() {
      service = MockCountServices();
      provider = CountProvider(service);
      when(() => service.isPackingEnabled()).thenAnswer((_) async => false);
      when(() => service.fetchPickingDetails(pickingId: 5)).thenAnswer(
        (_) async => {
          'state': 'draft',
          'location_id': [4, 'Partners/Vendors'],
          'location_dest_id': [8, 'WH/Stock'],
        },
      );
    });

    test('lists a draft transfer\'s demand after its real lines', () async {
      when(() => service.fetchPickingMoveLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => []);
      when(() => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => [move()]);

      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.isEmpty, isFalse);
      expect(provider.items.single.name, 'Office Lamp');
      expect(provider.items.single.theoreticalQuantity, 50);
      expect(provider.error, isNull);
    });

    test('a failed demand read leaves the real lines on screen', () async {
      when(() => service.fetchPickingMoveLines(pickingId: 5, isBatch: false))
          .thenAnswer(
        (_) async => [
          {
            'id': 3,
            'product_id': [11, 'Office Lamp'],
            'quantity': 2,
            'picked': true,
            'location_dest_id': [8, 'WH/Stock'],
            'picking_id': [5, 'WH/IN/00005'],
          },
        ],
      );
      when(() => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false))
          .thenThrow(Exception('offline'));

      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.items, hasLength(1));
      expect(provider.items.single.moveLineId, 3);
      expect(provider.error, isNull);
    });

    test('the first quantity entered creates the line and keeps the demand',
        () async {
      when(() => service.fetchPickingMoveLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => []);
      when(() => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => [move()]);
      when(() => service.createMoveLineForMove(moveId: 7, qtyDone: 1))
          .thenAnswer((_) async => 99);
      await provider.fetchPickingItems(pickingId: 5);

      await provider.updatePickingQuantity(
        item: provider.items.single,
        quantity: 1,
        companyId: 1,
      );

      verify(() => service.createMoveLineForMove(moveId: 7, qtyDone: 1))
          .called(1);
      verifyNever(
        () => service.updateMoveLineQuantity(
          moveLineId: any(named: 'moveLineId'),
          quantity: any(named: 'quantity'),
          companyId: any(named: 'companyId'),
        ),
      );
      final row = provider.items.single;
      expect(row.moveLineId, 99);
      expect(row.isDemandOnly, isFalse);
      expect(row.quantity, 1);
      expect(row.theoreticalQuantity, 50);
    });

    test('later changes write to the line that now exists', () async {
      when(() => service.fetchPickingMoveLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => []);
      when(() => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => [move()]);
      when(() => service.createMoveLineForMove(moveId: 7, qtyDone: 1))
          .thenAnswer((_) async => 99);
      when(
        () => service.updateMoveLineQuantity(
          moveLineId: 99,
          quantity: 2,
          companyId: 1,
        ),
      ).thenAnswer((_) async => <String, dynamic>{});
      await provider.fetchPickingItems(pickingId: 5);
      await provider.updatePickingQuantity(
        item: provider.items.single,
        quantity: 1,
        companyId: 1,
      );

      await provider.updatePickingQuantity(
        item: provider.items.single,
        quantity: 2,
        companyId: 1,
      );

      verify(
        () => service.updateMoveLineQuantity(
          moveLineId: 99,
          quantity: 2,
          companyId: 1,
        ),
      ).called(1);
      verify(() => service.createMoveLineForMove(moveId: 7, qtyDone: 1))
          .called(1);
      expect(provider.items.single.quantity, 2);
    });

    test('the edit sheet creates the line the same way', () async {
      when(() => service.fetchPickingMoveLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => []);
      when(() => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false))
          .thenAnswer((_) async => [move()]);
      when(() => service.createMoveLineForMove(moveId: 7, qtyDone: 3))
          .thenAnswer((_) async => 99);
      await provider.fetchPickingItems(pickingId: 5);

      await provider.updateInventoryQuantity(
        item: provider.items.single,
        quantity: 3,
        companyId: 1,
      );

      verify(() => service.createMoveLineForMove(moveId: 7, qtyDone: 3))
          .called(1);
      expect(provider.items.single.moveLineId, 99);
    });
  });
}
