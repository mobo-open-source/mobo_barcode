import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// What the screen remembers between two scans — the product scanned last and
/// the location scanned as the source — is what a bare lot barcode or the next
/// product is read against. The screen reloads the transfer after every scan,
/// and that reload used to clear it, so each scan started from nothing.
void main() {
  late CountProvider provider;
  late MockCountServices service;

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
    when(() => service.isPackingEnabled()).thenAnswer((_) async => false);
    when(() => service.fetchPickingDetails(pickingId: 5)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [8, 'WH/Stock'],
        'location_dest_id': [9, 'Partners/Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
    ).thenAnswer((_) async => []);
    when(
      () => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false),
    ).thenAnswer((_) async => []);
  });

  test('the refresh after a scan keeps what that scan set', () async {
    await provider.fetchPickingItems(pickingId: 5);
    provider.lastScannedProductId = 11;
    provider.scannedSourceLocationId = 21;

    await provider.fetchPickingItems(pickingId: 5);

    expect(provider.lastScannedProductId, 11);
    expect(provider.scannedSourceLocationId, 21);
  });

  test('state never carries over into a different transfer', () async {
    when(() => service.fetchPickingDetails(pickingId: 6)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [8, 'WH/Stock'],
        'location_dest_id': [9, 'Partners/Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(pickingId: 6, isBatch: false),
    ).thenAnswer((_) async => []);
    when(
      () => service.fetchMovesWithoutLines(pickingId: 6, isBatch: false),
    ).thenAnswer((_) async => []);
    await provider.fetchPickingItems(pickingId: 5);
    provider.lastScannedProductId = 11;

    await provider.fetchPickingItems(pickingId: 6);

    expect(provider.lastScannedProductId, isNull);
  });

  test('opening a transfer starts from a clean slate', () async {
    await provider.fetchPickingItems(pickingId: 5);
    provider.lastScannedProductId = 11;
    provider.scannedSourceLocationId = 21;

    await provider.fetchPickingItems(pickingId: 5, newVisit: true);

    expect(provider.lastScannedProductId, isNull);
    expect(provider.scannedSourceLocationId, isNull);
  });

  test(
    'switching to another transfer drops the previous one\'s state',
    () async {
      when(() => service.fetchPickingDetails(pickingId: 6)).thenAnswer(
        (_) async => {
          'state': 'assigned',
          'location_id': [8, 'WH/Stock'],
          'location_dest_id': [9, 'Partners/Customers'],
        },
      );
      when(
        () => service.fetchPickingMoveLines(pickingId: 6, isBatch: false),
      ).thenAnswer((_) async => []);
      when(
        () => service.fetchMovesWithoutLines(pickingId: 6, isBatch: false),
      ).thenAnswer((_) async => []);
      await provider.fetchPickingItems(pickingId: 5);
      provider.lastScannedProductId = 11;
      provider.scannedSourceLocationId = 21;

      await provider.fetchPickingItems(pickingId: 6);

      expect(provider.lastScannedProductId, isNull);
      expect(provider.scannedSourceLocationId, isNull);
    },
  );
}
