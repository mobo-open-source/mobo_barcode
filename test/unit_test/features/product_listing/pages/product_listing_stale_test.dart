import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/pages/product_listing_page.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../services/mock_product_services.dart';

/// The provider is shared by every listing page, so it still holds the last
/// product's rows when the next page opens. Those rows must never be drawn
/// for the new product, and the new product must start at its first page.
void main() {
  late MockProductServices services;

  setUp(() => services = MockProductServices());

  testWidgets("a new product's page never shows the previous product's rows",
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // The previous visit: product 1, left on page 3 with its rows loaded.
    final provider = ProductProvider(services: services);
    when(() => services.getProductDetails(
          id: 1,
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) async => <StockQuant>[
          StockQuant(
            id: 1,
            productId: 1,
            productName: 'OLD PRODUCT',
            quantity: 5,
            availableQuantity: 5,
            locationName: 'WH/Stock',
          ),
        ]);
    when(() => services.getProductDetailsCount(
          id: 1,
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) async => 1);
    await provider.fetchProductDetails(productId: 1);
    provider.currentPage = 3;
    expect(provider.stockProduct, isNotEmpty);
    expect(provider.isLoading, false);

    // Product 2's request is held open so the first frames are observable.
    final answer = Completer<List<StockQuant>>();
    when(() => services.getProductDetails(
          id: 2,
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) => answer.future);
    when(() => services.getProductDetailsCount(
          id: 2,
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) async => 1);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme.copyWith(
            splashFactory: InkRipple.splashFactory,
          ),
          home: const ProductListingPage(id: 2),
        ),
      ),
    );

    // The very first frame, and the one after the fetch has started.
    expect(find.text('OLD PRODUCT'), findsNothing);
    await tester.pump();
    expect(find.text('OLD PRODUCT'), findsNothing);
    expect(provider.isLoading, true);

    // It asked for product 2's first page, not page 3.
    verify(() => services.getProductDetails(
          id: 2,
          limit: any(named: 'limit'),
          offset: 0,
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).called(1);

    answer.complete([
      StockQuant(
        id: 9,
        productId: 2,
        productName: 'NEW PRODUCT',
        quantity: 3,
        availableQuantity: 3,
        locationName: 'WH/Stock',
      ),
    ]);
    await tester.pump();
    await tester.pump();

    expect(find.text('NEW PRODUCT'), findsOneWidget);
    expect(find.text('OLD PRODUCT'), findsNothing);
  });
}
