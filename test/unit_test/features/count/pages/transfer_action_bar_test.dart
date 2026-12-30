import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/company/providers/company_provider.dart';
import 'package:mobo_barcode/features/count/pages/count_inventory_page.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/scan/services/main_menu_scan_service.dart';
import 'package:mobo_barcode/features/count/widgets/line_form/operation_line_sheet.dart';
import 'package:mobo_barcode/features/count/widgets/inventory_item_widget.dart';
import 'package:mobo_barcode/shared/widgets/navigation/app_back_button.dart';
import 'package:mobo_barcode/shared/widgets/navigation/app_bottom_nav.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mocktail/mocktail.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../services/mock_count_services.dart';

/// The transfer screen: Put in Pack and Validate side by side in a bar fixed to the
/// foot of the screen, not stacked at the end of the scrolling list.
void main() {
  late MockCountServices service;
  late CountProvider provider;

  Map<String, dynamic> line(int id, String name, {bool picked = true}) => {
    'id': id,
    'product_id': [id, name],
    'quantity': 2,
    'picked': picked,
    'move_id': [id, 'move'],
  };

  void stubTransfer({
    String state = 'assigned',
    bool packing = true,
    List<Map<String, dynamic>>? lines,
  }) {
    when(() => service.isPackingEnabled()).thenAnswer((_) async => packing);
    when(() => service.fetchPickingDetails(pickingId: 7)).thenAnswer(
      (_) async => {
        'state': state,
        'location_id': [4, 'WH/Stock'],
        'location_dest_id': [9, 'Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(
        pickingId: 7,
        isBatch: any(named: 'isBatch'),
      ),
    ).thenAnswer(
      (_) async => lines ?? [line(1, 'Office Chair'), line(2, 'Drawer Black')],
    );
    when(
      () => service.fetchMovesWithoutLines(
        pickingId: 7,
        isBatch: any(named: 'isBatch'),
      ),
    ).thenAnswer((_) async => []);
  }

  Future<void> open(WidgetTester tester, {bool countMode = false}) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    OdooCompat.debugCurrent = const OdooCompat(18);
    provider = CountProvider(service);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CountProvider>.value(value: provider),
          ChangeNotifierProvider<CompanyProvider>(
            create: (_) => CompanyProvider(),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme.copyWith(
            splashFactory: InkRipple.splashFactory,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => countMode
                          ? const CountInventoryPage()
                          : const CountInventoryPage(
                              pickingId: 7,
                              pickingName: 'WH/IN/00002',
                            ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  setUp(() => service = MockCountServices());
  tearDown(() => OdooCompat.debugCurrent = null);

  Finder inList(Finder f) =>
      find.descendant(of: find.byType(ListView), matching: f);

  testWidgets('Put in Pack and Validate share one row at the foot of the screen',
      (tester) async {
    stubTransfer();
    await open(tester);

    expect(find.byKey(const Key('put-in-pack')), findsOneWidget);
    expect(find.byKey(const Key('validate')), findsOneWidget);
    expect(
      tester.getCenter(find.byKey(const Key('put-in-pack'))).dy,
      tester.getCenter(find.byKey(const Key('validate'))).dy,
    );
    expect(
      tester.getRect(find.byKey(const Key('put-in-pack'))).right,
      lessThan(tester.getRect(find.byKey(const Key('validate'))).left),
    );
    expect(tester.getBottomLeft(find.byKey(const Key('validate'))).dy,
        greaterThan(900 - 90));
  });

  testWidgets('they are not part of the scrolling list', (tester) async {
    stubTransfer();
    await open(tester);

    expect(inList(find.text('Validate')), findsNothing);
    expect(inList(find.text('Put in Pack')), findsNothing);
    expect(find.text('Office Chair'), findsOneWidget);
  });

  testWidgets('without packing enabled, Validate is alone in the bar',
      (tester) async {
    stubTransfer(packing: false);
    await open(tester);

    expect(find.byKey(const Key('put-in-pack')), findsNothing);
    expect(find.byKey(const Key('validate')), findsOneWidget);
  });

  testWidgets('a done transfer has no bar', (tester) async {
    stubTransfer(state: 'done');
    await open(tester);
    // The done view has an existing row that overflows by a few pixels in the
    // test font, which is wider than the real one.
    tester.takeException();

    expect(find.byKey(const Key('validate')), findsNothing);
    expect(find.byKey(const Key('put-in-pack')), findsNothing);
  });

  testWidgets(
      'after Return the screen is the return: its name in the title, and '
      'Validate acts on it', (tester) async {
    stubTransfer(state: 'done');
    // The return Odoo makes of picking 7 is picking 8.
    when(() => service.fetchPickingDetails(pickingId: 8)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [9, 'Customers'],
        'location_dest_id': [4, 'WH/Stock'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(
        pickingId: 8,
        isBatch: any(named: 'isBatch'),
      ),
    ).thenAnswer((_) async => [line(3, 'Office Chair')]);
    when(
      () => service.fetchMovesWithoutLines(
        pickingId: 8,
        isBatch: any(named: 'isBatch'),
      ),
    ).thenAnswer((_) async => []);

    final validated = <int>[];
    when(
      () => service.validatePicking(
        pickingId: any(named: 'pickingId'),
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenAnswer((call) async {
      validated.add(call.namedArguments[#pickingId] as int);
    });

    Future<dynamic> odoo(Map<String, dynamic> payload) async {
      switch ('${payload['model']}.${payload['method']}') {
        case 'stock.picking.read':
          final fields = (payload['args'] as List)[1] as List;
          return fields.contains('state')
              ? [
                  {'id': 7, 'state': 'done'},
                ]
              : [
                  {'id': 8, 'display_name': 'WH/OUT/00002'},
                ];
        case 'stock.return.picking.create':
          return [9];
        case 'stock.return.picking.action_create_returns_all':
          return {'res_model': 'stock.picking', 'res_id': 8};
      }
      return true;
    }

    CountInventoryService.callKw = odoo;
    MainMenuScanService.callKw = odoo;
    addTearDown(() {
      CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
      MainMenuScanService.callKw = OdooSessionManager.callKwWithCompany;
    });

    await open(tester);
    // The done view has an existing row that overflows by a few pixels in the
    // test font, which is wider than the real one.
    tester.takeException();
    expect(find.text('WH/IN/00002'), findsOneWidget);

    await tester.tap(find.byKey(const Key('return-picking')));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // The title is the return's, not the transfer it was made from.
    expect(find.text('WH/OUT/00002'), findsOneWidget);
    expect(find.text('WH/IN/00002'), findsNothing);

    // And Validate is the return's: the done transfer cannot be validated again.
    await tester.tap(find.byKey(const Key('validate')));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(validated, [8]);
  });

  testWidgets('an empty transfer has no bar', (tester) async {
    stubTransfer(lines: []);
    await open(tester);

    expect(find.byKey(const Key('validate')), findsNothing);
  });

  testWidgets('Validate spins while it runs and cannot be pressed twice',
      (tester) async {
    stubTransfer();
    final gate = Completer<void>();
    var validations = 0;
    when(
      () => service.validatePicking(
        pickingId: 7,
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenAnswer((_) async {
      validations++;
      await gate.future;
    });
    await open(tester);

    await tester.tap(find.byKey(const Key('validate')));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Validating...'), findsOneWidget);
    expect(
      tester.widget<ElevatedButton>(find.byKey(const Key('validate'))).onPressed,
      isNull,
    );
    expect(
      tester.widget<OutlinedButton>(find.byKey(const Key('put-in-pack'))).onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('validate')), warnIfMissed: false);

    gate.complete();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(validations, 1);
  });

  testWidgets('through a whole validation both buttons and the rows stay put',
      (tester) async {
    stubTransfer();
    final gate = Completer<void>();
    when(
      () => service.validatePicking(
        pickingId: 7,
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenAnswer((_) => gate.future);
    await open(tester);
    final pack = tester.getRect(find.byKey(const Key('put-in-pack')));
    final validate = tester.getRect(find.byKey(const Key('validate')));

    void expectSteady(String when) {
      expect(find.byKey(const Key('put-in-pack')), findsOneWidget,
          reason: '$when: Put in Pack is still in the bar');
      // Compared by size and height: once the screen starts to leave it slides
      // sideways, which is not what is under test.
      final packNow = tester.getRect(find.byKey(const Key('put-in-pack')));
      final validateNow = tester.getRect(find.byKey(const Key('validate')));
      expect([packNow.size, packNow.top], [pack.size, pack.top],
          reason: '$when: Put in Pack has not moved or changed size');
      expect([validateNow.size, validateNow.top], [validate.size, validate.top],
          reason: '$when: Validate has not taken over the bar');
      expect(find.byType(Shimmer), findsNothing,
          reason: '$when: the list is not swapped for a shimmer');
      expect(find.text('Office Chair'), findsOneWidget,
          reason: '$when: the rows are still on screen');
    }

    await tester.tap(find.byKey(const Key('validate')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      expectSteady('while Odoo validates (frame $i)');
    }
    expect(find.text('Validating...'), findsOneWidget);

    gate.complete();
    // The success path awaits a haptic tick, which needs real time.
    for (var i = 0; i < 14; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(CountInventoryPage).evaluate().isEmpty) break;
      if (find.byKey(const Key('validate')).evaluate().isEmpty) break;
      expectSteady('after Odoo answered (frame $i)');
      expect(find.text('Validating...'), findsOneWidget,
          reason: 'frame $i: still spinning, not back to a Validate button');
      expect(find.text('Validate'), findsNothing);
    }
  });

  testWidgets('the screen leaves with Validate still spinning', (tester) async {
    stubTransfer();
    when(
      () => service.validatePicking(
        pickingId: 7,
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenAnswer((_) async {});
    await open(tester);

    await tester.tap(find.byKey(const Key('validate')));
    var sawValidateAgain = false;
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('Validate').evaluate().isNotEmpty &&
          find.byType(CountInventoryPage).evaluate().isNotEmpty &&
          find.text('Validating...').evaluate().isEmpty) {
        sawValidateAgain = true;
      }
    }

    expect(find.byType(CountInventoryPage), findsNothing, reason: 'it left');
    expect(sawValidateAgain, isFalse,
        reason: 'the button turned back into Validate while the screen slid away');
  });

  testWidgets('a failed validation releases the bar', (tester) async {
    stubTransfer();
    when(
      () => service.validatePicking(
        pickingId: 7,
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenThrow(Exception('Odoo said no'));
    await open(tester);

    await tester.tap(find.byKey(const Key('validate')));
    // The failure path awaits a haptic tick, which needs real time.
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Validate'), findsOneWidget);
    expect(find.text('Validating...'), findsNothing);
  });

  /// Odoo's refusal as `odoo_rpc` throws it: the sentence inside the whole error
  /// map — the text the operator used to be shown.
  const refusal = 'You cannot validate a transfer if no quantities are '
      'reserved nor done.';
  final refused = OdooException(
    '{code: 0, message: Odoo Server Error, data: {name: '
    'odoo.exceptions.UserError, message: $refusal, arguments: [$refusal], '
    'context: {}, debug: Traceback (most recent call last):\n  File '
    '"/odoo/http.py", line 1, in _call\nodoo.exceptions.UserError: $refusal}}',
  );

  Future<void> settle(WidgetTester tester) async {
    // The failure path awaits a haptic tick, which needs real time.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('a refused validation says why, not the raw error', (tester) async {
    stubTransfer();
    when(
      () => service.validatePicking(
        pickingId: 7,
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenThrow(refused);
    await open(tester);

    await tester.tap(find.byKey(const Key('validate')));
    await settle(tester);

    expect(find.text(refusal), findsOneWidget);
    expect(find.textContaining('OdooException'), findsNothing);
    expect(find.textContaining('Odoo Server Error'), findsNothing);
  });

  testWidgets(
      'Validate Anyway on unfulfilled items says why it was refused, not the '
      'raw error', (tester) async {
    stubTransfer(lines: [line(1, 'Office Chair', picked: false)]);
    when(
      () => service.validatePicking(
        pickingId: 7,
        companyId: any(named: 'companyId'),
        skipBackorder: any(named: 'skipBackorder'),
        barcodeTrigger: any(named: 'barcodeTrigger'),
      ),
    ).thenThrow(refused);
    await open(tester);

    await tester.tap(find.byKey(const Key('validate')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Unfulfilled Items'), findsOneWidget);
    await tester.tap(find.text('Validate Anyway'));
    await settle(tester);

    expect(find.text(refusal), findsOneWidget);
    expect(find.textContaining('OdooException'), findsNothing);
    expect(find.textContaining('Failed to validate'), findsNothing);
  });

  group('where Add and Validate are', () {
    testWidgets('the app bar has Add, and no validate tick', (tester) async {
      stubTransfer();
      await open(tester);

      final appBar = find.byType(AppBar);
      expect(
        find.descendant(of: appBar, matching: find.byKey(const Key('add-product'))),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('add-product')),
          matching: find.byType(HugeIcon),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.check_circle_outline), findsNothing,
          reason: 'Validate is in the bar at the foot of the screen');
      expect(find.byTooltip('Validate Picking'), findsNothing);
    });

    testWidgets('the camera toggle is still there beside it', (tester) async {
      stubTransfer();
      await open(tester);

      expect(find.byTooltip('Toggle Camera Scanner'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byTooltip('Toggle Camera Scanner')).dx,
        lessThan(tester.getTopLeft(find.byKey(const Key('add-product'))).dx),
      );
    });

    testWidgets('no Add text button anywhere in the body', (tester) async {
      stubTransfer();
      await open(tester);

      expect(find.text('Add'), findsNothing);
    });

    testWidgets('Add opens the add-product sheet', (tester) async {
      stubTransfer();
      await open(tester);

      await tester.tap(find.byKey(const Key('add-product')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      tester.takeException();

      expect(find.byType(OperationLineSheet), findsOneWidget);
    });

    testWidgets('a done transfer has no Add', (tester) async {
      stubTransfer(state: 'done');
      await open(tester);
      tester.takeException();

      expect(find.byKey(const Key('add-product')), findsNothing);
    });

    testWidgets('the app bar title and back arrow are untouched', (tester) async {
      stubTransfer();
      await open(tester);

      expect(find.text('WH/IN/00002'), findsOneWidget);
      expect(find.byType(AppBackButton), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back_ios), findsNothing);
    });
  });

  group('the inventory count', () {
    setUp(() {
      when(() => service.fetchInventoryCounts(companyId: 1)).thenAnswer(
        (_) async => [
          {'id': 1, 'name': 'Product A', 'barcode': '1'},
          {'id': 2, 'name': 'Product B', 'barcode': '2'},
        ],
      );
    });

    testWidgets('Add is a compact button above, Validate a full row below',
        (tester) async {
      await open(tester, countMode: true);

      final add = find.byKey(const Key('add-product'));
      final validate = find.byKey(const Key('validate'));
      expect(inList(add), findsOneWidget);
      expect(inList(validate), findsOneWidget);
      expect(
        tester.getRect(validate).top,
        greaterThan(tester.getRect(add).bottom),
      );
      expect(tester.getRect(add).width,
          lessThan(tester.getRect(validate).width));
      expect(tester.getRect(add).right,
          closeTo(tester.getRect(validate).right, 1),
          reason: 'Add at the right');
      expect(find.byType(AppBar), findsNothing, reason: 'the host owns the app bar');
    });

    testWidgets('nothing is fixed to the foot of the screen', (tester) async {
      await open(tester, countMode: true);

      final page = find.descendant(
        of: find.byType(CountInventoryPage),
        matching: find.byType(Scaffold),
      );
      expect(tester.widget<Scaffold>(page).bottomNavigationBar, isNull);
      expect(find.byKey(const Key('put-in-pack')), findsNothing);
    });

    testWidgets('Add comes before the products and Validate after them',
        (tester) async {
      await open(tester, countMode: true);

      expect(
        tester.getRect(find.byKey(const Key('add-product'))).bottom,
        lessThanOrEqualTo(
            tester.getRect(find.byType(InventoryItemWidget).first).top),
      );
      expect(
        tester.getRect(find.byKey(const Key('validate'))).top,
        greaterThan(tester.getRect(find.byType(InventoryItemWidget).last).bottom),
      );
    });
  });

  group('hosted above the app\'s bottom navigation', () {
    var scans = 0;

    /// The inventory count as the host shows it: a tab body over the navigation,
    /// whose round scan button rises 40px into the space above the bar.
    Future<void> hosted(WidgetTester tester, {int products = 1}) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      scans = 0;
      OdooCompat.debugCurrent = const OdooCompat(18);
      when(() => service.fetchInventoryCounts(companyId: 1)).thenAnswer(
        (_) async => [
          for (var i = 1; i <= products; i++)
            {'id': i, 'name': 'Product $i', 'barcode': '$i'},
        ],
      );
      provider = CountProvider(service);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CountProvider>.value(value: provider),
            ChangeNotifierProvider<CompanyProvider>(
              create: (_) => CompanyProvider(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme.copyWith(
              splashFactory: InkRipple.splashFactory,
            ),
            home: Scaffold(
              body: const CountInventoryPage(),
              bottomNavigationBar: SafeArea(
                top: false,
                child: AppBottomNav(
                  currentIndex: 2,
                  onTabSelected: (_) {},
                  onScanPressed: () => scans++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// Everything the scan button covers: its 90px halo, centred on the button.
    Rect scanReach(WidgetTester tester) => Rect.fromCenter(
      center: tester.getCenter(find.byIcon(Icons.qr_code_scanner)),
      width: 90,
      height: 90,
    );

    testWidgets('the buttons stay clear of the scan button', (tester) async {
      await hosted(tester);

      final reach = scanReach(tester);
      for (final key in ['add-product', 'validate']) {
        final button = tester.getRect(find.byKey(Key(key)));
        expect(button.overlaps(reach), isFalse,
            reason: '$key at $button runs into the scan button at $reach');
      }
    });

    testWidgets('a tap on Validate reaches Validate, not the scan button',
        (tester) async {
      await hosted(tester);

      expect(find.byKey(const Key('validate')).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const Key('validate')));

      expect(scans, 0);
    });

    testWidgets('both buttons are fully on screen, Add above Validate',
        (tester) async {
      await hosted(tester);

      final add = tester.getRect(find.byKey(const Key('add-product')));
      final validate = tester.getRect(find.byKey(const Key('validate')));
      expect(validate.top, greaterThan(add.bottom));
      expect(add.right, closeTo(validate.right, 1));
      expect(validate.right, lessThanOrEqualTo(400));
      expect(find.byKey(const Key('validate')).hitTestable(), findsOneWidget);
    });

    testWidgets('the page draws no bar over the navigation', (tester) async {
      await hosted(tester);

      final page = find.descendant(
        of: find.byType(CountInventoryPage),
        matching: find.byType(Scaffold),
      );
      expect(tester.widget<Scaffold>(page).bottomNavigationBar, isNull);
    });

    testWidgets('at the end of a long list Validate is still clear of the scan button',
        (tester) async {
      await hosted(tester, products: 9);

      for (var i = 0; i < 4; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -5000));
        await tester.pump(const Duration(milliseconds: 600));
        // Ahem is wider than the real font and overflows some rows.
        tester.takeException();
      }

      final validate = find.byKey(const Key('validate'));
      expect(validate, findsOneWidget);
      expect(tester.getRect(validate).overlaps(scanReach(tester)), isFalse);
      expect(validate.hitTestable(), findsOneWidget);
      await tester.tap(validate);
      expect(scans, 0);
    });
  });
}
