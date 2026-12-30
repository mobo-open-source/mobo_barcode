import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/operations/models/picking_type_model.dart';
import 'package:mobo_barcode/features/operations/widgets/operation_card.dart';

/// The Operations screen's card: clean, borderless and roomy.
void main() {
  PickingType type({String name = 'Receipts', String warehouse = 'YourCompany', int count = 0}) =>
      PickingType(
        id: 1,
        name: name,
        code: 'incoming',
        sequence: 1,
        warehouseName: warehouse,
        count: count,
      );

  Future<void> show(
    WidgetTester tester,
    PickingType pickingType, {
    ThemeData? theme,
    VoidCallback? onTap,
    double width = 400,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: Scaffold(
          // A list gives its cards their own height, as the screen does.
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [OperationCard(pickingType: pickingType, onTap: onTap ?? () {})],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  BoxDecoration decoration(WidgetTester tester) {
    final container = tester.widget<Container>(
      find.descendant(of: find.byType(OperationCard), matching: find.byType(Container)).first,
    );
    return container.decoration! as BoxDecoration;
  }

  testWidgets('has no border, in either theme', (tester) async {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      await show(tester, type(), theme: theme);
      expect(decoration(tester).border, isNull);
    }
  });

  testWidgets('lifts off the page with a soft shadow instead', (tester) async {
    await show(tester, type());

    final shadow = decoration(tester).boxShadow!.single;
    expect(shadow.color, AppSurfaces.light.shadow);
    expect(shadow.blurRadius, greaterThan(0));
  });

  testWidgets('is taller than before, and exactly as tall as its loading placeholder', (tester) async {
    await show(tester, type());

    final height = tester.getSize(find.byType(OperationCard)).height;
    // The card's own 8 of margin is below its box; the box is the card.
    expect(height, OperationCard.height + 8);
    expect(OperationCard.height, greaterThan(62), reason: 'the old height');
  });

  testWidgets('shows the name and the warehouse, and a chevron with nothing pending', (tester) async {
    await show(tester, type(name: 'Delivery Orders', warehouse: 'My Company (Chicago)'));

    expect(find.text('Delivery Orders'), findsOneWidget);
    expect(find.text('My Company (Chicago)'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
  });

  testWidgets('shows the pending count in place of the chevron', (tester) async {
    await show(tester, type(count: 33));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('33'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
  });

  testWidgets('a long name or warehouse stays on one line and does not overflow', (tester) async {
    await show(
      tester,
      type(
        name: 'Pick Components for the Manufacturing of Very Long Named Things',
        warehouse: 'A Warehouse With An Extremely Long Name (Branch Office, Chicago)',
        count: 128,
      ),
      width: 320,
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(OperationCard)).height, OperationCard.height + 8);
  });

  testWidgets('a tap anywhere on it opens it', (tester) async {
    var taps = 0;
    await show(tester, type(), onTap: () => taps++);

    await tester.tapAt(tester.getTopLeft(find.byType(OperationCard)) + const Offset(30, 30));
    await tester.pump();

    expect(taps, 1);
  });
}
