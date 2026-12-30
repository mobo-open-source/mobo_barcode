import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/count/services/demand_memory.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// Deleting a product line, as Odoo's barcode screen allows it: a line the
/// operator added, with nothing reserved for it — the trash button of a line and
/// the Delete of its form — and, on an inventory count, taking a line out of it.
void main() {
  group('which lines Odoo lets be deleted', () {
    InventoryItem line(int id, double quantity, {double? theoretical, int? moveId}) =>
        InventoryItem(
          id: id,
          productId: 11,
          locationId: 4,
          name: 'Chair',
          productCode: '',
          quantity: quantity,
          theoreticalQuantity: theoretical ?? quantity,
          moveLineId: id,
          moveId: moveId,
        );

    test('a line that was reserved is a demand, and stays (first opening)', () {
      final memory = DemandMemory();

      memory.line(line(1, 5), moveId: 9, isOdoo16Line: false, reloading: false);

      expect(memory.isDeletable(1), isFalse);
    });

    test('a line reserved for nothing can go', () {
      final memory = DemandMemory();

      memory.line(line(1, 0, theoretical: 0), moveId: 9, isOdoo16Line: false, reloading: false);

      expect(memory.isDeletable(1), isTrue);
    });

    test('a line the operator adds during the visit can go', () {
      final memory = DemandMemory();
      memory.line(line(1, 5), moveId: 9, isOdoo16Line: false, reloading: false);

      // After a reload there is a line that was not there at the first opening.
      memory.line(line(2, 3), moveId: 9, isOdoo16Line: false, reloading: true);

      expect(memory.isDeletable(2), isTrue);
      expect(memory.isDeletable(1), isFalse, reason: 'the reserved one still stays');
    });

    test('a line made for a demand-only move carries the demand, and can still go', () {
      final memory = DemandMemory();
      memory.rememberDemands([
        InventoryItem(
          id: -9,
          productId: 11,
          locationId: 4,
          name: 'Chair',
          productCode: '',
          quantity: 0,
          theoreticalQuantity: 6,
          moveId: 9,
        ),
      ]);

      final shown = memory.line(
        line(2, 2),
        moveId: 9,
        isOdoo16Line: false,
        reloading: true,
      );

      expect(shown.theoreticalQuantity, 6, reason: 'it shows the demand');
      expect(memory.isDeletable(2), isTrue, reason: 'but nothing was reserved for it');
    });

    test('a reserved line stays reserved when it is read again', () {
      final memory = DemandMemory();
      memory.line(line(1, 5), moveId: 9, isOdoo16Line: false, reloading: false);

      memory.line(line(1, 2, theoretical: 2), moveId: 9, isOdoo16Line: false, reloading: true);

      expect(memory.isDeletable(1), isFalse);
    });

    test('Odoo 16 keeps the reservation on the line: none, and it can go', () {
      final memory = DemandMemory();

      memory.line(line(1, 0, theoretical: 0), moveId: 9, isOdoo16Line: true, reloading: false);
      memory.line(line(2, 3, theoretical: 3), moveId: 9, isOdoo16Line: true, reloading: false);

      expect(memory.isDeletable(1), isTrue);
      expect(memory.isDeletable(2), isFalse);
    });

    test('a new visit forgets it all', () {
      final memory = DemandMemory();
      memory.line(line(1, 0, theoretical: 0), moveId: 9, isOdoo16Line: false, reloading: false);

      memory.clear();

      expect(memory.isDeletable(1), isFalse);
    });
  });

  group('the provider', () {
    late CountProvider provider;
    late MockCountServices service;

    Map<String, dynamic> line(int id, String name, double quantity) => {
      'id': id,
      'product_id': [id, name],
      'quantity': quantity,
      'picked': true,
      'move_id': [id, 'move'],
    };

    void stubTransfer(List<Map<String, dynamic>> Function() lines) {
      when(() => service.isPackingEnabled()).thenAnswer((_) async => false);
      when(() => service.fetchPickingDetails(pickingId: 7)).thenAnswer(
        (_) async => {
          'state': 'assigned',
          'location_id': [4, 'WH/Stock'],
          'location_dest_id': [9, 'Customers'],
        },
      );
      when(
        () => service.fetchPickingMoveLines(
          pickingId: 7,
          isBatch: any(named: 'isBatch'),
        ),
      ).thenAnswer((_) async => lines());
      when(
        () => service.fetchMovesWithoutLines(
          pickingId: 7,
          isBatch: any(named: 'isBatch'),
        ),
      ).thenAnswer((_) async => []);
      when(
        () => service.deleteMoveLine(
          any(),
          moveId: any(named: 'moveId'),
          dropEmptyMove: any(named: 'dropEmptyMove'),
        ),
      ).thenAnswer((_) async {});
    }

    setUp(() {
      service = MockCountServices();
      provider = CountProvider(service);
      OdooCompat.debugCurrent = const OdooCompat(18);
    });

    tearDown(() => OdooCompat.debugCurrent = null);

    test('a line reserved for the transfer cannot be deleted', () async {
      stubTransfer(() => [line(1, 'Chair', 5)]);
      await provider.fetchPickingItems(pickingId: 7, newVisit: true);

      expect(provider.canDeleteItem(provider.items.single), isFalse);
      await expectLater(
        provider.deleteItem(item: provider.items.single, companyId: 1),
        throwsA(isA<StateError>()),
      );
      verifyNever(
        () => service.deleteMoveLine(
          any(),
          moveId: any(named: 'moveId'),
          dropEmptyMove: any(named: 'dropEmptyMove'),
        ),
      );
    });

    test('a line added during the visit can: it goes at once, then the list is read again',
        () async {
      var lines = [line(1, 'Chair', 5)];
      stubTransfer(() => lines);
      await provider.fetchPickingItems(pickingId: 7, newVisit: true);

      // The operator adds a product; the list is read again.
      lines = [line(1, 'Chair', 5), line(2, 'Desk', 1)];
      await provider.fetchPickingItems(pickingId: 7, silent: true);
      final added = provider.items.firstWhere((i) => i.moveLineId == 2);
      expect(provider.canDeleteItem(added), isTrue);

      lines = [line(1, 'Chair', 5)];
      final seen = <List<int>>[];
      provider.addListener(() => seen.add([for (final i in provider.items) i.id]));

      await provider.deleteItem(item: added, companyId: 1);

      verify(
        () => service.deleteMoveLine(2, moveId: 2, dropEmptyMove: false),
      ).called(1);
      expect(provider.items.map((i) => i.id), [1]);
      expect(seen.first, [1], reason: 'gone from the screen at once');
      expect(seen.every((ids) => ids.contains(1)), isTrue,
          reason: 'the list is never emptied meanwhile');
      expect(provider.isLoading, isFalse, reason: 'no loading shimmer');
    });

    test('a row that is only a demand has nothing to delete', () async {
      stubTransfer(() => []);
      when(
        () => service.fetchMovesWithoutLines(
          pickingId: 7,
          isBatch: any(named: 'isBatch'),
        ),
      ).thenAnswer(
        (_) async => [
          {
            'id': 30,
            'product_id': [11, 'Chair'],
            'product_uom_qty': 4,
          },
        ],
      );
      await provider.fetchPickingItems(pickingId: 7, newVisit: true);

      expect(provider.items.single.isDemandOnly, isTrue);
      expect(provider.canDeleteItem(provider.items.single), isFalse);
    });

    test('Odoo refusing is passed on, and the line stays', () async {
      var lines = [line(1, 'Chair', 5)];
      stubTransfer(() => lines);
      await provider.fetchPickingItems(pickingId: 7, newVisit: true);
      lines = [line(1, 'Chair', 5), line(2, 'Desk', 1)];
      await provider.fetchPickingItems(pickingId: 7, silent: true);
      final added = provider.items.firstWhere((i) => i.moveLineId == 2);
      when(
        () => service.deleteMoveLine(
          any(),
          moveId: any(named: 'moveId'),
          dropEmptyMove: any(named: 'dropEmptyMove'),
        ),
      ).thenThrow(Exception('You can not delete product moves if the picking is done.'));

      await expectLater(
        provider.deleteItem(item: added, companyId: 1),
        throwsException,
      );

      expect(provider.items.map((i) => i.moveLineId), containsAll([1, 2]));
      expect(provider.error, contains('picking is done'));
    });

    group('an inventory count', () {
      test('any counted line can be taken out of it', () async {
        when(() => service.fetchInventoryCounts(companyId: 1)).thenAnswer(
          (_) async => [
            {'id': 5, 'name': 'Chair', 'product_id': [11, 'Chair'], 'location_id': [4, 'WH'], 'inventory_quantity': 2, 'quantity': 3},
          ],
        );
        when(() => service.clearInventoryCount(any())).thenAnswer((_) async {});
        await provider.fetchItems(companyId: 1);
        final item = provider.items.single;

        expect(provider.canDeleteItem(item), isTrue);
        await provider.deleteItem(item: item, companyId: 1);

        verify(() => service.clearInventoryCount(5)).called(1);
        verifyNever(
          () => service.deleteMoveLine(
            any(),
            moveId: any(named: 'moveId'),
            dropEmptyMove: any(named: 'dropEmptyMove'),
          ),
        );
      });
    });
  });

  group('the service', () {
    late List<Map<String, dynamic>> calls;
    late Object? Function(Map<String, dynamic>) respond;

    setUp(() {
      calls = [];
      respond = (_) => true;
      CountInventoryService.callKw = (payload) async {
        calls.add(payload);
        return respond(payload);
      };
    });

    tearDown(() {
      OdooCompat.debugCurrent = null;
      CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
    });

    String call(Map<String, dynamic> c) => '${c['model']}.${c['method']}';

    test('a move line is unlinked', () async {
      await CountInventoryService().deleteMoveLine(41);

      expect(calls.map(call), ['stock.move.line.unlink']);
      expect(calls.single['args'], [
        [41],
      ]);
    });

    group('an order\'s component added by hand', () {
      test('its empty draft move goes too', () async {
        respond = (c) => call(c) == 'stock.move.read'
            ? [
                {'id': 9, 'product_uom_qty': 0, 'move_line_ids': <int>[], 'state': 'draft'},
              ]
            : true;

        await CountInventoryService().deleteMoveLine(41, moveId: 9, dropEmptyMove: true);

        expect(calls.map(call), [
          'stock.move.line.unlink',
          'stock.move.read',
          'stock.move.unlink',
        ]);
      });

      test('a move with demand stays', () async {
        respond = (c) => call(c) == 'stock.move.read'
            ? [
                {'id': 9, 'product_uom_qty': 4, 'move_line_ids': <int>[], 'state': 'draft'},
              ]
            : true;

        await CountInventoryService().deleteMoveLine(41, moveId: 9, dropEmptyMove: true);

        expect(calls.map(call), isNot(contains('stock.move.unlink')));
      });

      test('a move with other lines stays', () async {
        respond = (c) => call(c) == 'stock.move.read'
            ? [
                {'id': 9, 'product_uom_qty': 0, 'move_line_ids': [42], 'state': 'draft'},
              ]
            : true;

        await CountInventoryService().deleteMoveLine(41, moveId: 9, dropEmptyMove: true);

        expect(calls.map(call), isNot(contains('stock.move.unlink')));
      });

      test('a move further along than draft is left, as Odoo would not delete it', () async {
        respond = (c) => call(c) == 'stock.move.read'
            ? [
                {'id': 9, 'product_uom_qty': 0, 'move_line_ids': <int>[], 'state': 'confirmed'},
              ]
            : true;

        await CountInventoryService().deleteMoveLine(41, moveId: 9, dropEmptyMove: true);

        expect(calls.map(call), isNot(contains('stock.move.unlink')));
      });

      test('a move that cannot be removed does not undo the delete', () async {
        respond = (c) {
          if (call(c) == 'stock.move.read') {
            return [
              {'id': 9, 'product_uom_qty': 0, 'move_line_ids': <int>[], 'state': 'draft'},
            ];
          }
          if (call(c) == 'stock.move.unlink') throw Exception('nope');
          return true;
        };

        await CountInventoryService().deleteMoveLine(41, moveId: 9, dropEmptyMove: true);
      });

      test('a transfer\'s move is never looked at', () async {
        await CountInventoryService().deleteMoveLine(41, moveId: 9);

        expect(calls.map(call), ['stock.move.line.unlink']);
      });
    });

    group('taking a line out of a count', () {
      test('Odoo 16 sets the count to zero and not set', () async {
        OdooCompat.debugCurrent = const OdooCompat(16);

        await CountInventoryService().clearInventoryCount(5);

        expect(calls.single['method'], 'action_set_inventory_quantity_to_zero');
        expect(calls.single['model'], 'stock.quant');
      });

      for (final version in [17, 18, 19, 20]) {
        test('Odoo $version clears it', () async {
          OdooCompat.debugCurrent = OdooCompat(version);

          await CountInventoryService().clearInventoryCount(5);

          expect(calls.single['method'], 'action_clear_inventory_quantity');
        });
      }

      test('in inventory mode, and nothing is applied to the stock', () async {
        OdooCompat.debugCurrent = const OdooCompat(18);

        await CountInventoryService().clearInventoryCount(5);

        expect((calls.single['kwargs'] as Map)['context'], {'inventory_mode': true});
        expect(calls.map((c) => c['method']), isNot(contains('action_apply_inventory')));
        expect(calls.map((c) => c['method']), isNot(contains('action_validate')));
      });
    });
  });
}
