import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/operations/widgets/count_manufacturing_list_widget.dart';
import 'package:mobo_barcode/features/operations/widgets/manufacturing_action_bar.dart';
import 'package:provider/provider.dart';

import '../../count/services/mock_count_services.dart';
import '../../../helpers/spinner.dart';

/// The rows of a manufacturing order, and the fixed bar of buttons under them.
///
/// Odoo's own screen has no Confirm button: a draft order is confirmed by the
/// first thing saved to it, and until then its Produce button is disabled
/// (`canBeValidate`).
InventoryItem _row(int id, String name, {bool byProduct = false}) =>
    InventoryItem(
      id: -id,
      productId: id,
      locationId: 4,
      name: name,
      productCode: '',
      quantity: 0,
      theoreticalQuantity: 4,
      moveId: id,
      isByProduct: byProduct,
    );

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(360, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ChangeNotifierProvider<CountProvider>.value(
      value: CountProvider(MockCountServices()),
      child: MaterialApp(
        theme: AppTheme.lightTheme.copyWith(
          splashFactory: InkRipple.splashFactory,
        ),
        home: child,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  final components = [_row(11, 'Bike Frame'), _row(12, 'Wheel')];

  group('the rows', () {
    Future<void> rows(
      WidgetTester tester, {
      String state = 'confirmed',
      List<InventoryItem>? items,
      List<InventoryItem> byProducts = const [],
      Size size = const Size(360, 800),
    }) => _pump(
      tester,
      Scaffold(
        body: CountManufacturingListWidget(
          items: items ?? components,
          byProducts: byProducts,
          pickingState: state,
          onQuantityChanged: (_, _) {},
        ),
      ),
      size: size,
    );

    testWidgets('a draft order lists its components, with no Confirm button',
        (tester) async {
      await rows(tester, state: 'draft');

      expect(find.text('Bike Frame'), findsOneWidget);
      expect(find.text('Wheel'), findsOneWidget);
      expect(find.text('Confirm Order'), findsNothing);
      expect(find.text('Draft order'), findsNothing);
    });

    testWidgets('the buttons are not part of the scrolling list',
        (tester) async {
      await rows(tester);

      expect(find.text('Add Component'), findsNothing);
      expect(find.text('Produce'), findsNothing);
    });

    testWidgets('by-products sit under their own heading, after the components',
        (tester) async {
      await rows(
        tester,
        byProducts: [_row(21, 'Sawdust', byProduct: true)],
      );

      expect(find.text('By-products'), findsOneWidget);
      final heading = tester.getTopLeft(find.text('By-products')).dy;
      expect(tester.getTopLeft(find.text('Wheel')).dy, lessThan(heading));
      expect(tester.getTopLeft(find.text('Sawdust')).dy, greaterThan(heading));
    });

    testWidgets('no by-products, no heading', (tester) async {
      await rows(tester);

      expect(find.text('By-products'), findsNothing);
    });

    testWidgets('says so when there is nothing to consume', (tester) async {
      await rows(tester, items: const []);

      expect(find.textContaining('no components'), findsOneWidget);
    });

    testWidgets('an open order\'s rows can be edited', (tester) async {
      await rows(tester);

      // Each row has its menu — Edit, and Delete where Odoo allows it.
      expect(find.byKey(const Key('item-menu')), findsNWidgets(2));
      expect(find.byIcon(Icons.add), findsNWidgets(2));
      expect(find.byIcon(Icons.remove), findsNWidgets(2));
    });

    for (final state in ['done', 'cancel']) {
      testWidgets('a $state order\'s rows are read-only', (tester) async {
        await rows(tester, state: state);

        expect(find.text('Bike Frame'), findsOneWidget);
        expect(find.byKey(const Key('item-menu')), findsNothing);
        expect(find.byIcon(Icons.add), findsNothing);
        expect(find.byIcon(Icons.remove), findsNothing);
      });
    }

    testWidgets('fits a compact phone without overflowing', (tester) async {
      await rows(
        tester,
        state: 'draft',
        byProducts: [_row(21, 'Sawdust', byProduct: true)],
        size: const Size(360, 640),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('the fixed bar', () {
    var produced = 0;

    Future<void> bar(
      WidgetTester tester, {
      bool canProduce = true,
      bool isBusy = false,
      Size size = const Size(360, 640),
    }) {
      produced = 0;
      return _pump(
        tester,
        Scaffold(
          body: const SizedBox.expand(),
          bottomNavigationBar: ManufacturingActionBar(
            moId: 5,
            pickingTypeId: 3,
            canProduce: canProduce,
            isBusy: isBusy,
            onProduce: () => produced++,
          ),
        ),
        size: size,
      );
    }

    testWidgets('has Add Component and Produce, fixed to the bottom edge',
        (tester) async {
      await bar(tester);

      expect(find.text('Add Component'), findsOneWidget);
      expect(find.text('Produce'), findsOneWidget);
      final bottom = tester.getBottomLeft(find.byKey(const Key('produce'))).dy;
      expect(bottom, greaterThan(640 - 90), reason: 'sits at the screen foot');
      // Side by side, on one line.
      expect(
        tester.getCenter(find.byKey(const Key('add-component'))).dy,
        tester.getCenter(find.byKey(const Key('produce'))).dy,
      );
    });

    testWidgets('Produce runs the screen\'s validation', (tester) async {
      await bar(tester);

      await tester.tap(find.byKey(const Key('produce')));

      expect(produced, 1);
    });

    testWidgets('Produce is disabled on a draft order, as in Odoo',
        (tester) async {
      await bar(tester, canProduce: false);

      await tester.tap(find.byKey(const Key('produce')));

      expect(produced, 0);
      final button = tester.widget<ElevatedButton>(
        find.byKey(const Key('produce')),
      );
      expect(button.onPressed, isNull);
      // Add Component stays available: adding to a draft order confirms it.
      expect(
        tester.widget<OutlinedButton>(find.byKey(const Key('add-component'))).onPressed,
        isNotNull,
      );
    });

    testWidgets('both buttons wait while the order is busy', (tester) async {
      await bar(tester, isBusy: true);

      expect(
        tester.widget<ElevatedButton>(find.byKey(const Key('produce'))).onPressed,
        isNull,
      );
      expect(
        tester.widget<OutlinedButton>(find.byKey(const Key('add-component'))).onPressed,
        isNull,
      );
    });

    testWidgets('while Produce runs it spins, says so, and nothing can be pressed',
        (tester) async {
      produced = 0;
      await _pump(
        tester,
        Scaffold(
          body: const SizedBox.expand(),
          bottomNavigationBar: ManufacturingActionBar(
            moId: 5,
            pickingTypeId: 3,
            canProduce: true,
            isBusy: false,
            isProducing: true,
            onProduce: () => produced++,
          ),
        ),
        size: const Size(360, 640),
      );

      expect(find.text('Producing...'), findsOneWidget);
      expect(find.text('Produce'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('produce')),
          matching: findSpinner(),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<ElevatedButton>(find.byKey(const Key('produce'))).onPressed,
        isNull,
      );
      expect(
        tester.widget<OutlinedButton>(find.byKey(const Key('add-component'))).onPressed,
        isNull,
      );
      expect(produced, 0);
    });

    testWidgets('fits a compact phone and large text', (tester) async {
      await bar(tester, size: const Size(320, 480));

      expect(tester.takeException(), isNull);
    });
  });
}
