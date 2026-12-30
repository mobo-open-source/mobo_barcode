import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/operations/providers/operations_provider.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';

import '../../../helpers/fake_odoo.dart';

/// The list of operation types: a first load is a loading state; after that it is
/// brought up to date behind the rows on screen, so coming back to the tab never
/// drops the list for the shimmer.
void main() {
  late FakeOdoo odoo;
  late OperationsProvider provider;

  /// Holds the next answers while set.
  Completer<void>? gate;

  /// What the screen would have drawn after each change.
  late List<({bool loading, bool loaded, int rows})> frames;

  Map<String, dynamic> type(int id, String name, {String code = 'incoming'}) => {
    'id': id,
    'name': name,
    'display_name': 'WH: $name',
    'code': code,
    'sequence': id,
    'warehouse_id': [1, 'WH'],
  };

  Map<String, dynamic> picking(int id, int typeId) => {
    'id': id,
    'picking_type_id': typeId,
    'state': 'assigned',
  };

  void seed(List<Map<String, dynamic>> types, [int ready = 0]) {
    odoo = FakeOdoo(
      tables: {
        'stock.picking.type': types,
        'stock.picking': [
          for (var i = 0; i < ready; i++) picking(100 + i, types.first['id'] as int),
        ],
        'mrp.production': <Map<String, dynamic>>[],
      },
      relations: {'stock.picking.picking_type_id': 'stock.picking.type'},
    );
  }

  setUp(() {
    gate = null;
    seed([type(1, 'Receipts'), type(2, 'Delivery Orders', code: 'outgoing')], 3);
    OperationsService.callKw = (payload) async {
      final held = gate;
      if (held != null) await held.future;
      return odoo.call(payload);
    };
    provider = OperationsProvider();
    frames = [];
    provider.addListener(
      () => frames.add((
        loading: provider.isLoading,
        loaded: provider.hasLoadedOnce,
        rows: provider.pickingTypes.length,
      )),
    );
  });

  tearDown(() {
    OperationsService.callKw = OdooSessionManager.callKwWithCompany;
  });

  group('the first load', () {
    test('has not loaded before it starts, and is not "empty"', () {
      expect(provider.hasLoadedOnce, isFalse);
      expect(provider.pickingTypes, isEmpty);
    });

    test('is a loading state until the types arrive', () async {
      gate = Completer<void>();
      final loading = provider.loadPickingTypes();
      await Future<void>.delayed(Duration.zero);

      expect(provider.isLoading, isTrue);
      expect(provider.hasLoadedOnce, isFalse);

      gate!.complete();
      await loading;

      expect(provider.isLoading, isFalse);
      expect(provider.hasLoadedOnce, isTrue);
      expect(provider.pickingTypes.map((t) => t.name), ['Receipts', 'Delivery Orders']);
    });

    test('brings the counts in with the types, not after them', () async {
      await provider.loadPickingTypes();

      expect(provider.pickingTypes.first.count, 3);
      expect(frames.where((f) => f.rows > 0).every((f) => !f.loading), isTrue);
    });

    test('a failure is an answer too: the screen has an error to show', () async {
      OperationsService.callKw = (_) async => throw Exception('offline');

      await provider.loadPickingTypes();

      expect(provider.hasLoadedOnce, isTrue);
      expect(provider.error, isNotNull);
      expect(provider.isLoading, isFalse);
    });
  });

  group('refresh', () {
    test('on the first visit is a normal load', () async {
      gate = Completer<void>();
      final refreshing = provider.refresh();
      await Future<void>.delayed(Duration.zero);

      expect(provider.isLoading, isTrue);

      gate!.complete();
      await refreshing;
      expect(provider.pickingTypes, hasLength(2));
    });

    test('keeps the rows on screen while it runs, then swaps them', () async {
      await provider.loadPickingTypes();
      frames.clear();

      seed([type(1, 'Receipts'), type(2, 'Delivery Orders', code: 'outgoing')], 5);
      gate = Completer<void>();
      final refreshing = provider.refresh();
      await Future<void>.delayed(Duration.zero);

      expect(provider.isLoading, isFalse, reason: 'no shimmer');
      expect(provider.isRefreshing, isTrue);
      expect(provider.pickingTypes, hasLength(2));
      expect(provider.pickingTypes.first.count, 3, reason: 'the old count stands');

      gate!.complete();
      await refreshing;

      expect(provider.pickingTypes.first.count, 5);
      expect(provider.isRefreshing, isFalse);
      expect(frames.every((f) => !f.loading && f.rows > 0), isTrue,
          reason: 'never loading, never empty: $frames');
    });

    test('never shows the loading state, not even for a frame', () async {
      await provider.loadPickingTypes();
      frames.clear();

      await provider.refresh();

      expect(frames, isNotEmpty);
      expect(frames.any((f) => f.loading), isFalse);
    });

    test('a failed refresh leaves the rows, and no error', () async {
      await provider.loadPickingTypes();

      OperationsService.callKw = (_) async => throw Exception('offline');
      final upToDate = await provider.refresh();

      expect(upToDate, isFalse, reason: 'the screen is told, to say so');
      expect(provider.pickingTypes, hasLength(2));
      expect(provider.error, isNull);
      expect(provider.isRefreshing, isFalse);
    });

    test('says when it is up to date', () async {
      await provider.loadPickingTypes();

      expect(await provider.refresh(), isTrue);
    });

    test('a refresh that was not needed is not a failure', () async {
      await provider.loadPickingTypes();
      gate = Completer<void>();
      final running = provider.refresh();

      expect(await provider.refresh(), isTrue, reason: 'one is already running');

      gate!.complete();
      await running;
    });

    test('the counts follow the work done: a transfer validated is one fewer',
        () async {
      await provider.loadPickingTypes();
      expect(provider.pickingTypes.first.count, 3);

      // Two of the three receipts are validated elsewhere.
      odoo.tables['stock.picking']!.removeRange(0, 2);
      await provider.refresh();

      expect(provider.pickingTypes.first.count, 1);
      expect(provider.isLoading, isFalse);
    });

    test('the last one validated takes the count to none', () async {
      await provider.loadPickingTypes();

      odoo.tables['stock.picking']!.clear();
      await provider.refresh();

      expect(provider.pickingTypes.first.count, 0);
    });

    test('after a failed first load it loads again, as a loading state', () async {
      OperationsService.callKw = (_) async => throw Exception('offline');
      await provider.loadPickingTypes();
      expect(provider.error, isNotNull);

      OperationsService.callKw = (payload) async {
        final held = gate;
        if (held != null) await held.future;
        return odoo.call(payload);
      };
      gate = Completer<void>();
      final retry = provider.refresh();
      await Future<void>.delayed(Duration.zero);

      expect(provider.isLoading, isTrue);
      expect(provider.error, isNull);

      gate!.complete();
      await retry;
      expect(provider.pickingTypes, hasLength(2));
    });

    test('a refresh while one is running is not run again', () async {
      await provider.loadPickingTypes();
      odoo.calls.clear();

      gate = Completer<void>();
      final first = provider.refresh();
      await provider.refresh();
      gate!.complete();
      await first;

      expect(
        odoo.calls.where((c) => c['method'] == 'search_read'),
        hasLength(1),
      );
    });

    test('an answer for a company since changed is dropped', () async {
      await provider.loadPickingTypes();

      // The stale refresh is held; the operator switches company meanwhile.
      gate = Completer<void>();
      final stale = provider.refresh();
      await Future<void>.delayed(Duration.zero);
      final held = gate!;
      gate = null;
      seed([type(9, 'Other Company Receipts')]);
      await provider.loadPickingTypes();

      held.complete();
      await stale;

      expect(provider.pickingTypes.map((t) => t.name), ['Other Company Receipts']);
    });
  });

  group('switching company', () {
    test('reset forgets the rows: the next visit is a loading state', () async {
      await provider.loadPickingTypes(companyId: 1);
      expect(provider.pickingTypes, isNotEmpty);

      provider.reset();

      expect(provider.pickingTypes, isEmpty);
      expect(provider.hasLoadedOnce, isFalse);

      final pending = provider.refresh(companyId: 1);
      expect(provider.isLoading, isTrue);
      await pending;
      expect(provider.pickingTypes, isNotEmpty);
    });

    test('an answer in flight at reset is dropped', () async {
      gate = Completer<void>();
      final stale = provider.loadPickingTypes(companyId: 1);
      await Future<void>.delayed(Duration.zero);
      provider.reset();
      gate!.complete();
      await stale;

      expect(provider.pickingTypes, isEmpty);
      expect(provider.hasLoadedOnce, isFalse);
    });

    test('a forced load is not folded into the one already running', () async {
      gate = Completer<void>();
      final first = provider.loadPickingTypes(companyId: 1);
      await Future<void>.delayed(Duration.zero);
      final held = gate!;
      gate = null;
      seed([type(9, 'After The Change')]);
      await provider.loadPickingTypes(companyId: 1, force: true);

      held.complete();
      await first;

      expect(provider.pickingTypes.map((t) => t.name), ['After The Change']);
    });

    test('a load for another company supersedes the one in flight', () async {
      await provider.loadPickingTypes(companyId: 1);

      gate = Completer<void>();
      final stale = provider.loadPickingTypes(companyId: 1);
      await Future<void>.delayed(Duration.zero);
      final held = gate!;
      gate = null;
      seed([type(9, 'Other Company Receipts')]);
      final switched = provider.loadPickingTypes(companyId: 2);

      expect(provider.pickingTypes, isEmpty,
          reason: 'the old company\'s rows are not shown while the new load runs');
      expect(provider.isLoading, isTrue);

      await switched;
      held.complete();
      await stale;

      expect(provider.pickingTypes.map((t) => t.name), ['Other Company Receipts']);
      expect(provider.isLoading, isFalse);
    });

    test('a refresh after the company changed is a load, not a quiet swap',
        () async {
      await provider.loadPickingTypes(companyId: 1);
      seed([type(9, 'Other Company Receipts')]);

      final pending = provider.refresh(companyId: 2);

      expect(provider.isLoading, isTrue);
      expect(provider.pickingTypes, isEmpty);
      await pending;
      expect(provider.pickingTypes.map((t) => t.name), ['Other Company Receipts']);
    });
  });

  test('type counts are asked for together, and keep their order', () async {
    seed([
      type(1, 'Receipts'),
      type(2, 'Delivery Orders', code: 'outgoing'),
      type(3, 'Internal', code: 'internal'),
    ], 2);

    await provider.loadPickingTypes();

    expect(provider.pickingTypes.map((t) => t.name), [
      'Receipts',
      'Delivery Orders',
      'Internal',
    ]);
    expect(
      odoo.calls.where((c) => c['method'] == 'search_count'),
      hasLength(3),
    );
  });
}
