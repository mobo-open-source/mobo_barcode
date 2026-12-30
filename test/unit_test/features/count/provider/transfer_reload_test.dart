import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/put_in_pack.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// What the buttons and the list of a transfer see while it is reloaded, validated
/// or packed: Put in Pack stays in the bar, and the rows stay on screen. None of
/// these may blink — each change the screen is told of is recorded and checked.
void main() {
  late CountProvider provider;
  late MockCountServices service;

  /// What the screen would have drawn after each change.
  late List<({bool packing, bool loading, int rows})> frames;

  Map<String, dynamic> line(int id) => {
    'id': id,
    'product_id': [id, 'Product $id'],
    'quantity': 2,
    'picked': true,
    'move_id': [id, 'move'],
  };

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
    frames = [];
    OdooCompat.debugCurrent = const OdooCompat(18);
    PutInPack.callKw = (_) async => [3];
    CountProvider.callKw = (_) async => <dynamic>[];

    when(() => service.isPackingEnabled()).thenAnswer((_) async => true);
    when(() => service.fetchPickingDetails(pickingId: 5)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [4, 'WH/Stock'],
        'location_dest_id': [9, 'Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(
        pickingId: 5,
        isBatch: any(named: 'isBatch'),
      ),
    ).thenAnswer((_) async => [line(1), line(2)]);
    when(
      () => service.fetchMovesWithoutLines(
        pickingId: 5,
        isBatch: any(named: 'isBatch'),
      ),
    ).thenAnswer((_) async => []);
    when(
      () => service.validatePicking(
        pickingId: any(named: 'pickingId'),
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenAnswer((_) async {});
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    PutInPack.callKw = OdooSessionManager.callKwWithCompany;
    CountProvider.callKw = OdooSessionManager.callKwWithCompany;
  });

  /// Opens the transfer, then starts recording what the screen is told.
  Future<void> open() async {
    await provider.fetchPickingItems(pickingId: 5, newVisit: true);
    expect(provider.isPackingEnabled, isTrue);
    expect(provider.items, hasLength(2));
    provider.addListener(
      () => frames.add((
        packing: provider.isPackingEnabled,
        loading: provider.isLoading,
        rows: provider.items.length,
      )),
    );
  }

  void expectSteady({bool allowPending = true}) {
    expect(frames, isNotEmpty, reason: 'the test saw nothing happen');
    expect(frames.every((f) => f.packing), isTrue,
        reason: 'Put in Pack dropped out of the bar: $frames');
    expect(frames.every((f) => !f.loading), isTrue,
        reason: 'the list went to its shimmer: $frames');
    expect(frames.every((f) => f.rows > 0), isTrue,
        reason: 'the rows were taken off the screen: $frames');
  }

  group('Put in Pack stays in the bar', () {
    test('through a silent reload after a scan or an added product', () async {
      await open();

      await provider.fetchPickingItems(pickingId: 5, silent: true);

      expectSteady();
    });

    test('through a reload of the same visit', () async {
      await open();

      await provider.fetchPickingItems(pickingId: 5);

      expect(frames.every((f) => f.packing), isTrue, reason: '$frames');
    });

    test('while the answer to "is packing on" is still on its way', () async {
      await open();
      final held = Completer<bool>();
      when(() => service.isPackingEnabled()).thenAnswer((_) => held.future);

      final reload = provider.fetchPickingItems(pickingId: 5, silent: true);
      await Future<void>.delayed(Duration.zero);

      expect(provider.isPackingEnabled, isTrue, reason: 'the last answer stands');
      held.complete(false);
      await reload;
      expect(provider.isPackingEnabled, isFalse, reason: 'until it is told otherwise');
    });

    test('but another transfer starts from "off"', () async {
      await open();
      when(() => service.fetchPickingDetails(pickingId: 6)).thenAnswer(
        (_) async => {'state': 'assigned', 'location_id': 1, 'location_dest_id': 2},
      );
      when(
        () => service.fetchPickingMoveLines(
          pickingId: 6,
          isBatch: any(named: 'isBatch'),
        ),
      ).thenAnswer((_) async => []);
      when(
        () => service.fetchMovesWithoutLines(
          pickingId: 6,
          isBatch: any(named: 'isBatch'),
        ),
      ).thenAnswer((_) async => []);
      final held = Completer<bool>();
      when(() => service.isPackingEnabled()).thenAnswer((_) => held.future);

      final visit = provider.fetchPickingItems(pickingId: 6, newVisit: true);
      await Future<void>.delayed(Duration.zero);
      expect(provider.isPackingEnabled, isFalse);

      held.complete(true);
      await visit;
      expect(provider.isPackingEnabled, isTrue);
    });
  });

  group('Validate', () {
    test('leaves the rows on screen and Put in Pack in the bar', () async {
      await open();

      await provider.validatePicking(pickingId: 5, companyId: 1);

      verify(
        () => service.validatePicking(
          pickingId: 5,
          companyId: 1,
          skipBackorder: any(named: 'skipBackorder'),
          barcodeTrigger: any(named: 'barcodeTrigger'),
        ),
      ).called(1);
      expect(provider.isLoading, isFalse);
      expect(provider.isPackingEnabled, isTrue);
      expect(provider.items, hasLength(2));
      expect(frames.every((f) => !f.loading && f.packing && f.rows > 0), isTrue,
          reason: '$frames');
    });

    test('does not reload a screen that is about to close', () async {
      await open();
      clearInteractions(service);

      await provider.validatePicking(pickingId: 5, companyId: 1);

      verifyNever(
        () => service.fetchPickingMoveLines(
          pickingId: any(named: 'pickingId'),
          isBatch: any(named: 'isBatch'),
        ),
      );
      expect(provider.currentPickingState, 'assigned',
          reason: 'the transfer is not shown as done on its way out');
    });

    test('while it runs the rows are not taken away', () async {
      await open();
      final gate = Completer<void>();
      when(
        () => service.validatePicking(
          pickingId: any(named: 'pickingId'),
          companyId: any(named: 'companyId'),
          skipBackorder: any(named: 'skipBackorder'),
          barcodeTrigger: any(named: 'barcodeTrigger'),
        ),
      ).thenAnswer((_) => gate.future);

      final validating = provider.validatePicking(pickingId: 5, companyId: 1);
      await Future<void>.delayed(Duration.zero);

      expect(provider.isLoading, isFalse);
      expect(provider.items, hasLength(2));
      gate.complete();
      await validating;
    });

    test('a failure is told to the caller and leaves the rows', () async {
      await open();
      when(
        () => service.validatePicking(
          pickingId: any(named: 'pickingId'),
          companyId: any(named: 'companyId'),
          skipBackorder: any(named: 'skipBackorder'),
          barcodeTrigger: any(named: 'barcodeTrigger'),
        ),
      ).thenThrow(Exception('Odoo said no'));

      await expectLater(
        provider.validatePicking(pickingId: 5, companyId: 1),
        throwsException,
      );

      expect(provider.isLoading, isFalse);
      expect(provider.items, hasLength(2));
      expect(provider.isPackingEnabled, isTrue);
      // Told to the caller alone: left in `error` too it became a second
      // notification, "Failed to load inventory: …", for what was no load.
      expect(provider.error, isNull);
    });
  });

  group('Put in Pack', () {
    test('packs without taking the rows off the screen', () async {
      await open();

      final result = await provider.putInPack();

      expect(result['success'], isTrue);
      expect(frames.every((f) => !f.loading && f.packing && f.rows > 0), isTrue,
          reason: '$frames');
      expect(provider.isPackingEnabled, isTrue);
    });
  });
}
