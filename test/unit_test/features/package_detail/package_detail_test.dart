import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/package_detail/pages/package_detail_page.dart';
import 'package:mobo_barcode/features/package_detail/services/package_detail_service.dart';
import 'package:mobo_barcode/features/product_detail/pages/product_detail_page.dart';
import 'package:mobo_barcode/features/product_detail/services/product_detail_service.dart';
import 'package:mobo_barcode/features/scan/services/main_menu_scan_service.dart';
import 'package:mobo_barcode/shared/detail/detail_load_guard.dart';

/// Scanning a package on the main scan screen opens the package's details, as
/// Odoo opens the package form. The model, the content field and the UoM field
/// change with the release, so the reads are checked against Odoo 16 and 20.
void main() {
  late List<Map<String, dynamic>> calls;
  late Map<String, dynamic> packageRow;
  late List<Map<String, dynamic>> quants;
  late StreamController<bool> online;

  /// A server answering as Odoo [major] would.
  void serve(int major, {bool quantsFail = false, bool transfersFail = false}) {
    OdooCompat.debugCurrent = OdooCompat(major);
    calls = [];
    PackageDetailService.callKw = (payload) async {
      calls.add(payload);
      final model = payload['model'];
      final method = payload['method'];
      if (model == OdooCompat(major).packageModel && method == 'read') {
        return [packageRow];
      }
      if (model == 'stock.quant' && method == 'search_read') {
        if (quantsFail) throw Exception('boom');
        return quants;
      }
      if (model == 'stock.picking' && method == 'search_count') {
        if (transfersFail) throw Exception('boom');
        return 2;
      }
      if (model == 'stock.picking' && method == 'search_read') {
        if (transfersFail) throw Exception('boom');
        return [
          {
            'id': 41,
            'name': 'WH/PICK/00041',
            'partner_id': false,
            'state': 'assigned',
            'scheduled_date': '2026-10-02 09:00:00',
            'date_done': false,
          },
          {
            'id': 40,
            'name': 'WH/OUT/00040',
            'partner_id': [9, 'Azure Interior'],
            'state': 'done',
            'scheduled_date': '2026-10-01 09:00:00',
            'date_done': '2026-10-01 11:00:00',
          },
        ];
      }
      throw StateError('unexpected call $model.$method');
    };
  }

  Map<String, dynamic> readCall() => calls.firstWhere((c) => c['method'] == 'read');

  setUp(() {
    online = StreamController<bool>.broadcast();
    DetailLoadGuard.ensureNetwork = () async {};
    DetailLoadGuard.onlineChanges = () => online.stream;
    DetailLoadGuard.timeout = const Duration(seconds: 30);
    packageRow = {
      'id': 3,
      'name': 'PACK0007',
      'package_type_id': [1, 'Box S'],
      'location_id': [8, 'WH/Stock/Shelf 1'],
      'company_id': [1, 'My Company'],
      'owner_id': false,
      'pack_date': '2026-09-30',
      'parent_package_id': [2, 'PALLET1'],
      'contained_quant_ids': [11, 12],
      'quant_ids': [11, 12],
    };
    quants = [
      {
        'id': 11,
        'product_id': [7, '[FURN_7777] Office Chair'],
        'lot_id': [5, 'LOT-0001'],
        'quantity': 4.0,
        'package_id': [3, 'PACK0007'],
        'product_uom_id': [1, 'Units'],
        'uom_id': [1, 'Units'],
      },
      {
        'id': 12,
        'product_id': [8, 'Desk'],
        'lot_id': false,
        'quantity': 2.5,
        'package_id': [4, 'PACK0008'],
        'product_uom_id': [1, 'Units'],
        'uom_id': [1, 'Units'],
      },
    ];
  });

  tearDown(() {
    online.close();
    OdooCompat.debugCurrent = null;
    PackageDetailService.callKw = (payload) =>
        throw StateError('PackageDetailService.callKw was not replaced');
  });

  group('PackageDetailService.fetch', () {
    test('Odoo 20 reads stock.package, its container, contained quants and uom_id', () async {
      serve(20);

      final package = await PackageDetailService.fetch(3);

      expect(readCall()['model'], 'stock.package');
      final asked = (readCall()['args'] as List)[1] as List;
      expect(asked, containsAll(['parent_package_id', 'contained_quant_ids']));
      expect(asked, isNot(contains('quant_ids')));
      final quantCall = calls.firstWhere((c) => c['model'] == 'stock.quant');
      expect(((quantCall['kwargs'] as Map)['fields'] as List), contains('uom_id'));
      expect(((quantCall['kwargs'] as Map)['fields'] as List), isNot(contains('product_uom_id')));
      expect(package.name, 'PACK0007');
      expect(package.containerName, 'PALLET1');
      expect(package.packageTypeName, 'Box S');
      expect(package.contentCount, 2);
      expect(package.contents.first.uomName, 'Units');
    });

    test('Odoo 16 reads stock.quant.package, quant_ids and product_uom_id, no container', () async {
      serve(16);

      await PackageDetailService.fetch(3);

      expect(readCall()['model'], 'stock.quant.package');
      final asked = (readCall()['args'] as List)[1] as List;
      expect(asked, contains('quant_ids'));
      expect(asked, isNot(contains('contained_quant_ids')));
      expect(asked, isNot(contains('parent_package_id')));
      final quantCall = calls.firstWhere((c) => c['model'] == 'stock.quant');
      expect(((quantCall['kwargs'] as Map)['fields'] as List), contains('product_uom_id'));
    });

    test('a quant in a package inside this one says which', () async {
      serve(19);

      final package = await PackageDetailService.fetch(3);

      expect(package.contents[0].nestedPackageName, isNull); // in this package
      expect(package.contents[1].nestedPackageName, 'PACK0008');
    });

    test('lists the transfers Odoo\'s Package Transfers button lists', () async {
      serve(19);

      final package = await PackageDetailService.fetch(3);

      final domain = (calls
              .firstWhere((c) => c['model'] == 'stock.picking' && c['method'] == 'search_count')['args']
          as List)[0] as List;
      expect(domain, [
        '|',
        ['move_line_ids.result_package_id', '=', 3],
        ['move_line_ids.package_id', '=', 3],
      ]);
      expect(package.transferCount, 2);
      expect(package.transfers.map((t) => t.status), ['Ready', 'Done']);
      // A done transfer shows when it was done, a pending one when it is due.
      expect(package.transfers[1].date,
          DateTime.utc(2026, 10, 1, 11).toLocal());
    });

    test('an empty package reads without asking for any quants', () async {
      packageRow['contained_quant_ids'] = <int>[];
      packageRow['quant_ids'] = <int>[];
      serve(19);

      final package = await PackageDetailService.fetch(3);

      expect(package.contents, isEmpty);
      expect(package.contentCount, 0);
      expect(calls.where((c) => c['model'] == 'stock.quant'), isEmpty);
    });

    test('a package whose content cannot be read is an error, never "empty"', () async {
      serve(19, quantsFail: true);

      expect(PackageDetailService.fetch(3), throwsA(isA<Exception>()));
    });

    test('a failed transfers read still shows the package', () async {
      serve(19, transfersFail: true);

      final package = await PackageDetailService.fetch(3);

      expect(package.name, 'PACK0007');
      expect(package.transfers, isEmpty);
      expect(package.transferCount, 0);
    });

    test('a deleted package is "not found" (empty read and Odoo MissingError)', () async {
      serve(19);
      final original = PackageDetailService.callKw;
      PackageDetailService.callKw = (payload) async =>
          payload['method'] == 'read' ? <dynamic>[] : original(payload);
      await expectLater(
        PackageDetailService.fetch(3),
        throwsA(isA<RecordNotFoundException>()),
      );

      PackageDetailService.callKw = (payload) async => payload['method'] == 'read'
          ? throw Exception('data: {name: odoo.exceptions.MissingError}')
          : original(payload);
      await expectLater(
        PackageDetailService.fetch(3),
        throwsA(isA<RecordNotFoundException>()),
      );
    });

    test('with no network it fails at once, without a request', () async {
      serve(19);
      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');

      await expectLater(
        PackageDetailService.fetch(3),
        throwsA(isA<NoInternetException>()),
      );
      expect(calls, isEmpty);
    });
  });

  group('the package scan answer', () {
    test('both models are recognised, and the id read from either place', () {
      expect(MainMenuScanService.isPackageModel('stock.quant.package'), isTrue);
      expect(MainMenuScanService.isPackageModel('stock.package'), isTrue);
      expect(MainMenuScanService.isPackageModel('stock.lot'), isFalse);

      final action = MainMenuScanService.packageAction('stock.package', 3)['action']
          as Map;
      expect(MainMenuScanService.packageIdOfAction(action), 3);
      // Odoo's own answer carries both; either alone is enough.
      expect(MainMenuScanService.packageIdOfAction({'res_id': 5}), 5);
      expect(
        MainMenuScanService.packageIdOfAction({
          'context': {'active_id': 6},
        }),
        6,
      );
      expect(MainMenuScanService.packageIdOfAction({}), isNull);
    });
  });

  group('PackageDetailPage', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const PackageDetailPage(packageId: 3),
        ),
      );
    }

    testWidgets('shows the package, its content and its transfers', (tester) async {
      serve(19);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('PACK0007'), findsOneWidget);
      expect(find.text('Box S'), findsWidgets);
      expect(find.text('WH/Stock/Shelf 1'), findsOneWidget);
      expect(find.text('PALLET1'), findsOneWidget);
      expect(find.text('Content (2)'), findsOneWidget);
      expect(find.text('Office Chair'), findsOneWidget); // code stripped
      expect(find.text('Lot LOT-0001'), findsOneWidget);
      expect(find.text('4 Units'), findsOneWidget);
      expect(find.text('2.5 Units'), findsOneWidget);
      expect(find.text('in PACK0008'), findsOneWidget);
      expect(find.text('Package Transfers (2)'), findsOneWidget);
      expect(find.text('WH/OUT/00040'), findsOneWidget);
      expect(find.text('Ready'), findsOneWidget);
    });

    testWidgets('tapping a product in the content opens its details', (tester) async {
      serve(19);
      // The product screen that opens reads the product; not what is tested.
      ProductDetailService.callKw = (payload) async => throw Exception('not under test');
      addTearDown(() => ProductDetailService.callKw = (payload) =>
          throw StateError('ProductDetailService.callKw was not replaced'));
      await open(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Office Chair'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(ProductDetailPage), findsOneWidget);
    });

    testWidgets('an empty package says so', (tester) async {
      packageRow['contained_quant_ids'] = <int>[];
      packageRow['quant_ids'] = <int>[];
      serve(19);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Content (0)'), findsOneWidget);
      expect(find.text('This package is empty.'), findsOneWidget);
    });

    testWidgets('leaves out what an Odoo 16 server does not have', (tester) async {
      packageRow
        ..remove('parent_package_id')
        ..['owner_id'] = false;
      serve(16);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Container'), findsNothing);
      expect(find.text('Owner'), findsNothing);
    });

    testWidgets('a deleted package gets a "not found" screen', (tester) async {
      serve(19);
      final answer = PackageDetailService.callKw;
      PackageDetailService.callKw = (payload) async =>
          payload['method'] == 'read' ? <dynamic>[] : answer(payload);
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Package not found'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('offline says so and loads itself when the network returns', (tester) async {
      serve(19);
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
      expect(find.text('PACK0007'), findsOneWidget);
    });

    testWidgets('a failed refresh keeps the package on screen', (tester) async {
      serve(19);
      await open(tester);
      await tester.pumpAndSettle();

      DetailLoadGuard.ensureNetwork =
          () async => throw NoInternetException('No network connection.');
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      expect(find.text('PACK0007'), findsOneWidget);
      expect(find.textContaining('Showing the last details loaded'), findsOneWidget);
    });
  });
}
