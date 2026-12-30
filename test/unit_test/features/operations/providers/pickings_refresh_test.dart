import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/operations/models/picking_model.dart';
import 'package:mobo_barcode/features/operations/providers/operation_pickings_provider.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:mocktail/mocktail.dart';

import '../../opeeration/services/fake_operation_services.dart';

/// Coming back from an order, or pulling down, brings the list up to date behind
/// the rows on screen: they are never cleared for the loading shimmer.
void main() {
  late FakeOperationServices service;
  late OperationPickingsProvider provider;

  List<Picking> pickings(Iterable<int> ids, {String state = 'confirmed'}) => [
    for (final id in ids)
      Picking(
        id: id,
        name: 'MO/$id',
        state: state,
        fromLocationName: '',
        toLocationName: '',
      ),
  ];

  /// What the screen would have drawn after each change: the rows, and whether it
  /// would have been showing the loading shimmer.
  late List<({int rows, bool loading})> frames;

  setUp(() {
    service = FakeOperationServices();
    provider = OperationPickingsProvider(pickingTypeId: 3, service: service);
    frames = [];
    provider.addListener(
      () => frames.add((rows: provider.items.length, loading: provider.isLoading)),
    );

    when(
      () => service.fetchPickingsManuCount(
        pickingTypeId: any(named: 'pickingTypeId'),
        searchQuery: any(named: 'searchQuery'),
        states: any(named: 'states'),
        moState: any(named: 'moState'),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => 3);
    when(
      () => service.fetchPickingsCount(
        pickingTypeId: any(named: 'pickingTypeId'),
        searchQuery: any(named: 'searchQuery'),
        states: any(named: 'states'),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) async => 3);
  });

  /// The manufacturing page of rows the service answers with, [rows] until changed.
  void manuPage(Future<List<Picking>> Function() answer) => when(
    () => service.fetchPickingsManufact(
      pickingTypeId: any(named: 'pickingTypeId'),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      moState: any(named: 'moState'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
      domainOverride: any(named: 'domainOverride'),
    ),
  ).thenAnswer((_) => answer());

  void transferPage(Future<List<Picking>> Function() answer) => when(
    () => service.fetchPickings(
      pickingTypeId: any(named: 'pickingTypeId'),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
      domainOverride: any(named: 'domainOverride'),
    ),
  ).thenAnswer((_) => answer());

  group('the manufacturing list', () {
    test('keeps its rows on screen while it refreshes, then swaps them', () async {
      manuPage(() async => pickings([1, 2, 3]));
      await provider.loadManufacturing(clearExisting: true);
      frames.clear();

      final held = Completer<List<Picking>>();
      manuPage(() => held.future);
      final refreshing = provider.refreshManu();
      await Future<void>.delayed(Duration.zero);

      expect(provider.items.map((p) => p.id), [1, 2, 3]);
      expect(provider.isLoading, isFalse, reason: 'no shimmer');
      expect(provider.isRefreshing, isTrue);

      held.complete(pickings([2, 3, 4, 5]));
      expect(await refreshing, isTrue);

      expect(provider.items.map((p) => p.id), [2, 3, 4, 5]);
      expect(provider.isRefreshing, isFalse);
      expect(frames.every((f) => !f.loading && f.rows > 0), isTrue,
          reason: 'never empty, never loading: $frames');
    });

    test('never shows the loading state, not even for a frame', () async {
      manuPage(() async => pickings([1, 2, 3]));
      await provider.loadManufacturing(clearExisting: true);
      frames.clear();

      await provider.refreshManu();

      expect(frames, isNotEmpty);
      expect(frames.any((f) => f.loading), isFalse);
      expect(frames.any((f) => f.rows == 0), isFalse);
    });

    test('a failed refresh leaves the rows, and no error', () async {
      manuPage(() async => pickings([1, 2, 3]));
      await provider.loadManufacturing(clearExisting: true);

      manuPage(() async => throw Exception('offline'));
      final upToDate = await provider.refreshManu();

      expect(upToDate, isFalse, reason: 'the screen is told, to say so');
      expect(provider.items.map((p) => p.id), [1, 2, 3]);
      expect(provider.error, isNull);
      expect(provider.isRefreshing, isFalse);
    });

    test('a refresh while one is running is not run again', () async {
      manuPage(() async => pickings([1, 2, 3]));
      await provider.loadManufacturing(clearExisting: true);
      clearInteractions(service);

      final held = Completer<List<Picking>>();
      manuPage(() => held.future);
      final first = provider.refreshManu();
      await provider.refreshManu();
      held.complete(pickings([1]));
      await first;

      verify(
        () => service.fetchPickingsManufact(
          pickingTypeId: any(named: 'pickingTypeId'),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          searchQuery: any(named: 'searchQuery'),
          states: any(named: 'states'),
          moState: any(named: 'moState'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
          domainOverride: any(named: 'domainOverride'),
        ),
      ).called(1);
    });

    test('an answer for filters since changed is dropped', () async {
      manuPage(() async => pickings([1, 2, 3]));
      await provider.loadManufacturing(clearExisting: true);

      final held = Completer<List<Picking>>();
      manuPage(() => held.future);
      final refreshing = provider.refreshManu();
      await Future<void>.delayed(Duration.zero);

      // The operator applies a filter meanwhile; its own load answers at once.
      manuPage(() async => pickings([9], state: 'done'));
      await provider.loadManufacturing(clearExisting: true, states: ['done']);
      held.complete(pickings([1, 2, 3]));
      await refreshing;

      expect(provider.items.map((p) => p.id), [9]);
    });

    test('refreshes as many rows as are showing, from the top', () async {
      manuPage(() async => pickings(List.generate(80, (i) => i + 1)));
      await provider.loadManufacturing(clearExisting: true);
      // A second page has been appended: 160 rows are showing.
      manuPage(() async => pickings(List.generate(80, (i) => i + 81)));
      await provider.loadManufacturing(updateFilters: false);
      expect(provider.items, hasLength(160));
      clearInteractions(service);

      manuPage(() async => pickings(List.generate(160, (i) => i + 1)));
      await provider.refreshManu();

      expect(provider.items, hasLength(160), reason: 'the list does not shrink');
      final limit = verify(
        () => service.fetchPickingsManufact(
          pickingTypeId: any(named: 'pickingTypeId'),
          limit: captureAny(named: 'limit'),
          offset: captureAny(named: 'offset'),
          searchQuery: any(named: 'searchQuery'),
          states: any(named: 'states'),
          moState: any(named: 'moState'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
          domainOverride: any(named: 'domainOverride'),
        ),
      ).captured;
      expect(limit, [160, 0]);
    });
  });

  group('the transfers list', () {
    test('keeps its rows on screen while it refreshes', () async {
      transferPage(() async => pickings([1, 2, 3], state: 'assigned'));
      await provider.load(clearExisting: true);
      frames.clear();

      final held = Completer<List<Picking>>();
      transferPage(() => held.future);
      final refreshing = provider.refresh();
      await Future<void>.delayed(Duration.zero);

      expect(provider.items, hasLength(3));
      expect(provider.isLoading, isFalse);

      held.complete(pickings([7], state: 'assigned'));
      await refreshing;

      expect(provider.items.map((p) => p.id), [7]);
      expect(frames.any((f) => f.loading), isFalse);
    });
  });

  group('turning pages', () {
    /// Answers each fetch with the 40 rows of the page asked for.
    void pagedTransfers(int total) {
      when(
        () => service.fetchPickingsCount(
          pickingTypeId: any(named: 'pickingTypeId'),
          searchQuery: any(named: 'searchQuery'),
          states: any(named: 'states'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => total);
      when(
        () => service.fetchPickings(
          pickingTypeId: any(named: 'pickingTypeId'),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          searchQuery: any(named: 'searchQuery'),
          states: any(named: 'states'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
          domainOverride: any(named: 'domainOverride'),
        ),
      ).thenAnswer((call) async {
        final limit = call.namedArguments[#limit] as int;
        final offset = call.namedArguments[#offset] as int;
        final last = (offset + limit) > total ? total : offset + limit;
        return pickings([for (var id = offset + 1; id <= last; id++) id]);
      });
    }

    test('the next page replaces the rows instead of piling on', () async {
      pagedTransfers(41);
      await provider.load(clearExisting: true);
      expect(provider.items, hasLength(40));
      expect(provider.getPaginationText(), '1-40/41');

      await provider.goToNextPage();

      expect(provider.items.map((p) => p.id), [41]);
      expect(provider.getPaginationText(), '41-41/41');
      expect(provider.canGoToNextPage, isFalse);
      expect(provider.canGoToPreviousPage, isTrue);
    });

    test('going back shows the first page again, once', () async {
      pagedTransfers(41);
      await provider.load(clearExisting: true);
      await provider.goToNextPage();

      await provider.goToPreviousPage();

      expect(provider.items, hasLength(40));
      expect(provider.items.first.id, 1);
      expect(provider.getPaginationText(), '1-40/41');
    });

    test('refreshing on the second page keeps the second page', () async {
      pagedTransfers(41);
      await provider.load(clearExisting: true);
      await provider.goToNextPage();

      await provider.refresh();

      expect(provider.items.map((p) => p.id), [41]);
      expect(provider.getPaginationText(), '41-41/41');
    });

    test('a new search goes back to the first page', () async {
      pagedTransfers(41);
      await provider.load(clearExisting: true);
      await provider.goToNextPage();

      await provider.load(clearExisting: true, searchQuery: 'WH');

      expect(provider.getPaginationText(), '1-40/41');
    });
  });

  group('a grouped list', () {
    const open = PickingGroup(
      key: 'confirmed',
      label: 'Confirmed',
      count: 2,
      domain: [
        ['state', '=', 'confirmed'],
      ],
    );
    const closed = PickingGroup(
      key: 'draft',
      label: 'Draft',
      count: 1,
      domain: [
        ['state', '=', 'draft'],
      ],
    );

    void summary(Future<List<PickingGroup>> Function() answer) => when(
      () => service.fetchGroupSummaryManu(
        pickingTypeId: any(named: 'pickingTypeId'),
        groupByField: any(named: 'groupByField'),
        searchQuery: any(named: 'searchQuery'),
        states: any(named: 'states'),
        moState: any(named: 'moState'),
        startDate: any(named: 'startDate'),
        endDate: any(named: 'endDate'),
      ),
    ).thenAnswer((_) => answer());

    test('keeps its headers and open sections while it refreshes', () async {
      summary(() async => [open, closed]);
      manuPage(() async => pickings([1, 2]));
      provider.setGroupBy('state');
      await provider.fetchGroupSummaryManu();
      await provider.loadGroupTransfersManu('confirmed');
      expect(provider.loadedGroups.keys, ['confirmed']);

      final held = Completer<List<PickingGroup>>();
      summary(() => held.future);
      final refreshing = provider.refreshManu();
      await Future<void>.delayed(Duration.zero);

      expect(provider.isLoading, isFalse);
      expect(provider.groups, hasLength(2));
      expect(provider.loadedGroups['confirmed'], hasLength(2));

      manuPage(() async => pickings([1, 2, 3]));
      held.complete([
        const PickingGroup(
          key: 'confirmed',
          label: 'Confirmed',
          count: 3,
          domain: [
            ['state', '=', 'confirmed'],
          ],
        ),
        closed,
      ]);
      await refreshing;

      expect(provider.groups.first.count, 3);
      expect(provider.loadedGroups['confirmed'], hasLength(3));
      expect(provider.loadedGroups.containsKey('draft'), isFalse,
          reason: 'a section that was never opened stays unloaded');
    });

    test('a group that has gone is dropped', () async {
      summary(() async => [open, closed]);
      manuPage(() async => pickings([1, 2]));
      provider.setGroupBy('state');
      await provider.fetchGroupSummaryManu();
      await provider.loadGroupTransfersManu('confirmed');

      summary(() async => [closed]);
      await provider.refreshManu();

      expect(provider.groups.map((g) => g.key), ['draft']);
      expect(provider.loadedGroups, isEmpty);
    });
  });
}
