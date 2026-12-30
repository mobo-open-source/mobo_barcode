import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/operations/widgets/producing_edit_sheet.dart';
import 'package:provider/provider.dart';

import '../../count/services/mock_count_services.dart';

/// The form behind the pencil of the Producing card: the same sheet as Add Product
/// and Edit Count — title, fields, Discard and Save — holding the quantity produced
/// and, for a tracked product, its lot or serial number.
class _Provider extends CountProvider {
  _Provider() : super(MockCountServices());

  final saved = <({int moid, double quantity, String? lotName})>[];
  int generated = 0;
  Object? failure;

  @override
  Future updateProduction({required int moid, required double quantity, String? lotName}) async {
    if (failure != null) throw failure!;
    saved.add((moid: moid, quantity: quantity, lotName: lotName));
  }

  @override
  Future<void> generateProducingLot(int moid) async {
    generated++;
    producingProd = InventoryItem(
      id: 1,
      productId: 9,
      locationId: 1,
      name: 'Finished',
      productCode: '',
      quantity: 1,
      theoreticalQuantity: 1,
      tracking: 'serial',
      lotName: 'SN-0001',
    );
  }
}

void main() {
  late _Provider provider;

  InventoryItem produced({
    double quantity = 1,
    double ordered = 4,
    String tracking = 'none',
    String? lotName,
    String? uom = 'Units',
  }) => InventoryItem(
    id: 1,
    productId: 9,
    locationId: 1,
    name: 'Acoustic Bloc Screens (White)',
    productCode: '',
    quantity: quantity,
    theoreticalQuantity: ordered,
    tracking: tracking,
    lotName: lotName,
    uom: uom,
  );

  setUp(() {
    provider = _Provider();
    OdooCompat.debugCurrent = const OdooCompat(18);
  });

  tearDown(() => OdooCompat.debugCurrent = null);

  Future<void> open(
    WidgetTester tester,
    InventoryItem item, {
    String state = 'progress',
    OdooCompat compat = const OdooCompat(18),
    Size size = const Size(420, 900),
  }) async {
    OdooCompat.debugCurrent = compat;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<CountProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('open'),
                  onPressed: () => ProducingEditSheet.show(context, moId: 5, item: item, state: state),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
  }

  Finder key(String k) => find.byKey(Key(k));

  /// Lets a sheet finish opening or closing.
  Future<void> frames(WidgetTester tester, [int count = 6]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
  }

  group('the sheet', () {
    testWidgets('is the same sheet as Add Product: title, close, Discard and Save', (tester) async {
      await open(tester, produced());

      expect(find.text('Producing'), findsOneWidget);
      expect(find.text('Acoustic Bloc Screens (White)'), findsOneWidget);
      expect(key('producing-close'), findsOneWidget);
      expect(key('producing-discard'), findsOneWidget);
      expect(find.descendant(of: key('producing-confirm'), matching: find.text('Save')), findsOneWidget);
    });

    testWidgets('a finished order says Produced, and why the quantity can still change', (tester) async {
      await open(tester, produced(), state: 'done');

      expect(find.text('Produced'), findsOneWidget);
      expect(find.textContaining('This order is done'), findsOneWidget);
    });

    testWidgets('is only as tall as its fields, and sits on the bottom edge', (tester) async {
      await open(tester, produced());

      final rect = tester.getRect(key('producing-sheet'));
      expect(rect.bottom, 900);
      expect(rect.height, lessThan(900 * 0.75), reason: 'short form: not stretched to the fixed height');
    });

    testWidgets('Discard and the close button leave without saving', (tester) async {
      await open(tester, produced());
      await tester.tap(key('producing-discard'));
      await frames(tester);
      expect(key('producing-sheet'), findsNothing);

      await tester.tap(key('open'));
      await frames(tester);
      await tester.tap(key('producing-close'));
      await frames(tester);

      expect(key('producing-sheet'), findsNothing);
      expect(provider.saved, isEmpty);
    });
  });

  String typed(WidgetTester tester) => tester.widget<TextField>(key('producing-qty')).controller!.text;

  group('the quantity', () {
    testWidgets('starts at what was produced, with the order\'s quantity under it', (tester) async {
      await open(tester, produced(quantity: 1, ordered: 4));

      expect(typed(tester), '1');
      expect(find.text('Units'), findsWidgets);
      expect(find.text('Ordered 4'), findsOneWidget);
    });

    testWidgets('is a field to type in: no 0, -1, +1 buttons, and its number at the left', (tester) async {
      await open(tester, produced(quantity: 1, ordered: 4));

      for (final part in ['erase', 'minus', 'plus', 'fulfil']) {
        expect(key('producing-qty-$part'), findsNothing, reason: part);
      }
      expect(find.text('+1'), findsNothing);
      expect(tester.widget<TextField>(key('producing-qty')).textAlign, TextAlign.start);
    });

    testWidgets('Save writes what was typed', (tester) async {
      await open(tester, produced(quantity: 1, ordered: 4));
      await tester.enterText(key('producing-qty'), '3');
      await tester.pump();

      await tester.tap(key('producing-confirm'));
      await frames(tester);

      expect(provider.saved, [(moid: 5, quantity: 3.0, lotName: null)]);
      expect(key('producing-sheet'), findsNothing, reason: 'closed after saving');
    });

    testWidgets('a serial-numbered product on 17 and 18 is held to one unit', (tester) async {
      await open(tester, produced(quantity: 1, ordered: 3, tracking: 'serial', lotName: 'SN-1'));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(key('producing-qty'), '5');
      await tester.pump();

      expect(find.textContaining('one unit at a time'), findsOneWidget);
      await tester.tap(key('producing-confirm'));
      await frames(tester);
      expect(provider.saved.single.quantity, 1);
    });

    testWidgets('and not on 19 and 20', (tester) async {
      await open(
        tester,
        produced(quantity: 1, ordered: 3, tracking: 'serial', lotName: 'SN-1'),
        compat: const OdooCompat(19),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(key('producing-qty'), '3');
      await tester.pump();
      await tester.tap(key('producing-confirm'));
      await frames(tester);

      expect(find.textContaining('one unit at a time'), findsNothing);
      expect(provider.saved.single.quantity, 3);
    });
  });

  group('the lot', () {
    testWidgets('an untracked product has none', (tester) async {
      await open(tester, produced());

      expect(key('producing-lot'), findsNothing);
    });

    testWidgets('a tracked one has a field, with its lot in it, and a way to generate one', (tester) async {
      await open(tester, produced(tracking: 'lot', lotName: 'LOT-7'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.widget<TextField>(key('producing-lot')).controller!.text, 'LOT-7');
      expect(key('producing-generate'), findsOneWidget);
    });

    testWidgets('a lot typed is saved with the quantity; one left alone is not', (tester) async {
      await open(tester, produced(quantity: 2, tracking: 'lot', lotName: 'LOT-7'));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(key('producing-confirm'));
      await frames(tester);
      expect(provider.saved.single.lotName, isNull, reason: 'unchanged');

      provider.saved.clear();
      await tester.tap(key('open'));
      await frames(tester);
      await tester.enterText(key('producing-lot'), 'LOT-NEW');
      await tester.tap(key('producing-confirm'));
      await frames(tester);

      expect(provider.saved.single.lotName, 'LOT-NEW');
    });

    testWidgets('Generate asks Odoo for one and puts it in the field', (tester) async {
      await open(tester, produced(tracking: 'serial', lotName: null), compat: const OdooCompat(19));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(key('producing-generate'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(provider.generated, 1);
      expect(tester.widget<TextField>(key('producing-lot')).controller!.text, 'SN-0001');
    });

    testWidgets('on a finished order the lot cannot change on 19 and 20, and there is no Generate', (tester) async {
      await open(
        tester,
        produced(tracking: 'lot', lotName: 'LOT-7'),
        state: 'done',
        compat: const OdooCompat(19),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.widget<TextField>(key('producing-lot')).enabled, isFalse);
      expect(key('producing-generate'), findsNothing);
      expect(find.textContaining("can't be changed"), findsOneWidget);
    });
  });

  group('when Odoo refuses', () {
    testWidgets('the sheet stays, ready to be saved again', (tester) async {
      provider.failure = Exception('Cannot produce more than ordered');
      await open(tester, produced());

      await tester.tap(key('producing-confirm'));
      await frames(tester);

      expect(key('producing-sheet'), findsOneWidget);
      expect(find.text('Error'), findsOneWidget, reason: 'the app\'s notification, over the sheet');
      expect(find.textContaining('Cannot produce more than ordered'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.widget<ElevatedButton>(key('producing-confirm')).onPressed, isNotNull);
      provider.failure = null;
      // The notification is at the bottom, over the Confirm button: a tap on it
      // dismisses it (and does not press the button), then Confirm is there.
      await tester.tap(find.text('Error'));
      await frames(tester);
      expect(provider.saved, isEmpty, reason: 'the tap only dismissed the notification');
      await tester.tap(key('producing-confirm'));
      await frames(tester);
      expect(provider.saved, hasLength(1));
    });
  });

  group('with the keyboard up', () {
    testWidgets('the sheet rides on it with its buttons in view', (tester) async {
      await open(tester, produced(tracking: 'lot', lotName: 'LOT-7'), size: const Size(360, 640));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(key('producing-lot'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      tester.takeException();

      final sheet = tester.getRect(key('producing-sheet'));
      expect(sheet.bottom, 640 - 300);
      expect(tester.getRect(key('producing-confirm')).bottom, lessThanOrEqualTo(640 - 300));
      expect(tester.getRect(key('producing-lot')).bottom, lessThanOrEqualTo(640 - 300));
      expect(tester.getRect(key('producing-lot')).top, greaterThanOrEqualTo(sheet.top));
    });
  });
}
