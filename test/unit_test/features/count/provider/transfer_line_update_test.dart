import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// Saving the edit form of a transfer's line: the quantity through the same path
/// as the stepper, the line's other fields in one write after it — and only what
/// the operator changed.
void main() {
  late CountProvider provider;
  late MockCountServices service;
  late List<String> order;
  var lines = <Map<String, dynamic>>[];

  Map<String, dynamic> line(int id, double quantity, {int moveId = 30}) => {
    'id': id,
    'product_id': [11, 'Chair'],
    'quantity': quantity,
    'picked': true,
    'move_id': [moveId, 'move'],
  };

  void stubTransfer() {
    when(() => service.isPackingEnabled()).thenAnswer((_) async => false);
    when(() => service.fetchPickingDetails(pickingId: 7)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [4, 'WH/Stock'],
        'location_dest_id': [9, 'Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(pickingId: 7, isBatch: any(named: 'isBatch')),
    ).thenAnswer((_) async {
      order.add('read');
      return lines;
    });
    when(
      () => service.fetchMovesWithoutLines(pickingId: 7, isBatch: any(named: 'isBatch')),
    ).thenAnswer((_) async => []);
    when(
      () => service.updateMoveLineQuantity(
        moveLineId: any(named: 'moveLineId'),
        quantity: any(named: 'quantity'),
        companyId: any(named: 'companyId'),
      ),
    ).thenAnswer((_) async {
      order.add('quantity');
      return {'success': true};
    });
    when(
      () => service.createMoveLineForMove(moveId: any(named: 'moveId'), qtyDone: any(named: 'qtyDone')),
    ).thenAnswer((_) async {
      order.add('create');
      return 55;
    });
    when(
      () => service.updateMoveLineFields(
        moveLineId: any(named: 'moveLineId'),
        quantity: any(named: 'quantity'),
        source: any(named: 'source'),
        destination: any(named: 'destination'),
        package: any(named: 'package'),
        resultPackage: any(named: 'resultPackage'),
        outermostPackage: any(named: 'outermostPackage'),
        owner: any(named: 'owner'),
        lot: any(named: 'lot'),
        lotName: any(named: 'lotName'),
        unit: any(named: 'unit'),
      ),
    ).thenAnswer((_) async => order.add('fields'));
  }

  setUp(() async {
    service = MockCountServices();
    provider = CountProvider(service);
    order = [];
    lines = [line(1, 3)];
    OdooCompat.debugCurrent = const OdooCompat(18);
    stubTransfer();
    await provider.fetchPickingItems(pickingId: 7, newVisit: true);
    order.clear();
  });

  tearDown(() => OdooCompat.debugCurrent = null);

  test('a quantity alone goes through the stepper\'s path, and nothing else is written', () async {
    await provider.updateTransferLine(item: provider.items.single, quantity: 5, companyId: 1);

    verify(() => service.updateMoveLineQuantity(moveLineId: 1, quantity: 5, companyId: 1)).called(1);
    verifyNever(
      () => service.updateMoveLineFields(
        moveLineId: any(named: 'moveLineId'),
        quantity: any(named: 'quantity'),
        source: any(named: 'source'),
        destination: any(named: 'destination'),
        package: any(named: 'package'),
        resultPackage: any(named: 'resultPackage'),
        outermostPackage: any(named: 'outermostPackage'),
        owner: any(named: 'owner'),
        lot: any(named: 'lot'),
        lotName: any(named: 'lotName'),
        unit: any(named: 'unit'),
      ),
    );
  });

  test('other fields alone leave the quantity alone — it would mark the line picked', () async {
    await provider.updateTransferLine(
      item: provider.items.single,
      companyId: 1,
      owner: const LineChange(21),
    );

    verifyNever(
      () => service.updateMoveLineQuantity(
        moveLineId: any(named: 'moveLineId'),
        quantity: any(named: 'quantity'),
        companyId: any(named: 'companyId'),
      ),
    );
    final written = verify(
      () => service.updateMoveLineFields(
        moveLineId: 1,
        quantity: any(named: 'quantity'),
        source: any(named: 'source'),
        destination: any(named: 'destination'),
        package: any(named: 'package'),
        resultPackage: any(named: 'resultPackage'),
        outermostPackage: any(named: 'outermostPackage'),
        owner: captureAny(named: 'owner'),
        lot: any(named: 'lot'),
        lotName: any(named: 'lotName'),
        unit: any(named: 'unit'),
      ),
    ).captured.single as LineChange<int>;
    expect(written.value, 21);
  });

  test('both: the quantity first, then the fields, then the list is read again', () async {
    await provider.updateTransferLine(
      item: provider.items.single,
      quantity: 4,
      companyId: 1,
      package: const LineChange(30),
    );

    expect(order, ['quantity', 'fields', 'read']);
  });

  test('a row that was only a demand becomes a line first, and the fields go to that line', () async {
    lines = [];
    when(
      () => service.fetchMovesWithoutLines(pickingId: 7, isBatch: any(named: 'isBatch')),
    ).thenAnswer(
      (_) async => [
        {'id': 30, 'product_id': [11, 'Chair'], 'product_uom_qty': 4},
      ],
    );
    await provider.fetchPickingItems(pickingId: 7, newVisit: true);
    final demand = provider.items.single;
    expect(demand.isDemandOnly, isTrue);
    order.clear();

    await provider.updateTransferLine(
      item: demand,
      quantity: 0,
      companyId: 1,
      source: const LineChange(5),
    );

    expect(order.take(2), ['create', 'fields']);
    verify(
      () => service.updateMoveLineFields(
        moveLineId: 55,
        quantity: any(named: 'quantity'),
        source: any(named: 'source'),
        destination: any(named: 'destination'),
        package: any(named: 'package'),
        resultPackage: any(named: 'resultPackage'),
        outermostPackage: any(named: 'outermostPackage'),
        owner: any(named: 'owner'),
        lot: any(named: 'lot'),
        lotName: any(named: 'lotName'),
        unit: any(named: 'unit'),
      ),
    ).called(1);
  });

  test('fields for a row that never became a line are refused, not lost', () async {
    lines = [];
    when(
      () => service.fetchMovesWithoutLines(pickingId: 7, isBatch: any(named: 'isBatch')),
    ).thenAnswer(
      (_) async => [
        {'id': 30, 'product_id': [11, 'Chair'], 'product_uom_qty': 4},
      ],
    );
    await provider.fetchPickingItems(pickingId: 7, newVisit: true);

    await expectLater(
      provider.updateTransferLine(
        item: provider.items.single,
        companyId: 1,
        owner: const LineChange(21),
      ),
      throwsA(predicate((e) => e.toString().contains('could not be found'))),
    );
  });

  test('Odoo refusing is passed on, and says so', () async {
    when(
      () => service.updateMoveLineFields(
        moveLineId: any(named: 'moveLineId'),
        quantity: any(named: 'quantity'),
        source: any(named: 'source'),
        destination: any(named: 'destination'),
        package: any(named: 'package'),
        resultPackage: any(named: 'resultPackage'),
        outermostPackage: any(named: 'outermostPackage'),
        owner: any(named: 'owner'),
        lot: any(named: 'lot'),
        lotName: any(named: 'lotName'),
        unit: any(named: 'unit'),
      ),
    ).thenThrow(Exception('You cannot use the same package'));

    await expectLater(
      provider.updateTransferLine(
        item: provider.items.single,
        companyId: 1,
        package: const LineChange(30),
      ),
      throwsException,
    );

    expect(provider.error, contains('same package'));
  });
}
