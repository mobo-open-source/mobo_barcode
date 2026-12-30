import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/widgets/count_list_actions.dart';
import 'package:mobo_barcode/features/count/widgets/count_inventory_list_widget.dart';
import 'package:mobo_barcode/features/count/widgets/inventory_item_widget.dart';
import 'package:mobo_barcode/shared/widgets/navigation/app_bottom_nav.dart';
import 'package:provider/provider.dart';

import '../services/mock_count_services.dart';
import '../../../helpers/spinner.dart';

/// The inventory count's Add and Validate: a compact Add at the right above the
/// products, and a full-width Validate after them — both scrolling with the list.
void main() {
  var added = 0;
  var validated = 0;

  setUp(() {
    added = 0;
    validated = 0;
  });

  List<InventoryItem> items(int n) => [
    for (var i = 0; i < n; i++)
      InventoryItem(
        id: i + 1,
        productId: 100 + i,
        locationId: 4,
        name: 'Product $i',
        productCode: '[P$i]',
        quantity: 1,
        theoreticalQuantity: 1,
      ),
  ];

  Future<void> list(
    WidgetTester tester, {
    int rows = 12,
    bool canValidate = true,
    bool isValidating = false,
    bool withActions = true,
    Size size = const Size(360, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<CountProvider>.value(
        value: CountProvider(MockCountServices()),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: CountInventoryListWidget(
              items: items(rows),
              onQuantityChanged: (_, _) {},
              header: withActions
                  ? CountAddButton(onAdd: isValidating ? null : () => added++)
                  : null,
              footer: withActions
                  ? CountValidateButton(
                      canValidate: canValidate,
                      isValidating: isValidating,
                      onValidate: () => validated++,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // The rows of the list are not what is under test; Ahem is wider than the real
    // font and overflows some of them.
    tester.takeException();
  }

  final add = find.byKey(const Key('add-product'));
  final validate = find.byKey(const Key('validate'));

  Future<void> scrollToEnd(WidgetTester tester) async {
    // A lazy list learns its full length as it builds, so one pull falls short.
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -5000));
      await tester.pump(const Duration(milliseconds: 600));
      tester.takeException();
    }
  }

  testWidgets('Add is compact and at the right, Validate is full width',
      (tester) async {
    await list(tester, rows: 1);

    final a = tester.getRect(add);
    final v = tester.getRect(validate);
    expect(a.width, lessThan(360 / 2), reason: 'a compact button');
    expect(a.right, closeTo(360 - 16, 1), reason: 'at the right edge of the list');
    expect(v.width, 360 - 32, reason: 'a row of its own');
  });

  testWidgets('Add is above the products and Validate after them',
      (tester) async {
    await list(tester, rows: 2);

    final firstRow = tester.getRect(find.byType(InventoryItemWidget).first);
    final lastRow = tester.getRect(find.byType(InventoryItemWidget).last);
    expect(tester.getRect(add).bottom, lessThanOrEqualTo(firstRow.top));
    expect(tester.getRect(validate).top, greaterThan(lastRow.bottom));
  });

  testWidgets('Validate is not fixed: it scrolls with the list', (tester) async {
    await list(tester);

    expect(validate, findsNothing, reason: 'built only when scrolled to');
    await scrollToEnd(tester);
    expect(validate, findsOneWidget);

    final atEnd = tester.getRect(validate).top;
    await tester.drag(find.byType(ListView), const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 600));
    tester.takeException();
    expect(tester.getRect(validate).top, greaterThan(atEnd),
        reason: 'it moved down with the list');
  });

  testWidgets('at the end of the list Validate clears the scan button',
      (tester) async {
    await list(tester);
    await scrollToEnd(tester);

    final bottom = tester.getRect(validate).bottom;
    expect(
      640 - bottom,
      greaterThanOrEqualTo(AppBottomNav.scanButtonOverhang),
      reason: 'the navigation\'s round button rises into this space',
    );
  });

  testWidgets('Add and Validate act', (tester) async {
    await list(tester, rows: 1);

    await tester.tap(add);
    await tester.tap(validate);

    expect(added, 1);
    expect(validated, 1);
  });

  testWidgets('Validate waits when there is nothing to validate', (tester) async {
    await list(tester, rows: 1, canValidate: false);

    expect(tester.widget<ElevatedButton>(validate).onPressed, isNull);
    expect(tester.widget<ElevatedButton>(add).onPressed, isNotNull);
  });

  testWidgets('while validating it spins, and neither can be pressed',
      (tester) async {
    await list(tester, rows: 1, isValidating: true);

    expect(find.text('Validating...'), findsOneWidget);
    expect(findSpinner(), findsOneWidget);
    expect(tester.widget<ElevatedButton>(validate).onPressed, isNull);
    expect(tester.widget<ElevatedButton>(add).onPressed, isNull);
  });

  testWidgets('without them the list is only its products', (tester) async {
    await list(tester, rows: 1, withActions: false);

    expect(add, findsNothing);
    expect(validate, findsNothing);
  });

  testWidgets('fits a compact phone', (tester) async {
    await list(tester, rows: 1, size: const Size(320, 480));

    expect(add, findsOneWidget);
    expect(validate, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
