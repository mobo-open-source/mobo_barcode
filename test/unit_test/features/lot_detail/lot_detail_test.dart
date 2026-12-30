import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/lot_detail/model/lot_detail.dart';
import 'package:mobo_barcode/shared/detail/detail_load_guard.dart';
import 'package:mobo_barcode/shared/detail/detail_models.dart';
import 'package:mobo_barcode/features/lot_detail/pages/lot_detail_page.dart';
import 'package:mobo_barcode/features/lot_detail/services/lot_detail_service.dart';
import 'package:mobo_barcode/features/product_detail/pages/product_detail_page.dart';
import 'package:mobo_barcode/features/product_detail/services/product_detail_service.dart';
import 'package:mobo_barcode/features/scan/services/main_menu_scan_service.dart';
import 'package:mobo_barcode/shared/widgets/loaders/shimmer_skeleton.dart';

/// Scanning a lot on the main scan screen opens the lot's details, as Odoo 18
/// to 20 open the lot form. What it reads depends on the release and on which
/// modules the database has, so the reads are checked against fake servers
/// shaped like Odoo 16 and Odoo 20.
void main() {
  /// `fields_get` answer listing [names] as the fields `stock.lot` has.
  Map<String, dynamic> fieldsOf(List<String> names) => {
        for (final name in names) name: {'type': 'char'},
      };

  const odoo16Fields = [
    'name',
    'product_id',
    'ref',
    'company_id',
    'product_qty',
    'note',
    'delivery_count',
    'delivery_ids',
    'product_uom_id',
  ];
  const odoo20Fields = [
    ...odoo16Fields,
    'uom_id',
    'location_id',
    'expiration_date',
    'use_date',
    'removal_date',
    'alert_date',
  ];

  late List<Map<String, dynamic>> calls;
  late Map<String, dynamic> lotRow;

  /// A server that answers `stock.lot` with [fields] and [lotRow].
  void serve({
    required List<String> fields,
    bool imageFails = false,
    bool transfersFail = false,
  }) {
    calls = [];
    LotDetailService.callKw = (payload) async {
      calls.add(payload);
      final model = payload['model'];
      final method = payload['method'];
      if (model == 'stock.lot' && method == 'fields_get') {
        return fieldsOf(fields);
      }
      if (model == 'stock.lot' && method == 'read') return [lotRow];
      if (model == 'product.product') {
        if (imageFails) throw Exception('no access');
        return [
          {'id': 7, 'image_256': false},
        ];
      }
      if (model == 'stock.picking') {
        if (transfersFail) throw Exception('no access');
        return [
          {
            'id': 31,
            'name': 'WH/OUT/00031',
            'partner_id': [9, 'Azure Interior'],
            'date_done': '2026-10-01 10:00:00',
          },
        ];
      }
      throw StateError('unexpected call $model.$method');
    };
  }

  Map<String, dynamic> readCall() =>
      calls.firstWhere((c) => c['model'] == 'stock.lot' && c['method'] == 'read');

  late StreamController<bool> online;

  setUp(() {
    online = StreamController<bool>.broadcast();
    DetailLoadGuard.ensureNetwork = () async {};
    DetailLoadGuard.onlineChanges = () => online.stream;
    DetailLoadGuard.timeout = const Duration(seconds: 30);
    lotRow = {
      'id': 5,
      'name': 'LOT-0001',
      'product_id': [7, '[FURN_7777] Office Chair'],
      'ref': 'SUP-77',
      'company_id': [1, 'My Company'],
      'product_qty': 12.0,
      'note': '<p>Fragile &amp; heavy</p>',
      'delivery_count': 1,
      'delivery_ids': [31],
      'product_uom_id': [1, 'Units'],
      'uom_id': [1, 'Units'],
      'location_id': [8, 'WH/Stock/Shelf 1'],
      'expiration_date': '2020-01-01 00:00:00',
      'use_date': false,
      'removal_date': false,
      'alert_date': false,
    };
  });

  tearDown(() {
    online.close();
    LotDetailService.callKw = (payload) =>
        throw StateError('LotDetailService.callKw was not replaced');
  });

  group('LotDetailService.fetch', () {
    test('Odoo 20 reads uom_id, the location and the expiry dates', () async {
      serve(fields: odoo20Fields);

      final lot = await LotDetailService.fetch(5);

      expect(readCall()['args'], [
        [5],
        containsAll(['uom_id', 'location_id', 'expiration_date']),
      ]);
      expect((readCall()['args'] as List)[1], isNot(contains('product_uom_id')));
      expect(lot.name, 'LOT-0001');
      expect(lot.productId, 7);
      expect(lot.uomName, 'Units');
      expect(lot.locationName, 'WH/Stock/Shelf 1');
      expect(lot.expirationDate, isNotNull);
      expect(lot.transfers.single.name, 'WH/OUT/00031');
      expect(lot.transfers.single.partnerName, 'Azure Interior');
    });

    test('Odoo 16 asks for product_uom_id and nothing it does not have', () async {
      serve(fields: odoo16Fields);

      await LotDetailService.fetch(5);

      final asked = (readCall()['args'] as List)[1] as List;
      expect(asked, contains('product_uom_id'));
      expect(asked, isNot(contains('uom_id')));
      expect(asked, isNot(contains('location_id')));
      expect(asked, isNot(contains('expiration_date')));
    });

    test('a failed picture or delivery read still shows the lot', () async {
      serve(fields: odoo20Fields, imageFails: true, transfersFail: true);

      final lot = await LotDetailService.fetch(5);

      expect(lot.name, 'LOT-0001');
      expect(lot.productImage, isNull);
      expect(lot.transfers, isEmpty);
      // The server's count is kept, so the page can still say there are some.
      expect(lot.transferCount, 1);
    });

    test('a lot that reads back empty is "not found", not a blank page', () async {
      serve(fields: odoo20Fields);
      final original = LotDetailService.callKw;
      LotDetailService.callKw = (payload) async =>
          payload['method'] == 'read' && payload['model'] == 'stock.lot'
              ? <dynamic>[]
              : original(payload);

      expect(LotDetailService.fetch(5), throwsA(isA<RecordNotFoundException>()));
    });

    test('a lot deleted after the scan is "not found" (Odoo MissingError)', () async {
      serve(fields: odoo20Fields);
      final original = LotDetailService.callKw;
      LotDetailService.callKw = (payload) async =>
          payload['method'] == 'read' && payload['model'] == 'stock.lot'
              ? throw Exception(
                  'OdooException: {data: {name: odoo.exceptions.MissingError, '
                  'message: Record does not exist or has been deleted.}}',
                )
              : original(payload);

      expect(LotDetailService.fetch(5), throwsA(isA<RecordNotFoundException>()));
    });

    test('other server failures are passed on, not mistaken for "not found"', () async {
      serve(fields: odoo20Fields);
      final original = LotDetailService.callKw;
      LotDetailService.callKw = (payload) async =>
          payload['method'] == 'read' && payload['model'] == 'stock.lot'
              ? throw Exception('Odoo Server Error')
              : original(payload);

      expect(LotDetailService.fetch(5), throwsA(isNot(isA<RecordNotFoundException>())));
    });

    test('with no network it fails at once, without a single request', () async {
      serve(fields: odoo20Fields);
      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');

      await expectLater(
        LotDetailService.fetch(5),
        throwsA(isA<NoInternetException>()),
      );
      expect(calls, isEmpty);
    });

    test('a server that never answers times out instead of loading forever', () async {
      serve(fields: odoo20Fields);
      DetailLoadGuard.timeout = const Duration(milliseconds: 50);
      LotDetailService.callKw = (payload) => Completer<dynamic>().future;

      await expectLater(
        LotDetailService.fetch(5),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('asks for a lot with no deliveries without reading any', () async {
      lotRow['delivery_ids'] = <int>[];
      lotRow['delivery_count'] = 0;
      serve(fields: odoo20Fields);

      final lot = await LotDetailService.fetch(5);

      expect(lot.transfers, isEmpty);
      expect(calls.where((c) => c['model'] == 'stock.picking'), isEmpty);
    });
  });

  group('LotDetail', () {
    test('turns Odoo\'s false for an unset field into null', () {
      final lot = LotDetail.fromJson({
        'id': 1,
        'name': 'A',
        'product_id': [7, 'Chair'],
        'ref': false,
        'company_id': false,
        'note': false,
        'product_uom_id': false,
        'location_id': false,
        'product_qty': 0,
      }, uomField: 'product_uom_id');

      expect(lot.reference, isNull);
      expect(lot.companyName, isNull);
      expect(lot.note, isNull);
      expect(lot.uomName, isNull);
      expect(lot.locationName, isNull);
      expect(lot.quantity, 0);
    });

    test('the description loses its markup and keeps its line breaks', () {
      expect(
        OdooValue.plainText('<p>Keep <b>dry</b> &amp; cool</p><p>Top shelf</p>'),
        'Keep dry & cool\nTop shelf',
      );
      expect(OdooValue.plainText('<p><br></p>'), isNull);
      expect(OdooValue.plainText(false), isNull);
    });

    test('an Odoo datetime is UTC and a plain date is a date', () {
      expect(
        OdooValue.date('2026-10-01 10:00:00'),
        DateTime.utc(2026, 10, 1, 10).toLocal(),
      );
      expect(OdooValue.date('2026-10-01'), DateTime(2026, 10, 1));
      expect(OdooValue.date(false), isNull);
      expect(OdooValue.date('not a date'), isNull);
    });
  });

  group('the scan answer for a lot', () {
    test('both answer shapes name the lot the details open', () async {
      // Odoo 18 to 20's form, and Odoo 17's stock lines of the lot.
      final form = MainMenuScanService.lotAction([5])['action'] as Map;
      expect(form['res_model'], 'stock.lot');
      expect(form['res_id'], 5);
    });
  });

  group('LotDetailPage', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const LotDetailPage(lotId: 5, lotName: 'LOT-0001'),
        ),
      );
    }

    testWidgets('shows the lot, its product, quantity and transfers', (tester) async {
      serve(fields: odoo20Fields);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('LOT-0001'), findsOneWidget);
      expect(find.text('Office Chair'), findsOneWidget); // code stripped
      expect(find.text('[FURN_7777] Office Chair'), findsOneWidget); // in Information
      expect(find.text('SUP-77'), findsOneWidget);
      expect(find.text('12 Units'), findsOneWidget);
      expect(find.text('WH/Stock/Shelf 1'), findsOneWidget);
      expect(find.text('Transfers (1)'), findsOneWidget);
      expect(find.text('WH/OUT/00031'), findsOneWidget);
      expect(find.text('Fragile & heavy'), findsOneWidget);
      expect(find.text('View Stock Locations'), findsOneWidget);
    });

    testWidgets('leaves out what the server does not have', (tester) async {
      lotRow
        ..['delivery_count'] = 0
        ..['delivery_ids'] = <int>[]
        ..['note'] = false
        ..['ref'] = false
        ..['expiration_date'] = false;
      serve(fields: odoo16Fields);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Transfers'), findsNothing);
      expect(find.text('Description'), findsNothing);
      expect(find.text('Internal Reference'), findsNothing);
      expect(find.text('Expiration Date'), findsNothing);
    });

    testWidgets('shows a skeleton while the lot loads, then the details', (tester) async {
      serve(fields: odoo20Fields);
      final gate = Completer<void>();
      final answer = LotDetailService.callKw;
      LotDetailService.callKw = (payload) async {
        await gate.future;
        return answer(payload);
      };
      await open(tester);
      await tester.pump();

      expect(find.byType(SkeletonBox), findsWidgets);
      expect(find.text('LOT-0001'), findsOneWidget); // the scan already knew it
      expect(find.text('Information'), findsNothing);

      gate.complete();
      await tester.pumpAndSettle();

      expect(find.byType(SkeletonBox), findsNothing);
      expect(find.text('Information'), findsOneWidget);
    });

    testWidgets('a deleted lot gets a "not found" screen, not a Retry loop', (tester) async {
      serve(fields: odoo20Fields);
      final answer = LotDetailService.callKw;
      LotDetailService.callKw = (payload) async =>
          payload['method'] == 'read' && payload['model'] == 'stock.lot'
              ? <dynamic>[]
              : answer(payload);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Lot not found'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Go Back'), findsOneWidget);
    });

    testWidgets('offline says so, and loads by itself when the network returns', (tester) async {
      serve(fields: odoo20Fields);
      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');
      await open(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Information'), findsNothing);

      DetailLoadGuard.ensureNetwork = () async {};
      online.add(true);
      await tester.pumpAndSettle();

      expect(find.text("You're offline"), findsNothing);
      expect(find.text('Information'), findsOneWidget);
    });

    testWidgets('a server error is not retried by the network coming back', (tester) async {
      var asked = 0;
      LotDetailService.callKw = (payload) async {
        asked++;
        throw Exception('Odoo Server Error');
      };
      await open(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Something went wrong'), findsOneWidget);
      expect(asked, greaterThan(0));
      final before = asked;

      online.add(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(asked, before);
    });

    testWidgets('a failed refresh keeps the details and says they may be old', (tester) async {
      serve(fields: odoo20Fields);
      await open(tester);
      await tester.pumpAndSettle();
      expect(find.text('Information'), findsOneWidget);

      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      // Still there — a lost connection does not wipe what is being read.
      expect(find.text('Information'), findsOneWidget);
      expect(find.text('LOT-0001'), findsOneWidget);
      expect(
        find.textContaining("You're offline. Showing the last details loaded"),
        findsOneWidget,
      );

      DetailLoadGuard.ensureNetwork = () async {};
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Showing the last details loaded'), findsNothing);
      expect(find.text('Information'), findsOneWidget);
    });

    testWidgets('a lot with no stock says so', (tester) async {
      lotRow['product_qty'] = 0.0;
      serve(fields: odoo20Fields);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('0 Units'), findsOneWidget);
      expect(find.text('No stock of this lot is on hand right now.'), findsOneWidget);
    });

    testWidgets('tapping the product opens the product\'s details', (tester) async {
      serve(fields: odoo20Fields);
      // The product screen that opens reads the product; not what is tested.
      OdooCompat.debugCurrent = const OdooCompat(20);
      ProductDetailService.callKw = (payload) async => throw Exception('not under test');
      addTearDown(() {
        OdooCompat.debugCurrent = null;
        ProductDetailService.callKw = (payload) =>
            throw StateError('ProductDetailService.callKw was not replaced');
      });
      await open(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.text('[FURN_7777] Office Chair'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(ProductDetailPage), findsOneWidget);
    });

    testWidgets('pulling down reads the lot again', (tester) async {
      serve(fields: odoo20Fields);
      await open(tester);
      await tester.pumpAndSettle();
      int reads() => calls.where((c) => c['method'] == 'read').length;
      final before = reads();

      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      expect(reads(), greaterThan(before));
      expect(find.text('LOT-0001'), findsOneWidget);
    });

    testWidgets('shows the error screen with Retry when the lot cannot be read', (tester) async {
      serve(fields: odoo20Fields);
      LotDetailService.callKw = (payload) async => throw Exception('boom');
      await open(tester);
      // Not pumpAndSettle: the error screen's robot animation never stops.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Retry'), findsOneWidget);

      serve(fields: odoo20Fields);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Retry'), findsNothing);
      expect(find.text('Office Chair'), findsOneWidget);
    });
  });
}
