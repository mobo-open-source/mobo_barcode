import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/scan/widgets/scan_hints.dart';

/// The scanner's hint panel. The main scan screen reads four kinds of barcode;
/// opened only to pick a product (the transfer line sheet, scrap) it reads
/// nothing else, so it must not list what would do nothing.
void main() {
  Future<void> show(WidgetTester tester, {required bool productOnly, ThemeData? theme}) {
    return tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: ScanHints(productOnly: productOnly))),
      ),
    );
  }

  String allText(WidgetTester tester) => tester
      .widgetList<RichText>(find.byType(RichText))
      .map((w) => w.text.toPlainText())
      .join('\n');

  testWidgets('the main scan screen lists all four kinds of barcode', (tester) async {
    await show(tester, productOnly: false);

    final text = allText(tester);
    expect(text, contains('Scan A Product Or Its Packaging To Locate It'));
    expect(text, contains('Scan A Tracking Number To Find A Transfer'));
    expect(text, contains('Scan An Operation Type To Start It'));
    expect(text, contains('Scan A Picking To Open It'));
  });

  testWidgets('the default is the main scan screen', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: ScanHints())),
      ),
    );

    expect(allText(tester), contains('Operation Type'));
  });

  testWidgets('opened to pick a product, only the product hint is shown', (tester) async {
    await show(tester, productOnly: true);

    final text = allText(tester);
    expect(text, contains('Scan A Product Or Its Packaging'));
    expect(text, isNot(contains('Tracking Number')));
    expect(text, isNot(contains('Operation Type')));
    expect(text, isNot(contains('Picking')));
    expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    expect(find.byIcon(Icons.local_shipping_outlined), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.byIcon(Icons.assignment_outlined), findsNothing);
  });

  testWidgets('the product-only panel is shorter, not padded out', (tester) async {
    await show(tester, productOnly: false);
    final full = tester.getSize(find.byType(ScanHints)).height;

    await show(tester, productOnly: true);
    final productOnly = tester.getSize(find.byType(ScanHints)).height;

    expect(productOnly, lessThan(full));
  });

  testWidgets('draws in the dark theme too', (tester) async {
    await show(tester, productOnly: true, theme: AppTheme.darkTheme);

    expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
