import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// `error` is a one-shot message — the count screen shows it as a snackbar and
/// clears it. A screen that failed to load needs something that outlives that:
/// `loadError` stays until a load succeeds, and keeps the exception itself so
/// the error screen can say *why* (offline vs. server fault).
void main() {
  late CountProvider provider;
  late MockCountServices service;

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
  });

  final offline = const SocketException('Connection refused');

  test('a failed load keeps the exception, not just its text', () async {
    when(() => service.fetchInventoryCounts(companyId: 1)).thenThrow(offline);

    await provider.fetchItems(companyId: 1);

    expect(provider.loadError, same(offline));
    expect(provider.isLoading, isFalse);
    expect(provider.items, isEmpty);
  });

  test('showing the snackbar (clearError) does not drop the error screen',
      () async {
    when(() => service.fetchInventoryCounts(companyId: 1)).thenThrow(offline);
    await provider.fetchItems(companyId: 1);

    provider.clearError();

    expect(provider.error, isNull);
    expect(provider.loadError, same(offline));
  });

  test('a retry that works clears it', () async {
    when(() => service.fetchInventoryCounts(companyId: 1)).thenThrow(offline);
    await provider.fetchItems(companyId: 1);

    when(() => service.fetchInventoryCounts(companyId: 1)).thenAnswer(
      (_) async => [
        {'id': 1, 'name': 'Product A', 'barcode': '123'},
      ],
    );
    await provider.fetchItems(companyId: 1);

    expect(provider.loadError, isNull);
    expect(provider.items, isNotEmpty);
  });

  test('a background refresh that fails does not raise the error screen',
      () async {
    when(() => service.fetchInventoryCounts(companyId: 1)).thenAnswer(
      (_) async => [
        {'id': 1, 'name': 'Product A', 'barcode': '123'},
      ],
    );
    await provider.fetchItems(companyId: 1);

    when(() => service.fetchInventoryCounts(companyId: 1)).thenThrow(offline);
    await provider.fetchItems(companyId: 1, silent: true);

    expect(provider.loadError, isNull);
    expect(provider.items, isNotEmpty);
  });

  test('a manufacturing order that fails to load stops loading', () async {
    // The catch used to swallow this and leave isLoading true, so the screen
    // sat on its shimmer for good.
    when(() => service.fetchManufacturingScope(5)).thenThrow(offline);

    await provider.load(5);

    expect(provider.isLoading, isFalse);
    expect(provider.loadError, same(offline));
  });
}
