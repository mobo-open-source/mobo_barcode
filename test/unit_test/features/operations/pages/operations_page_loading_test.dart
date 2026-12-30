import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/company/providers/company_provider.dart';
import 'package:mobo_barcode/features/operations/pages/operation_pickings_page.dart';
import 'package:mobo_barcode/features/operations/pages/operations_page.dart';
import 'package:mobo_barcode/features/operations/providers/operations_provider.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:mobo_barcode/features/operations/widgets/empty_operations_state.dart';
import 'package:mobo_barcode/features/operations/widgets/operation_card.dart';
import 'package:mobo_barcode/shared/widgets/navigation/app_back_button.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../../../helpers/fake_odoo.dart';

/// The Operations screen: a loading state first, then the data — never the empty
/// state before the first answer, and never the list dropped for the shimmer when
/// the tab is visited again.
void main() {
  late FakeOdoo odoo;
  Completer<void>? gate;

  Map<String, dynamic> type(int id, String name, {String code = 'incoming'}) => {
    'id': id,
    'name': name,
    'display_name': 'WH: $name',
    'code': code,
    'sequence': id,
    'warehouse_id': [1, 'YourCompany'],
  };

  void seed({int ready = 0}) {
    odoo = FakeOdoo(
      tables: {
        'stock.picking.type': [
          type(1, 'Receipts'),
          type(2, 'Internal Transfers', code: 'internal'),
          type(3, 'Delivery Orders', code: 'outgoing'),
        ],
        'stock.picking': [
          for (var i = 0; i < ready; i++)
            {'id': 100 + i, 'picking_type_id': 1, 'state': 'assigned'},
        ],
        'mrp.production': <Map<String, dynamic>>[],
      },
      relations: {'stock.picking.picking_type_id': 'stock.picking.type'},
    );
  }

  setUp(() {
    gate = null;
    seed(ready: 5);
    OperationsService.callKw = (payload) async {
      final held = gate;
      if (held != null) await held.future;
      return odoo.call(payload);
    };
  });

  tearDown(() {
    OperationsService.callKw = OdooSessionManager.callKwWithCompany;
  });

  Future<void> show(
    WidgetTester tester,
    OperationsProvider provider, {
    Size size = const Size(400, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<OperationsProvider>.value(value: provider),
          ChangeNotifierProvider<CompanyProvider>(
            create: (_) => CompanyProvider(),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: OperationsPage()),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester, [int ms = 600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  final cards = find.byType(OperationCard);

  group('a first visit', () {
    testWidgets('the very first frame is a loading state, not the empty one',
        (tester) async {
      gate = Completer<void>();
      // Built the way the screen finds it before its own load has started.
      await show(tester, OperationsProvider());

      expect(find.byType(Shimmer), findsOneWidget);
      expect(find.byType(EmptyOperationsState), findsNothing);
      expect(cards, findsNothing);

      gate!.complete();
      await settle(tester);
    });

    testWidgets('loading, then the data — and nothing in between', (tester) async {
      gate = Completer<void>();
      await show(tester, OperationsProvider());
      await tester.pump();
      await settle(tester, 200);

      expect(find.byType(Shimmer), findsOneWidget);
      expect(find.byType(EmptyOperationsState), findsNothing);

      gate!.complete();
      await settle(tester);

      expect(cards, findsNWidgets(3));
      expect(find.byType(Shimmer), findsNothing);
      expect(find.byType(EmptyOperationsState), findsNothing);
      expect(find.text('5'), findsOneWidget, reason: 'the count came with the card');
    });

    testWidgets('the placeholders are as tall as the cards, with the same gaps',
        (tester) async {
      gate = Completer<void>();
      await show(tester, OperationsProvider());
      await settle(tester, 200);

      final placeholders = find.descendant(
        of: find.byType(Shimmer),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.decoration is BoxDecoration,
        ),
      );
      final first = tester.getRect(placeholders.at(0));
      final second = tester.getRect(placeholders.at(1));
      // A card's height, and the 8 + 4 between one card and the next.
      expect(first.height, OperationCard.height + 12);
      expect(second.top - first.top, OperationCard.height + 12);
      expect(first.left, 16);
      expect(first.top, 16, reason: 'where the first card will be');

      gate!.complete();
      await settle(tester);
    });

    testWidgets('a failure shows the error, not a blank list', (tester) async {
      OperationsService.callKw = (_) async => throw Exception('offline');
      await show(tester, OperationsProvider());
      await settle(tester);

      expect(find.byType(Shimmer), findsNothing);
      expect(cards, findsNothing);
      expect(find.byType(EmptyOperationsState), findsNothing);
    });

    testWidgets('a company with no operations says so, after loading',
        (tester) async {
      odoo = FakeOdoo(
        tables: {
          'stock.picking.type': <Map<String, dynamic>>[],
          'stock.picking': <Map<String, dynamic>>[],
          'mrp.production': <Map<String, dynamic>>[],
        },
      );
      await show(tester, OperationsProvider());
      await settle(tester);

      expect(find.byType(EmptyOperationsState), findsOneWidget);
    });
  });

  group('coming back to the tab', () {
    /// A provider that has already loaded, as the app's has by the time the tab
    /// is opened.
    Future<OperationsProvider> loaded() async {
      final provider = OperationsProvider();
      await provider.loadPickingTypes();
      return provider;
    }

    testWidgets('the list is there on the first frame, and stays', (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      seed(ready: 9);
      gate = Completer<void>();

      await show(tester, provider);
      expect(cards, findsNWidgets(3), reason: 'first frame');
      expect(find.byType(Shimmer), findsNothing);

      // The counts are being brought up to date behind it.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(cards, findsNWidgets(3), reason: 'frame $i: the list is still up');
        expect(find.byType(Shimmer), findsNothing,
            reason: 'frame $i: no loading shimmer');
        expect(find.byType(EmptyOperationsState), findsNothing);
      }
      expect(find.text('5'), findsOneWidget, reason: 'the old count stands');

      gate!.complete();
      await settle(tester);

      expect(cards, findsNWidgets(3));
      expect(find.text('9'), findsOneWidget, reason: 'then the new one');
      expect(find.text('5'), findsNothing);
      expect(find.byType(Shimmer), findsNothing);
    });

    testWidgets('a refresh that fails leaves the list as it was', (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      OperationsService.callKw = (_) async => throw Exception('offline');

      await show(tester, provider);
      await settle(tester);

      expect(cards, findsNWidgets(3));
      expect(find.byType(Shimmer), findsNothing);
    });
  });

  group('the counts follow the work done', () {
    Future<OperationsProvider> loaded() async {
      final provider = OperationsProvider();
      await provider.loadPickingTypes();
      return provider;
    }

    /// Two of the five ready receipts are validated, somewhere else.
    void twoValidated() => odoo.tables['stock.picking']!.removeRange(0, 2);

    testWidgets('pulling down brings them up to date, and says it is working',
        (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      await show(tester, provider);
      await settle(tester);
      expect(find.text('5'), findsOneWidget);

      twoValidated();
      gate = Completer<void>();
      await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(RefreshProgressIndicator), findsOneWidget,
          reason: 'the operator sees it is working');
      expect(cards, findsNWidgets(3), reason: 'the cards stay while it does');
      expect(find.byType(Shimmer), findsNothing);
      expect(find.text('5'), findsOneWidget, reason: 'the old count, until then');

      gate!.complete();
      await settle(tester, 1500);

      expect(find.text('3'), findsOneWidget);
      expect(find.text('5'), findsNothing);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });

    testWidgets('a pull that fails says so, and leaves the counts', (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      await show(tester, provider);
      await settle(tester);

      OperationsService.callKw = (_) async => throw Exception('offline');
      await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
      await settle(tester, 1500);

      expect(find.textContaining("Couldn't refresh"), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(cards, findsNWidgets(3));
    });

    testWidgets('coming back to the app brings them up to date', (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      await show(tester, provider);
      await settle(tester);
      expect(find.text('5'), findsOneWidget);

      twoValidated();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);

      expect(find.text('3'), findsOneWidget);
      expect(find.byType(Shimmer), findsNothing);
    });

    testWidgets('going to the background does not refetch', (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      await show(tester, provider);
      await settle(tester);
      odoo.calls.clear();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settle(tester);

      expect(odoo.calls, isEmpty);
    });

    testWidgets('coming back from an operation brings them up to date',
        (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      await show(tester, provider);
      await settle(tester);
      expect(find.text('5'), findsOneWidget);

      // Open Receipts.
      await tester.tap(cards.first);
      await tester.pump();
      await settle(tester, 400);
      expect(find.byType(OperationPickingsPage), findsOneWidget);

      // Two of its transfers are validated in there; then back.
      twoValidated();
      gate = Completer<void>();
      await tester.tap(find.byType(AppBackButton));
      await tester.pump();
      await settle(tester, 600);
      tester.takeException();

      // The cards are still up while the counts are brought up to date.
      expect(find.byType(Shimmer), findsNothing);
      expect(cards, findsNWidgets(3));
      expect(find.text('5'), findsOneWidget);

      gate!.complete();
      await settle(tester);

      expect(find.text('3'), findsOneWidget, reason: 'the count followed the work');
      expect(find.text('5'), findsNothing);
      expect(find.byType(Shimmer), findsNothing);
    });

    testWidgets('a card whose count reaches none shows its chevron instead',
        (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      await show(tester, provider);
      await settle(tester);
      expect(find.text('5'), findsOneWidget);

      odoo.tables['stock.picking']!.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);

      expect(find.text('5'), findsNothing);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNWidgets(3));
    });

    testWidgets('a count fades to its new value rather than snapping',
        (tester) async {
      final provider = await tester.runAsync(loaded) as OperationsProvider;
      await show(tester, provider);
      await settle(tester);

      twoValidated();
      gate = null;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // The new answer is in; part-way through the fade both are there.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('3'), findsOneWidget);
      expect(find.text('5'), findsOneWidget, reason: 'still fading out');

      await settle(tester);
      expect(find.text('5'), findsNothing);
    });
  });
}
