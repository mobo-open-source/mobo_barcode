import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/pages/product_listing_page.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../services/mock_product_services.dart';

/// A fetch that fails leaves the list empty, exactly like a product with no
/// stock — and used to be drawn as "No Products Found". The two are different
/// problems with different ways out, so the page has to tell them apart.
void main() {
  late MockProductServices services;

  setUp(() => services = MockProductServices());

  void stubList(Future<dynamic> Function() answer) {
    when(() => services.getProductDetails(
          id: any(named: 'id'),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) => answer());
    when(() => services.getProductDetailsCount(
          id: any(named: 'id'),
          filter: any(named: 'filter'),
          search: any(named: 'search'),
          lotId: any(named: 'lotId'),
        )).thenAnswer((_) async => 0);
  }

  Future<void> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => ProductProvider(services: services),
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
  }

  testWidgets('a failed load shows the error screen, not "No Products Found"',
      (tester) async {
    stubList(() async => throw const SocketException('Connection refused'));

    await openPage(tester);

    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('No Products Found'), findsNothing);
  });

  testWidgets('Retry fetches again, and a load that works clears the error',
      (tester) async {
    stubList(() async => throw const SocketException('Connection refused'));
    await openPage(tester);
    expect(find.text("Can't reach the server"), findsOneWidget);

    stubList(() async => <StockQuant>[]);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();

    expect(find.text("Can't reach the server"), findsNothing);
    // The server answered with nothing, which *is* the empty state.
    expect(find.text('No Products Found'), findsOneWidget);
  });

  testWidgets('a load that succeeds with nothing is still the empty state',
      (tester) async {
    stubList(() async => <StockQuant>[]);

    await openPage(tester);

    expect(find.text('No Products Found'), findsOneWidget);
    expect(find.text("Can't reach the server"), findsNothing);
  });
}
