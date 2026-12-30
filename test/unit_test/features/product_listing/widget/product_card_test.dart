import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/widget/product_card.dart';

/// The Products screen's card: its title is black, not the brand colour.
void main() {
  StockQuant quant({String? lot}) => StockQuant(
    id: 1,
    productId: 2,
    productName: '[CMB] Cable Management Box',
    quantity: 40,
    availableQuantity: 40,
    lotName: lot,
  );

  Future<void> show(WidgetTester tester, StockQuant item, ThemeData theme) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        themeAnimationDuration: Duration.zero,
        home: Scaffold(body: ListView(children: [ProductCard(item: item)])),
      ),
    );
    await tester.pump();
  }

  Color? colorOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style?.color;

  testWidgets('the title is the text colour: black in the light theme', (tester) async {
    await show(tester, quant(), AppTheme.lightTheme);

    expect(colorOf(tester, 'Cable Management Box'), AppSurfaces.light.textPrimary);
    expect(colorOf(tester, 'Cable Management Box'), isNot(AppSurfaces.light.accent));
    // Black to the eye: the colour is dark, with no tint of the brand's red.
    final color = colorOf(tester, 'Cable Management Box')!;
    expect(color.r, closeTo(color.g, 0.01));
    expect(color.g, closeTo(color.b, 0.01));
    expect(color.computeLuminance(), lessThan(0.05));
  });

  testWidgets('and light in the dark theme, to be read on it', (tester) async {
    await show(tester, quant(), AppTheme.darkTheme);

    expect(colorOf(tester, 'Cable Management Box'), AppSurfaces.dark.textPrimary);
    expect(colorOf(tester, 'Cable Management Box')!.computeLuminance(), greaterThan(0.5));
  });

  testWidgets('the lot chip keeps the brand colour', (tester) async {
    await show(tester, quant(lot: 'LOT-000002'), AppTheme.lightTheme);

    expect(colorOf(tester, 'Lot/series: LOT-000002'), AppSurfaces.light.accent);
  });

  testWidgets('the reference in the name is left out of the title, as before', (tester) async {
    await show(tester, quant(), AppTheme.lightTheme);

    expect(find.text('Cable Management Box'), findsOneWidget);
    expect(find.textContaining('[CMB]'), findsNothing);
  });
}
