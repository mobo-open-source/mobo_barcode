


import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/operations/models/picking_model.dart';
import 'package:mobo_barcode/features/operations/providers/operation_pickings_provider.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:mocktail/mocktail.dart';

import '../services/fake_operation_services.dart';

void main(){

  late FakeOperationServices services;
  late OperationPickingsProvider provider;

  List<Picking> fakePickings(int count) {
    return List.generate(
      count,
          (i) => Picking(
        id: i + 1,
        name: 'WH/${i + 1}',
        state: 'assigned',
        fromLocationName: 'Stock',
        toLocationName: 'Customer',
      ),
    );
  }

  setUp((){
    services = FakeOperationServices();
    provider = OperationPickingsProvider(pickingTypeId: 1, service: services);
  });

  test('Initial values are correct', () {
    expect(provider.items, []);
    expect(provider.isLoading, false);
    expect(provider.error, null);
    expect(provider.hasMore, true);
    expect(provider.query, '');
  });

  test('fromOdoo parses valid JSON correctly', () {
    final json = {
      'id': 1,
      'name': ' WH/001 ',
      'state': 'done',
      'origin': ' SO001 ',
      'partner_id': [10, 'Customer A'],
      'scheduled_date': '2024-01-01 10:00:00',
      'location_id': [1, 'Stock'],
      'location_dest_id': [2, 'Customer'],
      'picking_type_id': [5, 'Delivery'],
    };

    final picking = Picking.fromOdoo(json);
    expect(picking.id, 1);
    expect(picking.name, 'WH/001');
    expect(picking.state, 'done');
    expect(picking.origin, 'SO001');
    expect(picking.partnerName, 'Customer A');
    expect(picking.fromLocationName, 'Stock');
    expect(picking.toLocationName, 'Customer');
    expect(picking.pickingTypeId, 5);
    expect(picking.scheduledDate, isNotNull);
  });



  test('load() fetches and maps Picking correctly', () async {
    final data = fakePickings(2);

    when(() => services.fetchPickingsCount(
      pickingTypeId: any(named: 'pickingTypeId'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => 2);
    when(() => services.fetchPickings(
      pickingTypeId: any(named: 'pickingTypeId'),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => data);

    await provider.load();
    expect(provider.items.length, 2);
    expect(provider.items.first.name, 'WH/1');
    expect(provider.items.first.routeDisplay(), 'Stock → Customer');
  });

  test('loadManufacturing() works correctly', () async {
    final data = fakePickings(3);

    when(() => services.fetchPickingsManuCount(
      pickingTypeId: any(named: 'pickingTypeId'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      moState: any(named: 'moState'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => 3);

    when(() => services.fetchPickingsManufact(
      pickingTypeId: any(named: 'pickingTypeId'),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      moState: any(named: 'moState'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => data);
    await provider.loadManufacturing();
    expect(provider.items.length, 3);
    expect(provider.hasLoadedOnce, true);
  });
  test('load() handles exception properly', () async {
    when(() => services.fetchPickingsCount(
      pickingTypeId: any(named: 'pickingTypeId'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenThrow(Exception('API failed'));
    await provider.load();
    expect(provider.error, isNotNull);
    expect(provider.isLoading, false);
  });


  test('load() applies search and filters', () async {
    when(() => services.fetchPickingsCount(
      pickingTypeId: 1,
      searchQuery: 'abc',
      states: ['done'],
      startDate: null,
      endDate: null,
    )).thenAnswer((_) async => 0);

    when(() => services.fetchPickings(
      pickingTypeId: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      searchQuery: 'abc',
      states: ['done'],
      startDate: null,
      endDate: null,
    )).thenAnswer((_) async => []);

    await provider.load(
      searchQuery: 'abc',
      states: ['done'],
    );
    expect(provider.query, 'abc');
    expect(provider.selectedStates, ['done']);
  });

  test('clearFilters resets everything', () {
    provider.setQuery("test");
    provider.clearFilters();

    expect(provider.query, '');
    expect(provider.selectedStates, []);
    expect(provider.groups, []);
  });

  test('fetchGroupSummary updates groups', () async {
    provider.setGroupBy('state');
    when(() => services.fetchGroupSummary(
      pickingTypeId: any(named: 'pickingTypeId'),
      groupByField: 'state',
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => [
      const PickingGroup(key: 'assigned', label: 'Ready', count: 5, domain: []),
    ]);

    await provider.fetchGroupSummary();
    expect(provider.groups.firstWhere((g) => g.key == 'assigned').count, 5);
  });
  test('loadGroupTransfers loads group data', () async {
    provider.setGroupBy('state');

    const group = PickingGroup(
      key: 'assigned',
      label: 'Ready',
      count: 2,
      domain: [
        ['state', '=', 'assigned'],
      ],
    );
    when(() => services.fetchGroupSummary(
      pickingTypeId: any(named: 'pickingTypeId'),
      groupByField: 'state',
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => [group]);
    await provider.fetchGroupSummary();

    when(() => services.fetchPickings(
      pickingTypeId: any(named: 'pickingTypeId'),
      limit: 100,
      offset: 0,
      searchQuery: any(named: 'searchQuery'),
      domainOverride: any(named: 'domainOverride'),
    )).thenAnswer((_) async => fakePickings(2));

    await provider.loadGroupTransfers('assigned');

    expect(provider.loadedGroups['assigned']?.length, 2);
  });

  test('loadGroupTransfers does not reload existing group', () async {
    provider.setGroupBy('state');
    provider.loadedGroups['assigned'] = fakePickings(1);
    await provider.loadGroupTransfers('assigned');
    verifyNever(() => services.fetchPickings(
      pickingTypeId: any(named: 'pickingTypeId'),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    ));
  });

  test('load  should not execute if already loading', () async {
    await provider.load();
    verifyNever(() => services.fetchPickings(pickingTypeId:1));
  });


  test('hasMore becomes false when result < limit', () async {
    when(() => services.fetchPickingsCount(
      pickingTypeId: any(named: 'pickingTypeId'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => 1);

    when(() => services.fetchPickings(
      pickingTypeId: any(named: 'pickingTypeId'),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      searchQuery: any(named: 'searchQuery'),
      states: any(named: 'states'),
      startDate: any(named: 'startDate'),
      endDate: any(named: 'endDate'),
    )).thenAnswer((_) async => fakePickings(1));
    expect(provider.hasMore, true);
    await provider.load();
    expect(provider.hasMore, false);
  });

  test('loadManufacturing applies MO and state filters', () async {
    when(() => services.fetchPickingsManuCount(
      pickingTypeId: 1,
      searchQuery: null,
      states: ['progress'],
      moState: ['assigned'],
      startDate: null,
      endDate: null,
    )).thenAnswer((_) async => 0);

    when(() => services.fetchPickingsManufact(pickingTypeId: 1))
        .thenAnswer((_) async => []);

    await provider.loadManufacturing(
      states: ['progress'],
      orderStates: ['assigned'],
    );
    expect(provider.selectedManufactureState, ['progress']);
  });


  test("loadGroupTransferMenu operation", (){




  });

}