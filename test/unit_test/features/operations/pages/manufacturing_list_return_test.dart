import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/operations/models/picking_model.dart';
import 'package:mobo_barcode/features/operations/models/picking_type_model.dart';
import 'package:mobo_barcode/features/operations/pages/manufacturing_operation.dart';
import 'package:mobo_barcode/features/operations/providers/operation_pickings_provider.dart';
import 'package:mobo_barcode/features/operations/widgets/operation_picking_list_tile.dart';
import 'package:mobo_barcode/main.dart' show routeObserver;
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../../opeeration/services/fake_operation_services.dart';

/// Backing out of an order to the manufacturing list: the list stays as it was
/// while it is brought up to date. It does not drop to the loading shimmer and
/// come back, which read as a flicker.
void main() {
  late FakeOperationServices service;
  final navigator = GlobalKey<NavigatorState>();

  List<Picking> pickings(Iterable<int> ids) => [
    for (final id in ids)
      Picking(
        id: id,
        name: 'MO/$id',
        state: 'confirmed',
        fromLocationName: '',
        toLocationName: '',
      ),
  ];

  void answerWith(Future<List<Picking>> Function() answer) => when(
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

  setUp(() {
    service = FakeOperationServices();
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
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider<OperationPickingsProvider>(
        create: (_) =>
            OperationPickingsProvider(pickingTypeId: 3, service: service),
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [routeObserver],
          theme: AppTheme.lightTheme.copyWith(
            splashFactory: InkRipple.splashFactory,
          ),
          home: const ManufacturingOperation(
            pickingType: PickingType(
              id: 3,
              name: 'Manufacturing',
              code: 'mrp_operation',
              sequence: 1,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Rows are not what is under test; Ahem is wider than the real font.
    tester.takeException();
  }

  /// Opens an order over the list, then backs out of it.
  Future<void> openAndBack(WidgetTester tester) async {
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('order'))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    navigator.currentState!.pop();
    await tester.pump();
  }

  final rows = find.byType(OperationPickingListTile);

  testWidgets('the rows stay while the list is brought up to date',
      (tester) async {
    answerWith(() async => pickings([1, 2, 3]));
    await open(tester);
    expect(rows, findsNWidgets(3));

    final held = Completer<List<Picking>>();
    answerWith(() => held.future);
    await openAndBack(tester);

    // The order is closed and the answer is still on its way.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(rows, findsNWidgets(3), reason: 'frame $i: the rows are still there');
      expect(find.byType(Shimmer), findsNothing,
          reason: 'frame $i: no loading shimmer');
    }

    held.complete(pickings([1, 2, 3, 4]));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();

    expect(rows, findsNWidgets(4), reason: 'the new order is in');
    expect(find.byType(Shimmer), findsNothing);
  });

  testWidgets('a refresh that fails leaves the list as it was', (tester) async {
    answerWith(() async => pickings([1, 2, 3]));
    await open(tester);

    answerWith(() async => throw Exception('offline'));
    await openAndBack(tester);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();

    expect(rows, findsNWidgets(3));
    expect(find.byType(Shimmer), findsNothing);
  });
}
