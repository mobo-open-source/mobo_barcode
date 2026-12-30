import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mocktail/mocktail.dart';
import '../services/mock_product_services.dart';

void main() {
  late MockProductServices services;
  late ProductProvider provider;

  setUp(() {
    services = MockProductServices();
    provider = ProductProvider(services: services);
  });


  test("Initial values are correct", () {
    expect(provider.isLoading, true);
    expect(provider.stockProduct, []);
    expect(provider.activeFilters, []);
    expect(provider.currentPage, 1);
    expect(provider.totalRecords, 0);
  });


  test("Activate single filter", () {
    provider.setActiveFilters(["To Count"]);
    expect(provider.activeFilters.length, 1);
  });

  test("Activate multiple filters", () {
    provider.setActiveFilters(["To Count", "To Apply"]);
    expect(provider.activeFilters.length, 2);
  });


  test("Clear filters", () {
    provider.setActiveFilters(["To Count", "To Apply"]);
    provider.clearFilter();
    expect(provider.activeFilters.isEmpty, true);
  });


  test("Fetch products successfully", () async {
    final fakeStockProduct = <StockQuant>[
      StockQuant(id: 1, productId: 1, packageName: "pen"),
      StockQuant(id: 2, productId: 2, packageName: "Book"),
      StockQuant(id: 3, productId: 3, packageName: "Pencil"),
    ];

    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => fakeStockProduct);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => 3);

    await provider.fetchProductDetails(productId: 1);

    expect(provider.isLoading, false);
    expect(provider.stockProduct.length, 3);
    expect(provider.totalRecords, 3);
  });

  test("Loading state changes correctly", () async {
    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => 0);

    final future = provider.fetchProductDetails(productId: 1);

    expect(provider.isLoading, true);

    await future;

    expect(provider.isLoading, false);
  });


  test("Next page works correctly", () async {
    provider.totalRecords = 100;

    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => 100);

    provider.nextPage(id: 1);

    expect(provider.currentPage, 2);
  });


  test("Previous page works correctly", () async {
    provider.totalRecords = 100;
    provider.currentPage = 2;

    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => 100);

    provider.previousPage(id: 1);

    expect(provider.currentPage, 1);
  });


  test("Reset pagination works", () async {
    provider.currentPage = 5;

    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => 0);

    await provider.fetchProductDetails(productId: 1, reset: true);

    expect(provider.currentPage, 1);
  });


  test("Handles error gracefully", () async {
    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenThrow(Exception("API Error"));
    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenAnswer((_) async => 0);
    await provider.fetchProductDetails(productId: 1);
    expect(provider.isLoading, false);
  });

  test("Keeps the exception behind a failed load for the error screen", () async {
    final failure = Exception("API Error");
    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: any(named: 'lotId'),
    )).thenThrow(failure);

    await provider.fetchProductDetails(productId: 1);

    expect(provider.hasError, true);
    expect(provider.loadError, same(failure));
    expect(provider.stockProduct, isEmpty);
  });

  test("A scanned lot narrows both the list and the count to that lot", () async {
    provider.lotId = 7;
    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: 7,
    )).thenAnswer((_) async => <StockQuant>[StockQuant(id: 1, productId: 1)]);
    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: 7,
    )).thenAnswer((_) async => 1);

    await provider.fetchProductDetails(productId: 1);

    expect(provider.stockProduct.length, 1);
    expect(provider.totalRecords, 1);
    verify(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: 7,
    )).called(1);
  });

  test("Without a lot the whole product is listed", () async {
    when(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: null,
    )).thenAnswer((_) async => <StockQuant>[]);
    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: null,
    )).thenAnswer((_) async => 0);

    await provider.fetchProductDetails(productId: 1);

    expect(provider.lotId, isNull);
    verify(() => services.getProductDetails(
      id: 1,
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
      filter: any(named: 'filter'),
      search: any(named: 'search'),
      lotId: null,
    )).called(1);
  });

  group("Stale and overlapping loads", () {
    void stubCount() {
      when(() => services.getProductDetailsCount(
        id: any(named: 'id'),
        filter: any(named: 'filter'),
        search: any(named: 'search'),
        lotId: any(named: 'lotId'),
      )).thenAnswer((_) async => 1);
    }

    /// Two list requests, answered by hand and in whatever order a test wants.
    List<Completer<List<StockQuant>>> stubTwoLists() {
      final answers = [
        Completer<List<StockQuant>>(),
        Completer<List<StockQuant>>(),
      ];
      var call = 0;
      when(() => services.getProductDetails(
        id: any(named: 'id'),
        limit: any(named: 'limit'),
        offset: any(named: 'offset'),
        filter: any(named: 'filter'),
        search: any(named: 'search'),
        lotId: any(named: 'lotId'),
      )).thenAnswer((_) => answers[call++].future);
      stubCount();
      return answers;
    }

    test("an older answer arriving last does not replace the newer list",
        () async {
      final answers = stubTwoLists();

      final older = provider.fetchProductDetails(productId: 1, search: 'a');
      final newer = provider.fetchProductDetails(productId: 1, search: 'b');

      answers[1].complete([StockQuant(id: 2)]);
      await newer;
      expect(provider.stockProduct.single.id, 2);
      expect(provider.isLoading, false);

      answers[0].complete([StockQuant(id: 1)]);
      await older;

      expect(provider.stockProduct.single.id, 2);
      expect(provider.isLoading, false);
    });

    test("an older answer arriving first does not end the loading state",
        () async {
      final answers = stubTwoLists();

      final older = provider.fetchProductDetails(productId: 1, search: 'a');
      final newer = provider.fetchProductDetails(productId: 1, search: 'b');

      answers[0].complete([StockQuant(id: 1)]);
      await older;
      // The newer request is still out, so the page must still show loading —
      // not the older rows as if they were the answer.
      expect(provider.isLoading, true);
      expect(provider.stockProduct, isEmpty);

      answers[1].complete([StockQuant(id: 2)]);
      await newer;
      expect(provider.isLoading, false);
      expect(provider.stockProduct.single.id, 2);
    });

    test("opening a page clears the last product's rows, page, search and filters",
        () async {
      when(() => services.getProductDetails(
        id: any(named: 'id'),
        limit: any(named: 'limit'),
        offset: any(named: 'offset'),
        filter: any(named: 'filter'),
        search: any(named: 'search'),
        lotId: any(named: 'lotId'),
      )).thenAnswer((_) async => <StockQuant>[StockQuant(id: 1, productId: 1)]);
      stubCount();

      provider.setActiveFilters(["To Count"]);
      provider.lotId = 4;
      await provider.fetchProductDetails(productId: 1, search: 'abc');
      provider.currentPage = 3;
      expect(provider.stockProduct, isNotEmpty);

      provider.prepareFor(filters: const ["Internal Location"], lotId: 9);

      expect(provider.stockProduct, isEmpty);
      expect(provider.totalRecords, 0);
      expect(provider.currentPage, 1);
      expect(provider.searchTerm, '');
      expect(provider.activeFilters, ["Internal Location"]);
      expect(provider.lotId, 9);
      expect(provider.isLoading, true);
      expect(provider.hasError, false);
    });

    test("an answer still out from the previous page is dropped", () async {
      final answers = stubTwoLists();

      final fromOldPage = provider.fetchProductDetails(productId: 1);
      provider.prepareFor(); // a different product's page opens
      answers[0].complete([StockQuant(id: 1)]);
      await fromOldPage;

      expect(provider.stockProduct, isEmpty);
      expect(provider.isLoading, true);
    });

    test("paging keeps searching for the same term", () async {
      provider.totalRecords = 100;
      when(() => services.getProductDetails(
        id: any(named: 'id'),
        limit: any(named: 'limit'),
        offset: any(named: 'offset'),
        filter: any(named: 'filter'),
        search: any(named: 'search'),
        lotId: any(named: 'lotId'),
      )).thenAnswer((_) async => <StockQuant>[]);
      stubCount();

      await provider.fetchProductDetails(productId: 1, search: 'abc');
      provider.totalRecords = 100;
      provider.nextPage(id: 1);
      await Future<void>.delayed(Duration.zero);

      verify(() => services.getProductDetails(
        id: 1,
        limit: any(named: 'limit'),
        offset: 40,
        filter: any(named: 'filter'),
        search: 'abc',
        lotId: any(named: 'lotId'),
      )).called(1);
    });

    test("a page tap while a page is still loading is ignored", () async {
      final answers = stubTwoLists();
      provider.totalRecords = 100;

      final first = provider.fetchProductDetails(productId: 1);
      provider.nextPage(id: 1);
      provider.nextPage(id: 1);

      expect(provider.currentPage, 1);

      answers[0].complete(<StockQuant>[]);
      await first;
    });
  });
}
