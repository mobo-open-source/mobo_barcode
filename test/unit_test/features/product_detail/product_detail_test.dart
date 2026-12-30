import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/lot_detail/pages/lot_detail_page.dart';
import 'package:mobo_barcode/features/lot_detail/services/lot_detail_service.dart';
import 'package:mobo_barcode/features/product_detail/pages/product_detail_page.dart';
import 'package:mobo_barcode/features/product_detail/services/product_detail_service.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/widget/product_card.dart';
import 'package:mobo_barcode/shared/detail/detail_load_guard.dart';

/// Tapping a product opens its details, as far as Odoo's product form goes.
/// Which fields exist changes with the release (`detailed_type` is 16 and 17,
/// `is_storable` 18 and later) and with the user's groups (the prices), so the
/// reads are checked against fake servers shaped like each.
void main() {
  Map<String, dynamic> selection(List<List<String>> options) =>
      {'type': 'selection', 'selection': options};
  const char = {'type': 'char'};
  const float = {'type': 'float'};
  const m2o = {'type': 'many2one'};

  /// `fields_get` answer for a server of release [major]; [hidePrices] leaves
  /// out the fields a user without the right group is not given.
  Map<String, dynamic> fieldsFor(int major, {bool hidePrices = false}) => {
        'display_name': char,
        'name': char,
        'default_code': char,
        'barcode': char,
        'categ_id': m2o,
        'uom_id': m2o,
        if (major <= 17)
          'detailed_type': selection([
            ['consu', 'Consumable'],
            ['service', 'Service'],
            ['product', 'Storable Product'],
          ]),
        'type': major <= 17
            ? selection([
                ['consu', 'Consumable'],
                ['service', 'Service'],
                ['product', 'Storable Product'],
              ])
            : selection([
                ['consu', 'Goods'],
                ['service', 'Service'],
                ['combo', 'Combo'],
              ]),
        if (major >= 18) 'is_storable': {'type': 'boolean'},
        'tracking': major <= 17
            ? selection([
                ['serial', 'By Unique Serial Number'],
                ['lot', 'By Lots'],
                ['none', 'No Tracking'],
              ])
            : selection([
                ['serial', 'By Unique Serial Number'],
                ['lot', 'By Lots'],
                ['none', 'By Quantity'],
              ]),
        'active': {'type': 'boolean'},
        'qty_available': float,
        'free_qty': float,
        'incoming_qty': float,
        'outgoing_qty': float,
        'virtual_available': float,
        if (!hidePrices) 'list_price': float,
        if (!hidePrices) 'standard_price': float,
        'currency_id': m2o,
        'weight': float,
        'weight_uom_name': char,
        'volume': float,
        'volume_uom_name': char,
        'company_id': m2o,
        'responsible_id': m2o,
        'description': {'type': 'html'},
        'image_256': {'type': 'binary'},
      };

  late List<Map<String, dynamic>> calls;
  late Map<String, dynamic> productRow;
  late StreamController<bool> online;

  void serve(
    int major, {
    bool hidePrices = false,
    bool lotsFail = false,
    List<Map<String, dynamic>>? lots,
  }) {
    OdooCompat.debugCurrent = OdooCompat(major);
    calls = [];
    ProductDetailService.callKw = (payload) async {
      calls.add(payload);
      final model = payload['model'];
      final method = payload['method'];
      if (model == 'product.product' && method == 'fields_get') {
        return fieldsFor(major, hidePrices: hidePrices);
      }
      if (model == 'product.product' && method == 'read') {
        // Like the real server: only the fields that were asked for come back.
        final asked = ((payload['args'] as List)[1] as List).cast<String>();
        return [
          {
            'id': productRow['id'],
            for (final field in asked)
              if (productRow.containsKey(field)) field: productRow[field],
          },
        ];
      }
      if (model == 'stock.lot') {
        if (lotsFail) throw Exception('no access');
        final all = lots ??
            [
              {'id': 5, 'name': 'LOT-0001', 'product_qty': 7.0},
              {'id': 6, 'name': 'LOT-0002', 'product_qty': 3.5},
            ];
        return method == 'search_count' ? all.length : all;
      }
      throw StateError('unexpected call $model.$method');
    };
  }

  List<dynamic> askedFields() =>
      (calls.firstWhere((c) => c['method'] == 'read')['args'] as List)[1] as List;

  setUp(() {
    online = StreamController<bool>.broadcast();
    DetailLoadGuard.ensureNetwork = () async {};
    DetailLoadGuard.onlineChanges = () => online.stream;
    DetailLoadGuard.timeout = const Duration(seconds: 30);
    productRow = {
      'id': 7,
      'display_name': '[FURN_7777] Office Chair',
      'name': 'Office Chair',
      'default_code': 'FURN_7777',
      'barcode': '5449000000996',
      'categ_id': [3, 'All / Furniture'],
      'uom_id': [1, 'Units'],
      'detailed_type': 'product',
      'type': 'product',
      'is_storable': true,
      'tracking': 'lot',
      'active': true,
      'qty_available': 12.0,
      'free_qty': 10.0,
      'incoming_qty': 5.0,
      'outgoing_qty': 2.0,
      'virtual_available': 15.0,
      'list_price': 120.5,
      'standard_price': 80.0,
      'currency_id': [1, 'USD'],
      'weight': 0.5,
      'weight_uom_name': 'kg',
      'volume': 0.0,
      'volume_uom_name': 'm³',
      'company_id': [1, 'My Company'],
      'responsible_id': [2, 'Mitchell Admin'],
      'description': '<p>Keep <b>dry</b></p>',
      'image_256': false,
    };
  });

  tearDown(() {
    online.close();
    OdooCompat.debugCurrent = null;
    ProductDetailService.callKw = (payload) =>
        throw StateError('ProductDetailService.callKw was not replaced');
  });

  group('ProductDetailService.fetch', () {
    test('Odoo 16 reads detailed_type and the server\'s own labels', () async {
      serve(16);
      productRow['type'] = 'product';

      final product = await ProductDetailService.fetch(7);

      expect(askedFields(), contains('detailed_type'));
      expect(askedFields(), isNot(contains('is_storable')));
      expect(product.typeLabel, 'Storable Product');
      expect(product.trackingLabel, 'By Lots');
      expect(product.isStorable, isTrue); // a product type of "product"
    });

    test('Odoo 17 keeps the 16 shape: a consumable is not stored', () async {
      serve(17);
      productRow
        ..['detailed_type'] = 'consu'
        ..['type'] = 'consu'
        ..['tracking'] = 'none';

      final product = await ProductDetailService.fetch(7);

      expect(product.typeLabel, 'Consumable');
      expect(product.trackingLabel, 'No Tracking');
      expect(product.isStorable, isFalse);
    });

    test('Odoo 18 to 20 read type and is_storable, never detailed_type', () async {
      for (final major in [18, 19, 20]) {
        serve(major);
        productRow
          ..['type'] = 'consu'
          ..['is_storable'] = true;

        final product = await ProductDetailService.fetch(7);

        expect(askedFields(), contains('is_storable'), reason: 'Odoo $major');
        expect(askedFields(), isNot(contains('detailed_type')), reason: 'Odoo $major');
        expect(product.typeLabel, 'Goods', reason: 'Odoo $major');
        expect(product.isStorable, isTrue, reason: 'Odoo $major');
        expect(product.trackingLabel, 'By Lots', reason: 'Odoo $major');
      }
    });

    test('goods that are not tracked in inventory are not storable (18+)', () async {
      serve(18);
      productRow
        ..['type'] = 'consu'
        ..['is_storable'] = false
        ..['tracking'] = 'none';

      final product = await ProductDetailService.fetch(7);

      expect(product.isStorable, isFalse);
      expect(product.lots, isNull);
    });

    test('a field the user may not read is never requested', () async {
      serve(18, hidePrices: true);
      productRow
        ..remove('list_price')
        ..remove('standard_price');

      final product = await ProductDetailService.fetch(7);

      expect(askedFields(), isNot(contains('standard_price')));
      expect(askedFields(), isNot(contains('list_price')));
      expect(product.cost, isNull);
      expect(product.salesPrice, isNull);
    });

    test('an archived product still opens, and says so', () async {
      serve(18);
      productRow['active'] = false;

      final product = await ProductDetailService.fetch(7);

      final read = calls.firstWhere((c) => c['method'] == 'read');
      expect((read['kwargs'] as Map)['context'], {'active_test': false});
      expect(product.archived, isTrue);
    });

    test('splits the name from its [code], and words weight with its unit', () async {
      serve(18);
      productRow.remove('name');

      final product = await ProductDetailService.fetch(7);

      expect(product.name, 'Office Chair');
      expect(product.code, 'FURN_7777');
      expect(product.weight, '0.5 kg');
      expect(product.volume, isNull); // zero is left out
      expect(product.note, 'Keep dry');
      expect(product.salesPrice, 120.5);
      expect(product.currencyName, 'USD');
    });

    test('a tracked product lists its lots and how many it has', () async {
      serve(18);

      final product = await ProductDetailService.fetch(7);

      expect(product.isTracked, isTrue);
      expect(product.lots!.map((l) => l.name), ['LOT-0001', 'LOT-0002']);
      expect(product.lots!.first.quantity, 7.0);
      expect(product.lotCount, 2);
    });

    test('a product with no lots yet has an empty list, not null', () async {
      serve(18, lots: const []);

      final product = await ProductDetailService.fetch(7);

      expect(product.lots, isEmpty);
      expect(product.lotCount, 0);
    });

    test('lots that cannot be read are "unknown" (null), not "none"', () async {
      serve(18, lotsFail: true);

      final product = await ProductDetailService.fetch(7);

      expect(product.name, 'Office Chair');
      expect(product.lots, isNull);
    });

    test('an untracked product asks for no lots', () async {
      serve(18);
      productRow['tracking'] = 'none';

      final product = await ProductDetailService.fetch(7);

      expect(product.lots, isNull);
      expect(calls.where((c) => c['model'] == 'stock.lot'), isEmpty);
    });

    test('a deleted product is "not found" (empty read and Odoo MissingError)', () async {
      serve(18);
      final original = ProductDetailService.callKw;
      ProductDetailService.callKw = (payload) async =>
          payload['method'] == 'read' ? <dynamic>[] : original(payload);
      await expectLater(
        ProductDetailService.fetch(7),
        throwsA(isA<RecordNotFoundException>()),
      );

      ProductDetailService.callKw = (payload) async => payload['method'] == 'read'
          ? throw Exception('data: {name: odoo.exceptions.MissingError}')
          : original(payload);
      await expectLater(
        ProductDetailService.fetch(7),
        throwsA(isA<RecordNotFoundException>()),
      );
    });

    test('with no network it fails at once, without a request', () async {
      serve(18);
      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');

      await expectLater(
        ProductDetailService.fetch(7),
        throwsA(isA<NoInternetException>()),
      );
      expect(calls, isEmpty);
    });
  });

  group('ProductDetailPage', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const ProductDetailPage(productId: 7),
        ),
      );
    }

    testWidgets('shows the product, its stock, prices, lots and notes', (tester) async {
      serve(18);
      productRow.remove('name');
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Office Chair'), findsOneWidget);
      expect(find.text('FURN_7777'), findsWidgets);
      expect(find.text('Goods'), findsNothing); // type is 'product' here
      expect(find.text('By Lots'), findsOneWidget);
      expect(find.text('5449000000996'), findsOneWidget);
      expect(find.text('All / Furniture'), findsOneWidget);
      expect(find.text('12 Units'), findsOneWidget); // on hand
      expect(find.text('15 Units'), findsOneWidget); // forecast
      expect(find.text('120.50 USD'), findsOneWidget);
      expect(find.text('80.00 USD'), findsOneWidget);
      expect(find.text('0.5 kg'), findsOneWidget);
      expect(find.text('Lots (2)'), findsOneWidget);
      expect(find.text('LOT-0001'), findsOneWidget);
      expect(find.text('Keep dry'), findsOneWidget);
      expect(find.text('View Stock'), findsOneWidget);
    });

    testWidgets('a product whose stock is not kept says so, with no stock to view', (tester) async {
      serve(18);
      productRow
        ..['is_storable'] = false
        ..['tracking'] = 'none'
        ..['qty_available'] = 0.0;
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Stock is not kept for this product'), findsOneWidget);
      expect(find.text('View Stock'), findsNothing);
      expect(find.text('On Hand'), findsNothing);
      expect(find.text('Tracking'), findsNothing);
    });

    testWidgets('a product with no stock on hand says so', (tester) async {
      serve(18);
      productRow['qty_available'] = 0.0;
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('0 Units'), findsOneWidget);
      expect(find.text('No stock of this product is on hand right now.'), findsOneWidget);
    });

    testWidgets('negative stock is shown, not hidden', (tester) async {
      serve(18);
      productRow['qty_available'] = -3.0;
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('-3 Units'), findsOneWidget);
    });

    testWidgets('leaves out the prices and lots a user cannot see', (tester) async {
      serve(18, hidePrices: true, lotsFail: true);
      productRow
        ..remove('list_price')
        ..remove('standard_price');
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Prices'), findsNothing);
      expect(find.textContaining('Lots ('), findsNothing);
      expect(find.text('Office Chair'), findsOneWidget);
    });

    testWidgets('a serial-tracked product with no serials says so', (tester) async {
      serve(18, lots: const []);
      productRow['tracking'] = 'serial';
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Serial Numbers (0)'), findsOneWidget);
      expect(find.text('No serial numbers yet.'), findsOneWidget);
    });

    testWidgets('an archived product shows a banner', (tester) async {
      serve(18);
      productRow['active'] = false;
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Archived'), findsOneWidget);
    });

    testWidgets('tapping a lot opens that lot\'s details', (tester) async {
      serve(18);
      // The lot screen that opens reads the lot; it is not what is tested here.
      LotDetailService.callKw = (payload) async => throw Exception('not under test');
      addTearDown(() => LotDetailService.callKw = (payload) =>
          throw StateError('LotDetailService.callKw was not replaced'));
      await open(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.text('LOT-0001'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(LotDetailPage), findsOneWidget);
    });

    testWidgets('a deleted product gets a "not found" screen', (tester) async {
      serve(18);
      final answer = ProductDetailService.callKw;
      ProductDetailService.callKw = (payload) async =>
          payload['method'] == 'read' ? <dynamic>[] : answer(payload);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Product not found'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('offline says so and loads itself when the network returns', (tester) async {
      serve(18);
      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');
      await open(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text("You're offline"), findsOneWidget);

      DetailLoadGuard.ensureNetwork = () async {};
      online.add(true);
      await tester.pumpAndSettle();

      expect(find.text("You're offline"), findsNothing);
      expect(find.text('Office Chair'), findsOneWidget);
    });

    testWidgets('a failed refresh keeps the product on screen', (tester) async {
      serve(18);
      await open(tester);
      await tester.pumpAndSettle();

      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      expect(find.text('Office Chair'), findsOneWidget);
      expect(find.textContaining('Showing the last details loaded'), findsOneWidget);
    });
  });

  group('ProductCard', () {
    Future<void> show(WidgetTester tester, {VoidCallback? onTap}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ProductCard(
              item: StockQuant(
                id: 1,
                productId: 7,
                productName: '[FURN_7777] Office Chair',
                quantity: 12,
                availableQuantity: 10,
              ),
              onTap: onTap,
            ),
          ),
        ),
      );
    }

    testWidgets('a tap opens the product', (tester) async {
      var taps = 0;
      await show(tester, onTap: () => taps++);

      await tester.tap(find.text('Office Chair'));

      expect(taps, 1);
    });

    testWidgets('without a handler it is just a card', (tester) async {
      await show(tester);

      await tester.tap(find.text('Office Chair'));
      await tester.pump();

      expect(find.text('Office Chair'), findsOneWidget);
    });
  });
}
