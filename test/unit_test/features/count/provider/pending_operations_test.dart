import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// What the list shows while a scan, an added product or a refresh is on its way:
/// a shimmering card at its head, with the rows left where they are. The list is
/// never blanked to the loading shimmer for them, and the screen's own state (a
/// transfer's status, say) is not reset by a refresh the operator is watching.
void main() {
  late CountProvider provider;
  late MockCountServices service;

  Map<String, dynamic> quant(int id, String name) => {
    'id': id,
    'name': name,
    'barcode': '$id',
  };

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
  });

  group('adding to the count', () {
    setUp(() {
      var rows = [quant(1, 'Product A')];
      when(() => service.fetchInventoryCounts(companyId: 1))
          .thenAnswer((_) async => rows);
      when(
        () => service.getOnchangeDefaults(
          locationId: any(named: 'locationId'),
          companyId: any(named: 'companyId'),
        ),
      ).thenAnswer((_) async => {'inventory_date': '2026-03-05', 'location_id': [8, 'WH/Stock']});
      when(
        () => service.findQuantId(
          productId: any(named: 'productId'),
          locationId: any(named: 'locationId'),
          companyId: any(named: 'companyId'),
          lotId: any(named: 'lotId'),
        ),
      ).thenAnswer((_) async => 9);
      when(
        () => service.saveInventoryCount(
          productId: any(named: 'productId'),
          locationId: any(named: 'locationId'),
          quantity: any(named: 'quantity'),
          lotId: any(named: 'lotId'),
          quantId: any(named: 'quantId'),
          companyId: any(named: 'companyId'),
          inventoryDate: any(named: 'inventoryDate'),
        ),
      ).thenAnswer((_) async {
        rows = [...rows, quant(2, 'Product B')];
        return quant(2, 'Product B');
      });
    });

    test('shows a pending card, keeps the rows, never the loading shimmer',
        () async {
      await provider.fetchItems(companyId: 1);
      expect(provider.items, hasLength(1));
      expect(provider.pendingCards, 0);

      final loading = <bool>[];
      final pending = <int>[];
      final rowCounts = <int>[];
      provider.addListener(() {
        loading.add(provider.isLoading);
        pending.add(provider.pendingCards);
        rowCounts.add(provider.items.length);
      });

      await provider.addInventoryCount(
        productId: 2,
        quantity: 1,
        companyId: 1,
      );

      expect(loading, everyElement(isFalse));
      expect(pending.any((p) => p > 0), isTrue,
          reason: 'a card shimmers while the product is added');
      expect(pending.last, 0, reason: 'and goes away when it is there');
      expect(rowCounts.first, 1, reason: 'the existing rows stay up');
      expect(provider.items, hasLength(2));
      expect(provider.isWorking, isFalse);
    });

    test('the pending card goes away when the add fails', () async {
      await provider.fetchItems(companyId: 1);
      when(
        () => service.saveInventoryCount(
          productId: any(named: 'productId'),
          locationId: any(named: 'locationId'),
          quantity: any(named: 'quantity'),
          lotId: any(named: 'lotId'),
          quantId: any(named: 'quantId'),
          companyId: any(named: 'companyId'),
          inventoryDate: any(named: 'inventoryDate'),
        ),
      ).thenThrow(Exception('refused'));

      await expectLater(
        provider.addInventoryCount(productId: 2, quantity: 1, companyId: 1),
        throwsA(isA<Exception>()),
      );

      expect(provider.pendingCards, 0);
      expect(provider.isLoading, isFalse);
      expect(provider.items, hasLength(1), reason: 'nothing was lost');
    });
  });

  group('a silent refresh of a transfer', () {
    setUp(() {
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
      ).thenAnswer((_) async => [
            {
              'id': 1,
              'product_id': [11, 'Sofa'],
              'quantity': 2,
              'picked': false,
              'move_id': [5, 'm'],
            },
          ]);
      when(
        () => service.fetchMovesWithoutLines(
          pickingId: 7,
          isBatch: any(named: 'isBatch'),
        ),
      ).thenAnswer((_) async => []);
    });

    test('keeps the rows and the transfer\'s status, with a pending card',
        () async {
      await provider.fetchPickingItems(pickingId: 7, newVisit: true);
      expect(provider.currentPickingState, 'assigned');

      final loading = <bool>[];
      final states = <String?>[];
      final pending = <int>[];
      provider.addListener(() {
        loading.add(provider.isLoading);
        states.add(provider.currentPickingState);
        pending.add(provider.pendingCards);
      });

      await provider.fetchPickingItems(pickingId: 7, silent: true);

      expect(loading, everyElement(isFalse));
      expect(states, everyElement('assigned'),
          reason: 'the status is not blanked while the rows refresh');
      expect(pending.any((p) => p > 0), isTrue);
      expect(provider.pendingCards, 0);
      expect(provider.items, hasLength(1));
    });

    test('a refresh that fails leaves the screen as it was', () async {
      await provider.fetchPickingItems(pickingId: 7, newVisit: true);
      when(() => service.isPackingEnabled()).thenThrow(Exception('offline'));

      await provider.fetchPickingItems(pickingId: 7, silent: true);

      expect(provider.loadError, isNull,
          reason: 'a silent refresh failing must not raise the error screen');
      expect(provider.error, isNotNull);
      expect(provider.items, hasLength(1));
      expect(provider.pendingCards, 0);
    });

    test('a normal load still shows the loading state', () async {
      final loading = <bool>[];
      provider.addListener(() => loading.add(provider.isLoading));

      await provider.fetchPickingItems(pickingId: 7, newVisit: true);

      expect(loading, contains(true));
    });
  });
}
