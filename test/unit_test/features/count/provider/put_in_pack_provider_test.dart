import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/put_in_pack.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// The Put in Pack button and the `O-BTN.pack` barcode, on a transfer and on a
/// batch.
void main() {
  late CountProvider provider;
  late MockCountServices service;
  late List<Map<String, dynamic>> calls;
  late Object? Function(Map<String, dynamic>) respond;

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
    calls = [];
    respond = (_) => [3];
    OdooCompat.debugCurrent = const OdooCompat(20);
    PutInPack.callKw = (payload) async {
      calls.add(payload);
      return respond(payload);
    };
    CountProvider.callKw = (_) async => <dynamic>[];

    when(() => service.isPackingEnabled()).thenAnswer((_) async => true);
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
    when(
      () => service.fetchBatchDetails(batchId: 1),
    ).thenAnswer((_) async => {'state': 'in_progress', 'picking_ids': <int>[]});
    when(
      () => service.fetchPickingMoveLines(pickingId: 1, isBatch: true),
    ).thenAnswer((_) async => []);
    when(
      () => service.fetchMovesWithoutLines(pickingId: 1, isBatch: true),
    ).thenAnswer((_) async => []);
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    PutInPack.callKw = OdooSessionManager.callKwWithCompany;
    CountProvider.callKw = OdooSessionManager.callKwWithCompany;
  });

  test(
    'a transfer is packed on the transfer and the list is reloaded',
    () async {
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      final result = await provider.putInPack();

      expect(result['success'], isTrue);
      expect(calls.first['model'], 'stock.picking');
      expect(calls.first['args'], [
        [5],
      ]);
      verify(
        () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
      ).called(2);
    },
  );

  test('a batch is packed on the batch and the batch is reloaded', () async {
    await provider.fetchPickingItems(
      pickingId: 1,
      isBatch: true,
      newVisit: true,
    );

    final result = await provider.putInPack();

    expect(result['success'], isTrue);
    expect(calls.first['model'], 'stock.picking.batch');
    expect(calls.first['args'], [
      [1],
    ]);
    verify(
      () => service.fetchPickingMoveLines(pickingId: 1, isBatch: true),
    ).called(2);
    verifyNever(
      () => service.fetchPickingMoveLines(pickingId: 1, isBatch: false),
    );
  });

  test('when nothing was packed the list is left as it is and the reason is '
      'given', () async {
    respond = (_) => null;
    await provider.fetchPickingItems(pickingId: 5, newVisit: true);

    final result = await provider.putInPack();

    expect(result['success'], isFalse);
    expect(result['message'], contains('Nothing to put in a pack'));
    verify(
      () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
    ).called(1);
  });

  test('loading is switched off whatever the outcome', () async {
    await provider.fetchPickingItems(pickingId: 5, newVisit: true);
    respond = (_) => throw Exception('offline');

    final result = await provider.putInPack();

    expect(result['success'], isFalse);
    expect(provider.isLoading, isFalse);
  });

  test('with no transfer open there is nothing to pack', () async {
    final result = await provider.putInPack();

    expect(result['success'], isFalse);
    expect(calls, isEmpty);
  });

  test(
    'the O-BTN.pack barcode packs a batch, which it used to refuse',
    () async {
      await provider.fetchPickingItems(
        pickingId: 1,
        isBatch: true,
        newVisit: true,
      );

      final result = await provider.scanBarcode(
        barcode: 'O-BTN.pack',
        pickingId: 1,
        companyId: 1,
        isBatch: true,
      );

      expect(result['success'], isTrue, reason: '$result');
      expect(result['reason'], 'Put in Pack');
      expect(calls.first['model'], 'stock.picking.batch');
    },
  );

  test('the short OBTPACK code works the same', () async {
    await provider.fetchPickingItems(pickingId: 5, newVisit: true);

    final result = await provider.scanBarcode(
      barcode: 'OBTPACK',
      pickingId: 5,
      companyId: 1,
    );

    expect(result['success'], isTrue, reason: '$result');
    expect(calls.first['model'], 'stock.picking');
  });

  test('a manufacturing order has no Put in Pack', () async {
    final result = await provider.scanBarcode(
      barcode: 'OBTPACK',
      pickingId: 5,
      companyId: 1,
      isManufacture: true,
    );

    expect(result['success'], isFalse);
    expect(calls, isEmpty);
  });
}
