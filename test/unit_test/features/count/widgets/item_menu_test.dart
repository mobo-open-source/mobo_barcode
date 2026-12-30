import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/company/providers/company_provider.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/widgets/count_inventory_list_widget.dart';
import 'package:mobo_barcode/features/count/widgets/delete_item_flow.dart';
import 'package:mobo_barcode/features/count/widgets/inventory_item_widget.dart';
import 'package:provider/provider.dart';

import '../services/mock_count_services.dart';

/// The three dots on a product card: Edit, and Delete where Odoo allows it — and
/// what Delete does.
class _Provider extends CountProvider {
  _Provider(super.service);

  final Set<int> deletable = {};
  final deleted = <int>[];

  /// Whether a transfer or an order is open, rather than an inventory count.
  bool picking = false;

  @override
  bool get isPickingMode => picking;
  Completer<void>? hold;
  Object? failure;

  @override
  bool canDeleteItem(InventoryItem item) => deletable.contains(item.id);

  @override
  Future<void> deleteItem({required InventoryItem item, required int companyId}) async {
    if (hold != null) await hold!.future;
    if (failure != null) throw failure!;
    deleted.add(item.id);
  }
}

void main() {
  late _Provider provider;

  InventoryItem item(int id, String name, {double quantity = 1}) => InventoryItem(
    id: id,
    productId: id,
    locationId: 4,
    name: name,
    productCode: '[P$id]',
    quantity: quantity,
    theoreticalQuantity: 1,
    moveLineId: id,
  );

  setUp(() {
    provider = _Provider(MockCountServices());
    OdooCompat.debugCurrent = const OdooCompat(18);
  });

  tearDown(() => OdooCompat.debugCurrent = null);

  Future<void> host(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CountProvider>.value(value: provider),
          ChangeNotifierProvider<CompanyProvider>(create: (_) => CompanyProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
    tester.takeException();
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('item-menu')));
    // The popup opens over a few frames; tapping before it has is tapping air.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  group('the menu', () {
    testWidgets('has Edit, and no Delete for a line that cannot be deleted', (tester) async {
      await host(
        tester,
        InventoryItemWidget(item: item(1, 'Chair'), onEdit: () {}),
      );

      await openMenu(tester);

      expect(find.byKey(const Key('item-edit')), findsOneWidget);
      expect(find.byKey(const Key('item-delete')), findsNothing);
    });

    testWidgets('has Delete too where it can be, in the danger colour', (tester) async {
      await host(
        tester,
        InventoryItemWidget(item: item(1, 'Chair'), onEdit: () {}, onDelete: () {}),
      );

      await openMenu(tester);

      expect(find.byKey(const Key('item-delete')), findsOneWidget);
      final label = tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('item-delete')),
        matching: find.text('Delete'),
      ));
      expect(label.style!.color, AppSurfaces.light.danger);
    });

    testWidgets('Edit and Delete do what they say', (tester) async {
      var edited = 0;
      var deleted = 0;
      await host(
        tester,
        InventoryItemWidget(
          item: item(1, 'Chair'),
          onEdit: () => edited++,
          onDelete: () => deleted++,
        ),
      );

      await openMenu(tester);
      await tester.tap(find.byKey(const Key('item-edit')));
      await tester.pump(const Duration(milliseconds: 500));
      expect((edited, deleted), (1, 0));

      await openMenu(tester);
      await tester.tap(find.byKey(const Key('item-delete')));
      await tester.pump(const Duration(milliseconds: 500));
      expect((edited, deleted), (1, 1));
    });

    testWidgets('a card that is read-only has no menu', (tester) async {
      await host(
        tester,
        InventoryItemWidget(
          item: item(1, 'Chair'),
          readOnly: true,
          onEdit: () {},
          onDelete: () {},
        ),
      );

      expect(find.byKey(const Key('item-menu')), findsNothing);
    });

    testWidgets('a card with nothing to offer has no menu', (tester) async {
      await host(tester, InventoryItemWidget(item: item(1, 'Chair')));

      expect(find.byKey(const Key('item-menu')), findsNothing);
    });

    testWidgets('the old pencil is gone: the menu replaces it', (tester) async {
      await host(
        tester,
        InventoryItemWidget(item: item(1, 'Chair'), onEdit: () {}),
      );

      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byKey(const Key('item-menu')), findsOneWidget);
    });
  });

  group('in the list', () {
    testWidgets('only the lines that can be deleted offer it', (tester) async {
      provider.deletable.add(2);
      await host(
        tester,
        CountInventoryListWidget(
          items: [item(1, 'Chair'), item(2, 'Desk')],
          onQuantityChanged: (_, _) {},
        ),
      );
      tester.takeException();

      final menus = find.byKey(const Key('item-menu'));
      expect(menus, findsNWidgets(2));

      await tester.tap(menus.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('item-delete')), findsNothing, reason: 'Chair was reserved');
      await tester.tapAt(const Offset(5, 500));
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(menus.last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('item-delete')), findsOneWidget);
    });
  });

  group('Delete', () {
    Future<void> pickDelete(WidgetTester tester) async {
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('item-delete')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    Widget card(InventoryItem i) => Builder(
      builder: (context) => InventoryItemWidget(
        item: i,
        onEdit: () {},
        onDelete: () => deleteItemFlow(context, i),
      ),
    );

    testWidgets('asks first, naming the product', (tester) async {
      provider.deletable.add(1);
      provider.picking = true;
      await host(tester, card(item(1, 'Office Chair')));

      await pickDelete(tester);

      expect(find.text('Delete this product?'), findsOneWidget);
      expect(find.textContaining('Office Chair'), findsWidgets);
      expect(find.textContaining('removed from this operation'), findsOneWidget);
      expect(provider.deleted, isEmpty, reason: 'nothing deleted yet');
    });

    testWidgets('Cancel leaves the line alone', (tester) async {
      provider.deletable.add(1);
      provider.picking = true;
      await host(tester, card(item(1, 'Office Chair')));
      await pickDelete(tester);

      await tester.tap(find.byKey(const Key('delete-cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(provider.deleted, isEmpty);
      expect(find.text('Delete this product?'), findsNothing);
    });

    testWidgets('Delete deletes it, and says so', (tester) async {
      provider.deletable.add(1);
      provider.picking = true;
      await host(tester, card(item(1, 'Office Chair')));
      await pickDelete(tester);

      await tester.tap(find.byKey(const Key('delete-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(provider.deleted, [1]);
      expect(find.text('Office Chair deleted'), findsOneWidget);
    });

    testWidgets('on a count, it is worded for the count', (tester) async {
      // Not in picking mode: an inventory count.
      provider.deletable.add(1);
      await host(tester, card(item(1, 'Office Chair')));
      await pickDelete(tester);

      expect(find.textContaining('taken out of the count'), findsOneWidget);
    });

    testWidgets('a refusal is said, not swallowed', (tester) async {
      provider.deletable.add(1);
      provider.picking = true;
      provider.failure = Exception('You can not delete product moves if the picking is done.');
      await host(tester, card(item(1, 'Office Chair')));
      await pickDelete(tester);

      await tester.tap(find.byKey(const Key('delete-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      // The sentence alone — no "Could not delete: " and no error wrapper.
      expect(
        find.text('You can not delete product moves if the picking is done.'),
        findsOneWidget,
      );
      expect(provider.deleted, isEmpty);
    });
  });
}
