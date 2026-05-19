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
    )).thenAnswer((_) async => fakeStockProduct);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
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
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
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
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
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
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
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
    )).thenAnswer((_) async => []);

    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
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
    )).thenThrow(Exception("API Error"));
    when(() => services.getProductDetailsCount(
      id: 1,
      filter: any(named: 'filter'),
      search: any(named: 'search'),
    )).thenAnswer((_) async => 0);
    await provider.fetchProductDetails(productId: 1);
    expect(provider.isLoading, false);
  });
}