import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/pages/product_listing_page.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../services/mock_product_services.dart';

/// The Products page opens the same filter sheet as Transfers and
/// Manufacturing Orders — minus the Group By tab, which has nothing to offer
/// stock lines.
void main() {
  late MockProductServices services;
  late ProductProvider provider;

  setUp(() {
    services = MockProductServices();
    provider = ProductProvider(services: services);
    when(() => services.getProductDetails(
          id: any(named: 'id'),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) async => <StockQuant>[
          StockQuant(
            id: 1,
            productId: 7,
            productName: 'Desk',
            quantity: 5,
            availableQuantity: 5,
            locationName: 'WH/Stock',
          ),
        ]);
    when(() => services.getProductDetailsCount(
          id: any(named: 'id'),
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) async => 1);
  });

  Future<void> openSheet(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme.copyWith(
            splashFactory: InkRipple.splashFactory,
          ),
          home: const ProductListingPage(id: 7),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byIcon(Icons.filter_alt_outlined));
    await tester.pumpAndSettle();
  }

  testWidgets('opens the shared sheet: Filter tab only, sections and chips',
      (tester) async {
    await openSheet(tester);

    // Title only — no Group By tab to lead to a lone "None".
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('Group By'), findsNothing);

    expect(find.text('Location Filters'), findsOneWidget);
    expect(find.text('Product State'), findsOneWidget);
    for (final label in [
      'My count',
      'Transit Location',
      'To Count',
      'To Apply',
      'Conflict',
      'Negative Stock',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    // The default filter is already on: once in the Active Filters row, once
    // as the lit chip in its section.
    expect(find.text('Active Filters'), findsOneWidget);
    expect(find.text('Internal Location'), findsNWidgets(2));
  });

  testWidgets('Apply sets the filters and reloads from the first page',
      (tester) async {
    await openSheet(tester);
    provider.currentPage = 3;

    await tester.tap(find.text('To Count'));
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(provider.activeFilters.toSet(), {'Internal Location', 'To Count'});
    expect(provider.currentPage, 1);
    verify(() => services.getProductDetails(
          id: 7,
          limit: any(named: 'limit'),
          offset: 0,
          filter: any(
            named: 'filter',
            that: containsAll(['Internal Location', 'To Count']),
          ),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).called(1);
  });

  testWidgets('Clear All removes every filter and reloads', (tester) async {
    await openSheet(tester);

    await tester.tap(find.text('Clear All'));
    await tester.pumpAndSettle();

    expect(provider.activeFilters, isEmpty);
    verify(() => services.getProductDetails(
          id: 7,
          limit: any(named: 'limit'),
          offset: 0,
          filter: any(named: 'filter', that: isEmpty),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).called(1);
  });
}
