import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/fake_odoo.dart';
import '../services/mock_count_services.dart';

/// Adding a product by hand to a batch transfer.
///
/// A batch has no source or destination of its own, so the "Add" sheet found
/// no locations and refused with "Picking locations not available". Odoo's
/// batch client starts a new line from the transfer inside the batch that
/// already moves the product, or else from the batch's first one.
void main() {
  late CountProvider provider;
  late MockCountServices service;
  late FakeOdoo odoo;

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
    OdooCompat.debugCurrent = const OdooCompat(20);
    odoo = FakeOdoo(
      relations: const {
        'stock.move.picking_id': 'stock.picking',
        'stock.move.product_id': 'product.product',
        'stock.move.location_id': 'stock.location',
        'stock.move.location_dest_id': 'stock.location',
        'stock.picking.batch_id': 'stock.picking.batch',
      },
      tables: {
        'stock.picking.batch': [
          {'id': 1, 'name': 'BATCH/WH/OUT/00001'},
        ],
        'stock.picking': [
          {'id': 5, 'name': 'WH/OUT/00005', 'batch_id': 1},
          {'id': 6, 'name': 'WH/OUT/00006', 'batch_id': 1},
        ],
        'stock.location': [
          {'id': 4, 'name': 'WH/Stock'},
          {'id': 14, 'name': 'WH/Stock/Shelf 2'},
          {'id': 9, 'name': 'Partners/Customers'},
        ],
        'product.product': [
          {'id': 11, 'name': 'Sofa'},
          {'id': 12, 'name': 'Table'},
          {'id': 13, 'name': 'Screens'},
        ],
        'stock.move': [
          {
            'id': 7,
            'picking_id': 5,
            'product_id': 11,
            'location_id': 4,
            'location_dest_id': 9,
            'state': 'assigned',
          },
          {
            'id': 8,
            'picking_id': 6,
            'product_id': 12,
            'location_id': 14,
            'location_dest_id': 9,
            'state': 'assigned',
          },
          {
            'id': 9,
            'picking_id': 6,
            'product_id': 13,
            'location_id': 14,
            'location_dest_id': 9,
            'state': 'done',
          },
        ],
      },
    );
    CountProvider.callKw = odoo.call;

    when(() => service.isPackingEnabled()).thenAnswer((_) async => false);
    when(() => service.fetchBatchDetails(batchId: 1)).thenAnswer(
      (_) async => {
        'id': 1,
        'state': 'in_progress',
        'picking_ids': [5, 6],
      },
    );
    when(() => service.fetchPickingDetails(pickingId: 5)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [4, 'WH/Stock'],
        'location_dest_id': [9, 'Partners/Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(pickingId: 1, isBatch: true),
    ).thenAnswer((_) async => []);
    when(
      () => service.fetchMovesWithoutLines(pickingId: 1, isBatch: true),
    ).thenAnswer((_) async => []);
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    CountProvider.callKw = OdooSessionManager.callKwWithCompany;
  });

  group('addTargetFor in a batch', () {
    setUp(() async {
      await provider.fetchPickingItems(
        pickingId: 1,
        isBatch: true,
        newVisit: true,
      );
    });

    test(
      'a product the batch already moves goes on its own transfer',
      () async {
        final target = await provider.addTargetFor(12);

        expect(target, isNotNull);
        expect(target!.pickingId, 6);
        expect(target.locationId, 14);
        expect(target.locationDestId, 9);
      },
    );

    test('a product no transfer moves goes on the first one', () async {
      final target = await provider.addTargetFor(99);

      expect(target, isNotNull);
      expect(target!.pickingId, 5);
      expect(target.locationId, 4);
      expect(target.locationDestId, 9);
    });

    test('a finished move does not decide the transfer', () async {
      // Product 13 is only on a done move of transfer 6.
      final target = await provider.addTargetFor(13);

      expect(target!.pickingId, 5);
    });

    test('asks only the batch\'s own transfers', () async {
      await provider.addTargetFor(12);

      final search = odoo.calls.firstWhere(
        (call) => call['model'] == 'stock.move',
      );
      expect(((search['args'] as List).first as List).first, [
        'picking_id.batch_id',
        '=',
        1,
      ]);
    });

    test(
      'the line is created on that transfer and the batch is reloaded',
      () async {
        when(
          () => service.createMoveLineForPicking(
            pickingId: any(named: 'pickingId'),
            productId: any(named: 'productId'),
            locationId: any(named: 'locationId'),
            locationDestId: any(named: 'locationDestId'),
            qtyDone: any(named: 'qtyDone'),
            companyId: any(named: 'companyId'),
            lotId: any(named: 'lotId'),
          ),
        ).thenAnswer((_) async => {'id': 50});

        final target = (await provider.addTargetFor(12))!;
        await provider.addPickingProduct(
          pickingId: target.pickingId,
          productId: 12,
          locationId: target.locationId,
          locationDestId: target.locationDestId,
          qtyDone: 1,
          companyId: 1,
        );

        verify(
          () => service.createMoveLineForPicking(
            pickingId: 6,
            productId: 12,
            locationId: 14,
            locationDestId: 9,
            qtyDone: 1,
            companyId: 1,
            lotId: null,
          ),
        ).called(1);
        // The screen shows the batch, so it is the batch that is read again —
        // not the transfer the line went on.
        verify(
          () => service.fetchPickingMoveLines(pickingId: 1, isBatch: true),
        ).called(greaterThan(1));
        verifyNever(
          () => service.fetchPickingMoveLines(pickingId: 6, isBatch: false),
        );
        expect(provider.currentPickingId, 1);
      },
    );
  });

  group('addTargetFor', () {
    test(
      'a batch with no readable transfer has nowhere to start from',
      () async {
        when(
          () => service.fetchPickingDetails(pickingId: 5),
        ).thenThrow(Exception('offline'));
        await provider.fetchPickingItems(
          pickingId: 1,
          isBatch: true,
          newVisit: true,
        );

        expect(await provider.addTargetFor(99), isNull);
      },
    );

    test('a single transfer is its own target', () async {
      when(() => service.fetchPickingDetails(pickingId: 5)).thenAnswer(
        (_) async => {
          'state': 'assigned',
          'location_id': [4, 'WH/Stock'],
          'location_dest_id': [9, 'Partners/Customers'],
        },
      );
      when(
        () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
      ).thenAnswer((_) async => []);
      when(
        () => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false),
      ).thenAnswer((_) async => []);
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      final target = await provider.addTargetFor(11);

      expect(target!.pickingId, 5);
      expect(target.locationId, 4);
      expect(target.locationDestId, 9);
      // No search: a single transfer needs none.
      expect(
        odoo.calls.where((call) => call['model'] == 'stock.move'),
        isEmpty,
      );
    });

    test('nothing open means nothing to add to', () async {
      expect(await provider.addTargetFor(11), isNull);
    });
  });
}
