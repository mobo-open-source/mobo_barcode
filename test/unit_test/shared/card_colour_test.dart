import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/operations/models/picking_model.dart';
import 'package:mobo_barcode/features/operations/models/picking_type_model.dart';
import 'package:mobo_barcode/features/operations/widgets/operation_card.dart';
import 'package:mobo_barcode/features/operations/widgets/operation_picking_list_tile.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/widget/product_card.dart';
import 'package:mobo_barcode/shared/widgets/mobo/mobo_grouped_list.dart';

/// Every card is one colour: `surfaces.card`, which is white in the light theme
/// and `#303030` in the dark one. A card that reached for a grey of its own
/// stood out from the rest on whichever page it appeared.
void main() {
  final cards = <String, Widget Function()>{
    'operation card': () => OperationCard(
      pickingType: PickingType(
        id: 1,
        name: 'Receipts',
        code: 'incoming',
        sequence: 1,
        warehouseName: 'YourCompany',
        count: 2,
      ),
      onTap: () {},
    ),
    'product card': () => ProductCard(
      item: StockQuant(
        id: 1,
        productId: 2,
        productName: '[CMB] Cable Management Box',
        quantity: 40,
        availableQuantity: 40,
      ),
    ),
    'transfer tile': () => const OperationPickingListTile(
      picking: Picking(id: 1, name: 'WH/IN/00001', state: 'draft'),
      isDark: true,
    ),
    'group card': () => MoboGroupedList<String>(
      groups: const [MoboListGroup(key: 'a', label: 'Draft', count: 1)],
      itemBuilder: (context, record) => Text(record),
      recordKey: (record) => record,
    ),
  };

  /// The fill of the card's own box: the outermost [Container] under [root]
  /// that is a rounded [BoxDecoration] with a colour.
  Color? cardFill(WidgetTester tester, Finder root) {
    for (final element in find
        .descendant(of: root, matching: find.byType(Container))
        .evaluate()) {
      final decoration = (element.widget as Container).decoration;
      if (decoration is BoxDecoration &&
          decoration.color != null &&
          decoration.borderRadius != null) {
        return decoration.color;
      }
    }
    return null;
  }

  Future<void> show(WidgetTester tester, Widget card, ThemeData theme) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        themeAnimationDuration: Duration.zero,
        // A bounded box rather than a list: the grouped list is a list itself.
        home: Scaffold(body: SizedBox(height: 600, child: card)),
      ),
    );
    await tester.pump();
  }

  for (final entry in cards.entries) {
    testWidgets('the ${entry.key} is the card colour in dark mode', (
      tester,
    ) async {
      await show(tester, entry.value(), AppTheme.darkTheme);

      final fill = cardFill(tester, find.byType(SizedBox).first);
      expect(fill, AppSurfaces.dark.card);
      expect(fill, const Color(0xFF303030));
    });

    testWidgets('and the card colour in light mode', (tester) async {
      await show(tester, entry.value(), AppTheme.lightTheme);

      expect(cardFill(tester, find.byType(SizedBox).first), AppSurfaces.light.card);
    });
  }
}
