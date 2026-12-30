import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/company/providers/company_provider.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/operations/pages/manufacture_detailed.dart';
import 'package:mobo_barcode/features/operations/pages/scrap_page.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../../../helpers/fake_odoo.dart';
import '../../../helpers/spinner.dart';

/// The Producing card and the Produce button while they work, on the real screen
/// against an in-memory Odoo that is held mid-call.
///
/// The card keeps its content while it is saved — a sheen sweeps over it and taps
/// wait — and Produce spins and cannot be pressed twice. Neither blanks the list.
void main() {
  late FakeOdoo odoo;
  late CountProvider provider;

  /// Held calls: complete the gate to let the server answer.
  Completer<void>? gate;

  /// Holds the order's own read, to look at the screen while it is loading.
  Completer<void>? readGate;

  /// How many rows the shared provider held before the screen was opened.
  var staleRows = 0;
  var validations = 0;

  FakeOdoo database({required double producing, String orderState = 'confirmed'}) {
    Map<String, dynamic> move(int id, int product, double demand) => {
      'id': id,
      'product_id': product,
      'product_uom_qty': demand,
      'unit_factor': demand / 4,
      'manual_consumption': false,
      'reserved_availability': demand,
      'product_uom': 1,
      'state': 'confirmed',
      'location_id': 4,
      'location_dest_id': 8,
      'has_tracking': 'none',
      'move_line_ids': [],
    };

    return FakeOdoo(
      relations: const {
        'stock.move.product_id': 'product.product',
        'stock.move.location_id': 'stock.location',
        'stock.move.location_dest_id': 'stock.location',
        'stock.move.product_uom': 'uom.uom',
        'stock.move.line.move_id': 'stock.move',
        'stock.move.line.product_id': 'product.product',
        'mrp.production.product_id': 'product.product',
      },
      methods: {
        'mrp.production.button_mark_done': (args, kwargs) {
          validations++;
          odoo.tables['mrp.production']!.first['state'] = 'done';
          return true;
        },
      },
      tables: {
        'stock.location': [
          {'id': 4, 'display_name': 'WH/Stock'},
          {'id': 8, 'display_name': 'Production'},
        ],
        'uom.uom': [
          {'id': 1, 'name': 'Units', 'rounding': 0.01},
        ],
        'product.product': [
          {'id': 11, 'display_name': '[FRAME] Frame', 'barcode': '1', 'tracking': 'none', 'uom_id': 1},
          {'id': 20, 'display_name': '[CAB] Large Cabinet', 'barcode': '3', 'tracking': 'none', 'uom_id': 1},
        ],
        'mrp.production': [
          {
            'id': 5,
            'name': 'WH/MO/00011',
            'state': orderState,
            'product_id': 20,
            'product_qty': 4.0,
            'qty_producing': producing,
            'qty_produced': 0.0,
            'use_auto_consume_components_lots': false,
            'move_raw_ids': [101],
            'move_finished_ids': [103],
            'move_byproduct_ids': <int>[],
            'lot_producing_id': false,
          },
        ],
        'stock.move': [move(101, 11, 4), move(103, 20, 4)],
        'stock.move.line': <Map<String, dynamic>>[],
      },
    );
  }

  Future<void> open(
    WidgetTester tester, {
    required double producing,
    // Another order's rows left in the shared provider by an earlier visit.
    bool prefill = false,
    // Keep the order from loading, to see the screen while it waits.
    bool holdLoad = false,
    String listState = 'confirmed',
    // The order's own state, as the server holds it.
    String orderState = 'confirmed',
    // Frames to run after the first one; zero stops on the very first frame,
    // before the screen's own load has been started.
    int frames = 20,
  }) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    odoo = database(producing: producing, orderState: orderState);
    gate = null;
    readGate = null;
    validations = 0;
    OdooCompat.debugCurrent = const OdooCompat(16);

    // The server answers at once, except while the gate is shut.
    Future<dynamic> call(Map<String, dynamic> payload) async {
      final held = gate;
      final isWrite = payload['model'] == 'mrp.production' &&
          (payload['method'] == 'write' || payload['method'] == 'button_mark_done');
      if (held != null && isWrite) await held.future;
      final readHeld = readGate;
      if (readHeld != null &&
          payload['model'] == 'mrp.production' &&
          payload['method'] == 'read') {
        await readHeld.future;
      }
      return odoo.call(payload);
    }

    CountProvider.callKw = call;
    CountInventoryService.callKw = call;
    OperationsService.callKw = call;
    provider = CountProvider(CountInventoryService());
    if (prefill) await tester.runAsync(() => provider.load(5));
    staleRows = provider.items.length;
    if (holdLoad) readGate = Completer<void>();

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
                      builder: (_) => ManufactureScreen(
                        moId: 5,
                        moName: 'WH/MO/00011',
                        pickingTypeId: 3,
                        pickingState: listState,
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
    // The order loads from the in-memory server.
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  tearDown(() {
    OdooCompat.debugCurrent = null;
    CountProvider.callKw = OdooSessionManager.callKwWithCompany;
    CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
    OperationsService.callKw = OdooSessionManager.callKwWithCompany;
  });

  Finder sheen() => find.descendant(
    of: find.byKey(const Key('producing-card')),
    matching: find.byType(Shimmer),
  );

  /// A tap on the stepper: its haptic tick is awaited before the save starts.
  Future<void> tapStepper(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('producing-plus')), warnIfMissed: false);
    // Real time, with room to spare: under a busy full run 50ms was not always enough.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> settle(WidgetTester tester, [int ms = 600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('the Producing card shows with the stepper, and nothing shimmers at rest',
      (tester) async {
    await open(tester, producing: 1);

    expect(find.byKey(const Key('producing-card')), findsOneWidget);
    expect(find.byKey(const Key('producing-plus')), findsOneWidget);
    expect(sheen(), findsNothing);
    expect(find.text('Produce'), findsOneWidget);
  });

  testWidgets('a stepper tap puts a sheen on the card, holds taps, keeps the list',
      (tester) async {
    await open(tester, producing: 1);
    final rowsBefore = provider.items.length;
    gate = Completer<void>();

    await tapStepper(tester);
    await tester.pump(const Duration(milliseconds: 150));

    // While the server has not answered:
    expect(sheen(), findsOneWidget, reason: 'the card shows its sheen');
    expect(provider.isSavingProducing, isTrue);
    expect(find.text('Large Cabinet'), findsOneWidget,
        reason: 'the card keeps its content');
    expect(provider.isLoading, isFalse, reason: 'the screen is not blanked');
    expect(provider.pendingCards, 0,
        reason: 'nothing is being added to the component list');
    expect(provider.items.length, rowsBefore);

    gate!.complete();
    await settle(tester);

    expect(sheen(), findsNothing);
    expect(provider.isSavingProducing, isFalse);
    expect(provider.producingProd!.quantity, 2);
  });

  testWidgets('a second tap while saving is ignored', (tester) async {
    await open(tester, producing: 1);
    gate = Completer<void>();

    await tapStepper(tester);
    await tapStepper(tester);

    gate!.complete();
    await settle(tester);

    expect(provider.producingProd!.quantity, 2, reason: 'one step, not two');
  });

  testWidgets('Produce spins, shows "Producing...", and cannot be pressed twice',
      (tester) async {
    await open(tester, producing: 4);
    gate = Completer<void>();

    await tester.tap(find.byKey(const Key('produce')));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Producing...'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('produce')),
        matching: findSpinner(),
      ),
      findsOneWidget,
    );
    expect(sheen(), findsOneWidget, reason: 'the Producing card shimmers too');
    // Neither bar button can be pressed.
    expect(
      tester.widget<ElevatedButton>(find.byKey(const Key('produce'))).onPressed,
      isNull,
    );
    expect(
      tester.widget<OutlinedButton>(find.byKey(const Key('add-component'))).onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('produce')), warnIfMissed: false);
    gate!.complete();
    await settle(tester, 1000);

    expect(validations, 1, reason: 'validated once, however often it was tapped');
  });

  testWidgets('a failed Produce releases the button and the card',
      (tester) async {
    await open(tester, producing: 4);
    // The server refuses.
    OperationsService.callKw = (payload) async {
      if (payload['method'] == 'button_mark_done') {
        throw Exception('Odoo said no');
      }
      return odoo.call(payload);
    };

    await tester.tap(find.byKey(const Key('produce')));
    await settle(tester);

    expect(find.text('Produce'), findsOneWidget);
    expect(find.text('Producing...'), findsNothing);
    expect(sheen(), findsNothing);
    expect(
      tester.widget<ElevatedButton>(find.byKey(const Key('produce'))).onPressed,
      isNotNull,
    );
  });

  group('while the order loads', () {
    testWidgets('on the very first frame it shows loading — not empty, nor '
        'another order\'s rows', (tester) async {
      // Stop on the first frame: the shared provider still holds an earlier visit's
      // rows, and the screen has not yet asked for its own.
      await open(tester, producing: 2, prefill: true, holdLoad: true, frames: 0);

      expect(staleRows, greaterThan(0), reason: 'there were stale rows to show');
      // Step frame by frame to the one on which the screen first exists — the
      // screen's own load starts only after that frame, so this is exactly what the
      // operator would see first.
      for (var i = 0;
          i < 10 && find.byType(ManufactureScreen).evaluate().isEmpty;
          i++) {
        await tester.pump(Duration.zero);
      }
      expect(find.byType(ManufactureScreen), findsOneWidget,
          reason: 'the screen is built on this frame');
      expect(find.text('[FRAME]'), findsNothing);
      expect(find.textContaining('no components'), findsNothing);
      expect(find.byKey(const Key('producing-card')), findsNothing);
      expect(find.byType(Shimmer), findsOneWidget, reason: 'the loading shimmer');
    });

    testWidgets('the title is the order\'s reference from the first frame',
        (tester) async {
      await open(tester, producing: 2, holdLoad: true);

      expect(find.text('WH/MO/00011'), findsOneWidget);
    });

    testWidgets('the bar is there, so nothing jumps, but Produce waits',
        (tester) async {
      await open(tester, producing: 2, holdLoad: true);

      expect(find.byKey(const Key('produce')), findsOneWidget);
      expect(
        tester.widget<ElevatedButton>(find.byKey(const Key('produce'))).onPressed,
        isNull,
      );
      expect(
        tester.widget<OutlinedButton>(find.byKey(const Key('add-component'))).onPressed,
        isNull,
      );
    });

    testWidgets('then the data replaces it', (tester) async {
      await open(tester, producing: 2, holdLoad: true);

      readGate!.complete();
      await settle(tester);

      expect(find.byKey(const Key('producing-card')), findsOneWidget);
      expect(find.text('[FRAME]'), findsOneWidget);
      expect(find.byType(Shimmer), findsNothing);
      expect(
        tester.widget<ElevatedButton>(find.byKey(const Key('produce'))).onPressed,
        isNotNull,
      );
    });

    testWidgets('an order opened as done has no bar even before it loads',
        (tester) async {
      await open(tester, producing: 2, holdLoad: true, listState: 'done');

      expect(find.byKey(const Key('produce')), findsNothing);
      expect(find.byType(Shimmer), findsOneWidget);
    });
  });

  // The screen has no Scrap button: Scrap opens from its command barcode. These
  // describe the button for when one is added.
  group('the Scrap action', skip: 'Scrap opens from its barcode only', () {
    final scrapAction = find.byKey(const Key('open-scrap'));

    for (final state in ['confirmed', 'progress', 'to_close', 'done']) {
      testWidgets('is offered on an order that is $state', (tester) async {
        await open(tester, producing: 1, orderState: state, listState: state);

        expect(scrapAction, findsOneWidget);
      });
    }

    for (final state in ['draft', 'cancel']) {
      testWidgets('is not offered on an order that is $state — Odoo\'s canScrap',
          (tester) async {
        await open(tester, producing: 1, orderState: state, listState: state);

        expect(scrapAction, findsNothing);
      });
    }

    testWidgets('is not there while the order is still loading', (tester) async {
      await open(tester, producing: 1, holdLoad: true);

      expect(scrapAction, findsNothing);

      readGate!.complete();
      await settle(tester);
      expect(scrapAction, findsOneWidget);
    });

    testWidgets('opens the Scrap screen with the order\'s components while it is open',
        (tester) async {
      await open(tester, producing: 1);

      await tester.tap(scrapAction);
      await settle(tester, 500);

      final page = tester.widget<ScrapPage>(find.byType(ScrapPage));
      expect(page.id, 5);
      expect(page.moName, 'WH/MO/00011');
      expect(page.productid, [11], reason: 'its component, not the finished product');
    });

    testWidgets('opens it with what the order made once it is done', (tester) async {
      await open(tester, producing: 1, orderState: 'done', listState: 'done');

      await tester.tap(scrapAction);
      await settle(tester, 500);

      final page = tester.widget<ScrapPage>(find.byType(ScrapPage));
      expect(page.productid, contains(20), reason: 'the finished product');
      expect(page.productid, isNot(contains(11)), reason: 'not the components');
    });

    testWidgets('the order is reloaded when something was scrapped', (tester) async {
      await open(tester, producing: 1);
      await tester.tap(scrapAction);
      await settle(tester, 500);
      final readsBefore = odoo.calls
          .where((c) => c['model'] == 'mrp.production' && c['method'] == 'read')
          .length;

      Navigator.of(tester.element(find.byType(ScrapPage))).pop(true);
      await settle(tester, 1500);

      final readsAfter = odoo.calls
          .where((c) => c['model'] == 'mrp.production' && c['method'] == 'read')
          .length;
      expect(readsAfter, greaterThan(readsBefore), reason: 'brought up to date');
      expect(find.byType(ScrapPage), findsNothing);
      expect(find.byKey(const Key('producing-card')), findsOneWidget,
          reason: 'on the order again, not on the list');
    });

    testWidgets('and not when nothing was', (tester) async {
      await open(tester, producing: 1);
      await tester.tap(scrapAction);
      await settle(tester, 500);
      final readsBefore = odoo.calls
          .where((c) => c['model'] == 'mrp.production' && c['method'] == 'read')
          .length;

      Navigator.of(tester.element(find.byType(ScrapPage))).pop();
      await settle(tester, 1500);

      final readsAfter = odoo.calls
          .where((c) => c['model'] == 'mrp.production' && c['method'] == 'read')
          .length;
      expect(readsAfter, readsBefore);
    });
  });
}
