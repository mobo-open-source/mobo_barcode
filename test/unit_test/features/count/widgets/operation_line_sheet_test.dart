import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/exceptions/app_exceptions.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/company/providers/company_provider.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/model/line_form_data.dart';
import 'package:mobo_barcode/features/count/model/line_form_spec.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/providers/line_form_controller.dart';
import 'package:mobo_barcode/features/count/widgets/line_form/operation_line_sheet.dart';
import 'package:mobo_barcode/shared/widgets/forms/app_search_field.dart';
import 'package:mobo_barcode/shared/widgets/forms/busy_lock.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';
import 'package:provider/provider.dart';

import '../line_form_fakes.dart';

/// The line form as the operator sees it: a skeleton, then the form; its fields
/// following the operation, the release and the edition; and Delete only where
/// Odoo has one.
void main() {
  late FakeLineService service;
  late FakeLineProvider provider;
  bool? closedWith;

  const chair = LineProduct(
    id: 11,
    displayName: '[CH] Office Chair',
    code: 'CH',
    barcode: '4711',
    tracking: 'none',
    unit: LinePlace(1, 'Units'),
  );
  const paint = LineProduct(id: 12, displayName: '[PNT] Paint', code: 'PNT', tracking: 'lot', unit: LinePlace(2, 'kg'));

  setUp(() {
    service = FakeLineService()..products = [chair, paint];
    provider = FakeLineProvider();
    closedWith = null;
    OdooCompat.debugCurrent = const OdooCompat(18);
  });

  tearDown(() => OdooCompat.debugCurrent = null);

  InventoryItem line({int id = 41, int productId = 11, double quantity = 2, int? moveId}) => InventoryItem(
    id: id,
    productId: productId,
    locationId: 4,
    name: 'Office Chair',
    productCode: '[CH]',
    quantity: quantity,
    theoreticalQuantity: 0,
    moveLineId: id,
    moveId: moveId,
  );

  LineFormController controllerFor(
    LineOperation operation, {
    InventoryItem? item,
    int? documentId = 7,
  }) => LineFormController(
    operation: operation,
    provider: provider,
    companyId: 1,
    service: service,
    editItem: item,
    documentId: documentId,
  );

  Future<void> open(
    WidgetTester tester,
    LineFormController controller, {
    InventoryItem? item,
    Size size = const Size(420, 1600),
  }) async {
    tester.view.physicalSize = size;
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
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('open'),
                  onPressed: () async {
                    closedWith = await showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => OperationLineSheet(
                        operation: controller.operation,
                        editItem: item,
                        documentId: 7,
                        controller: controller,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    tester.takeException();
  }

  Future<void> settle(WidgetTester tester) async {
    // The shimmer repeats, so the frames are stepped rather than settled.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
  }

  Finder field(String key) => find.byKey(Key(key));

  /// The keyboard rises: its height is taken off the screen, and the frames run
  /// while it animates and the form settles above it.
  Future<void> keyboard(WidgetTester tester, double height) async {
    tester.view.viewInsets = FakeViewPadding(bottom: height);
    addTearDown(tester.view.resetViewInsets);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
  }

  ScrollableState sheetScroll(WidgetTester tester) => tester.state<ScrollableState>(
    find.descendant(of: field('line-scroll'), matching: find.byType(Scrollable)).first,
  );

  /// A catalogue long enough for a dropdown to need scrolling.
  List<LineProduct> catalogue([int count = 30]) => [
    for (var i = 1; i <= count; i++)
      LineProduct(id: 100 + i, displayName: '[P$i] Product $i', code: 'P$i', tracking: 'none', unit: const LinePlace(1, 'Units')),
  ];

  group('loading', () {
    testWidgets('shows a skeleton first, then the form — never the form half-made', (tester) async {
      final gate = Completer<void>();
      final slow = _Slow(gate);
      final controller = LineFormController(
        operation: LineOperation.picking,
        provider: provider,
        companyId: 1,
        service: slow,
        documentId: 7,
      );
      await open(tester, controller);

      expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);
      expect(find.byKey(const ValueKey('fields')), findsNothing);
      expect(tester.widget<ElevatedButton>(field('line-confirm')).onPressed, isNull,
          reason: 'nothing to confirm before it is known');
      expect(field('line-delete'), findsNothing);

      gate.complete();
      await settle(tester);

      expect(find.byKey(const ValueKey('skeleton')), findsNothing);
      expect(find.byKey(const ValueKey('fields')), findsOneWidget);
    });

    testWidgets('has the title of the operation', (tester) async {
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);
      expect(find.text('Add Product'), findsOneWidget);
    });
  });

  group('adding a serial-numbered product with a quantity above one', () {
    const gear = LineProduct(
      id: 13,
      displayName: '[GR] Gear',
      code: 'GR',
      tracking: 'serial',
      unit: LinePlace(1, 'Units'),
    );

    setUp(() {
      service.products = [chair, paint, gear];
      service.context = const LineContext(code: 'incoming', createLots: true, existingLots: false);
    });

    /// The Add Product form with the gear chosen and a quantity of [quantity].
    Future<LineFormController> openAdd(WidgetTester tester, {double quantity = 10}) async {
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller);
      await settle(tester);
      await controller.selectProduct(gear);
      controller.setQuantity(quantity);
      await settle(tester);
      return controller;
    }

    Future<void> typeSerial(WidgetTester tester, String text) async {
      await tester.enterText(field('line-lot'), text);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('typing a serial number does not drop the quantity to one', (tester) async {
      await openAdd(tester);
      expect(field('line-qty-locked'), findsNothing);

      await typeSerial(tester, 't');

      expect(field('line-qty-locked'), findsNothing, reason: '"One per serial number" would lose nine units');
      expect(find.text('One per serial number'), findsNothing);
    });

    testWidgets('it says what will be made, under the serial number', (tester) async {
      await openAdd(tester);

      await typeSerial(tester, 't');

      final note = tester.widget<Text>(field('line-serial-note'));
      expect(note.data, contains('10 serial numbers will be made'));
      expect(note.data, contains('t0 … t9'));
    });

    testWidgets('it follows the quantity', (tester) async {
      final controller = await openAdd(tester);
      await typeSerial(tester, 'SN009');

      controller.setQuantity(3);
      await tester.pump();

      expect(tester.widget<Text>(field('line-serial-note')).data, contains('SN009 … SN011'));
    });

    testWidgets('Confirm makes that many serial numbers', (tester) async {
      await openAdd(tester);
      await typeSerial(tester, 'SN001');

      await tester.tap(field('line-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(provider.calls['addPickingSerials'], containsPair('firstSerial', 'SN001'));
      expect(provider.calls['addPickingSerials'], containsPair('count', 10));
      expect(provider.calls.containsKey('addPickingProduct'), isFalse);
      expect(closedWith, isTrue);
      expect(find.text('10 serial numbers added to picking successfully'), findsOneWidget);
    });

    testWidgets('a quantity too big for one request says so and cannot be confirmed', (tester) async {
      await openAdd(tester, quantity: 2000);

      await typeSerial(tester, 't');

      expect(tester.widget<Text>(field('line-serial-note')).data, contains('At most 1000'));
      expect(tester.widget<ElevatedButton>(field('line-confirm')).onPressed, isNull);
    });

    testWidgets('where the operation does not create serial numbers, a serial number is still one unit', (tester) async {
      service.context = const LineContext(code: 'outgoing', createLots: false);
      await openAdd(tester);

      await typeSerial(tester, 't');

      expect(field('line-qty-locked'), findsOneWidget);
      expect(field('line-serial-note'), findsNothing);
    });
  });

  group('editing a line that has no serial number yet', () {
    const gear = LineProduct(
      id: 13,
      displayName: '[GR] Gear',
      code: 'GR',
      tracking: 'serial',
      unit: LinePlace(1, 'Units'),
    );

    // A receipt line of ten with no serial number yet — Edit Product, as in the
    // screenshot where typing one dropped the ten to one.
    InventoryItem plainLine({double quantity = 10}) => InventoryItem(
      id: 41,
      productId: 13,
      locationId: 4,
      name: 'Gear',
      productCode: '[GR]',
      quantity: quantity,
      theoreticalQuantity: 10,
      moveLineId: 41,
      moveId: 300,
      tracking: 'serial',
    );

    setUp(() {
      service.products = [chair, paint, gear];
      service.context = const LineContext(code: 'incoming', createLots: true, existingLots: false);
      service.values = const LineValues(unit: LinePlace(1, 'Units'));
      service.serialAssignment = const SerialAssignment(allowed: true, remaining: 10);
    });

    Future<void> openLine(WidgetTester tester, {InventoryItem? item}) async {
      final it = item ?? plainLine();
      await open(tester, controllerFor(LineOperation.picking, item: it), item: it);
      await settle(tester);
    }

    Future<void> typeSerial(WidgetTester tester, String text) async {
      await tester.enterText(field('line-lot'), text);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('typing a serial number does not drop the ten to one', (tester) async {
      await openLine(tester);
      expect(field('line-qty-locked'), findsNothing);

      await typeSerial(tester, 'mm');

      expect(field('line-qty-locked'), findsNothing, reason: '"One per serial number" would lose nine units');
      expect(find.text('One per serial number'), findsNothing);
    });

    testWidgets('it says what will be made, under the serial number', (tester) async {
      await openLine(tester);

      await typeSerial(tester, 'mm');

      final note = tester.widget<Text>(field('line-serial-note'));
      expect(note.data, contains('10 serial numbers will be made'));
      expect(note.data, contains('mm0 … mm9'));
    });

    testWidgets('Confirm numbers them, closes the form and says how many', (tester) async {
      await openLine(tester);
      await typeSerial(tester, 'mm');

      await tester.tap(field('line-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(provider.calls['assignSerialNumbers'], containsPair('firstSerial', 'mm'));
      expect(provider.calls['assignSerialNumbers'], containsPair('count', 10));
      expect(provider.calls['assignSerialNumbers'], containsPair('moveId', 300));
      expect(provider.calls.containsKey('updateTransferLine'), isFalse);
      expect(closedWith, isTrue);
      expect(find.text('10 serial numbers assigned'), findsOneWidget);
    });

    testWidgets('a smaller quantity makes that many, and the note follows it', (tester) async {
      final item = plainLine();
      final controller = controllerFor(LineOperation.picking, item: item);
      await open(tester, controller, item: item);
      await settle(tester);
      await typeSerial(tester, 'SN009');

      controller.setQuantity(3);
      await tester.pump();

      expect(tester.widget<Text>(field('line-serial-note')).data, contains('SN009 … SN011'));
    });

    testWidgets('a line that already has a serial number is still one unit', (tester) async {
      service.values = const LineValues(lotName: 'KEEP', unit: LinePlace(1, 'Units'));
      final item = InventoryItem(
        id: 41,
        productId: 13,
        locationId: 4,
        name: 'Gear',
        productCode: '[GR]',
        quantity: 1,
        theoreticalQuantity: 1,
        moveLineId: 41,
        moveId: 300,
        tracking: 'serial',
        lotName: 'KEEP',
      );
      await openLine(tester, item: item);

      await typeSerial(tester, 'other');

      expect(field('line-qty-locked'), findsOneWidget);
      expect(field('line-serial-note'), findsNothing);
    });

    testWidgets('where Odoo does not offer the numbering, a serial number is still one unit', (tester) async {
      service.serialAssignment = SerialAssignment.none;
      await openLine(tester);

      await typeSerial(tester, 'mm');

      expect(field('line-qty-locked'), findsOneWidget);
      expect(field('line-serial-note'), findsNothing);
    });

    testWidgets('one of several units of one needs no comment', (tester) async {
      await openLine(tester, item: plainLine(quantity: 1));

      await typeSerial(tester, 'mm');

      expect(field('line-serial-note'), findsNothing);
      expect(field('line-qty-locked'), findsNothing, reason: 'free to raise, as when adding');
    });
  });

  group('assigning serial numbers', () {
    const gear = LineProduct(
      id: 13,
      displayName: '[GR] Gear',
      code: 'GR',
      tracking: 'serial',
      unit: LinePlace(1, 'Units'),
    );

    // A receipt line of ten, with the serial number `mm` typed on it: one serial
    // number is one unit, so the ten need ten of them.
    InventoryItem gearLine({int productId = 13, String tracking = 'serial', int? moveId = 300}) => InventoryItem(
      id: 41,
      productId: productId,
      locationId: 4,
      name: 'Gear',
      productCode: '[GR]',
      quantity: 10,
      theoreticalQuantity: 10,
      moveLineId: 41,
      moveId: moveId,
      tracking: tracking,
      lotName: 'mm',
    );

    setUp(() {
      service.products = [chair, paint, gear];
      service.context = const LineContext(code: 'incoming', createLots: true, existingLots: false);
      service.values = const LineValues(lotName: 'mm', unit: LinePlace(1, 'Units'));
      service.serialAssignment = const SerialAssignment(allowed: true, remaining: 10);
    });

    Future<void> openLine(WidgetTester tester, {InventoryItem? item}) async {
      final it = item ?? gearLine();
      await open(tester, controllerFor(LineOperation.picking, item: it), item: it);
      await settle(tester);
    }

    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(field('line-assign-serials'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('a serial-numbered line has the button where Odoo offers it', (tester) async {
      await openLine(tester);

      expect(field('line-assign-serials'), findsOneWidget);
      expect(find.text('Assign serial numbers'), findsOneWidget);
    });

    testWidgets('and not where Odoo does not', (tester) async {
      service.serialAssignment = SerialAssignment.none;
      await openLine(tester);

      expect(field('line-assign-serials'), findsNothing);
    });

    testWidgets('nor for a product that is not serial-numbered', (tester) async {
      await openLine(tester, item: gearLine(productId: 12, tracking: 'lot'));

      expect(field('line-assign-serials'), findsNothing);
      expect(service.serialAssignmentAsked, isEmpty, reason: 'nothing to ask Odoo about');
    });

    testWidgets('nor when a line is being added', (tester) async {
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-assign-serials'), findsNothing);
    });

    testWidgets('it starts from the serial number typed and from what the line still needs', (tester) async {
      service.serialAssignment = const SerialAssignment(allowed: true, remaining: 7);
      await openLine(tester);

      await openDialog(tester);

      expect(field('serials-dialog'), findsOneWidget);
      expect(tester.widget<TextField>(field('serials-first')).controller!.text, 'mm');
      expect(tester.widget<TextField>(field('serials-count')).controller!.text, '7');
      expect(find.byKey(const Key('serials-hint')), findsOneWidget);
    });

    testWidgets('assigning sends them to Odoo, closes the form and says how many', (tester) async {
      await openLine(tester);
      await openDialog(tester);

      await tester.enterText(field('serials-first'), 'SN001');
      await tester.enterText(field('serials-count'), '10');
      await tester.tap(find.text('Assign'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(provider.calls['assignSerialNumbers'], {
        'itemId': 41,
        'moveId': 300,
        'firstSerial': 'SN001',
        'count': 10,
        'changes': isEmpty,
      });
      expect(closedWith, isTrue);
      expect(find.text('10 serial numbers assigned'), findsOneWidget);
    });

    testWidgets('a first serial number is needed, and nothing is sent without it', (tester) async {
      await openLine(tester);
      await openDialog(tester);

      await tester.enterText(field('serials-first'), '   ');
      await tester.tap(find.text('Assign'));
      await tester.pump();

      expect(find.text('Enter the first serial number.'), findsOneWidget);
      expect(field('serials-dialog'), findsOneWidget);
      expect(provider.calls.containsKey('assignSerialNumbers'), isFalse);
    });

    testWidgets('so is a count, within what one assignment may make', (tester) async {
      await openLine(tester);
      await openDialog(tester);

      await tester.enterText(field('serials-count'), '0');
      await tester.tap(find.text('Assign'));
      await tester.pump();
      expect(find.text('Enter how many serial numbers to assign.'), findsOneWidget);

      await tester.enterText(field('serials-count'), '5000');
      await tester.tap(find.text('Assign'));
      await tester.pump();
      expect(find.textContaining('At most 1000 serial numbers'), findsOneWidget);
      expect(provider.calls.containsKey('assignSerialNumbers'), isFalse);
    });

    testWidgets('cancelling sends nothing and leaves the form as it was', (tester) async {
      await openLine(tester);
      await openDialog(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(field('serials-dialog'), findsNothing);
      expect(field('line-assign-serials'), findsOneWidget);
      expect(provider.calls.containsKey('assignSerialNumbers'), isFalse);
      expect(closedWith, isNull);
    });

    testWidgets('what Odoo refuses is said in its words, and the form stays open', (tester) async {
      provider.failure = ValidationException('Serial number SN003 is already on this transfer.');
      await openLine(tester);
      await openDialog(tester);

      await tester.enterText(field('serials-first'), 'SN001');
      await tester.tap(find.text('Assign'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('Serial number SN003 is already on this transfer.'), findsOneWidget);
      expect(field('line-assign-serials'), findsOneWidget, reason: 'still open');
      expect(closedWith, isNull);
    });
  });

  group('the fields of a transfer', () {
    testWidgets('a receipt asks for a destination and no source', (tester) async {
      service.context = const LineContext(code: 'incoming');
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-destination'), findsOneWidget);
      expect(field('line-source'), findsNothing);
    });

    testWidgets('a delivery asks for a source and no destination', (tester) async {
      service.context = const LineContext(code: 'outgoing');
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-source'), findsOneWidget);
      expect(field('line-destination'), findsNothing);
    });

    testWidgets('an internal transfer asks for both', (tester) async {
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-source'), findsOneWidget);
      expect(field('line-destination'), findsOneWidget);
    });

    testWidgets('without Storage Locations there are no places to choose', (tester) async {
      service.groups = const LineGroups();
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-source'), findsNothing);
      expect(field('line-destination'), findsNothing);
    });

    testWidgets('packages and an owner appear with their groups', (tester) async {
      service.groups = const LineGroups(multiLocations: true, packages: true, owners: true);
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-package'), findsOneWidget);
      expect(field('line-result-package'), findsOneWidget);
      expect(field('line-owner'), findsOneWidget);
    });

    testWidgets('and not without them', (tester) async {
      service.groups = const LineGroups(multiLocations: true);
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-package'), findsNothing);
      expect(field('line-result-package'), findsNothing);
      expect(field('line-owner'), findsNothing);
    });

    testWidgets('the container package is Odoo 19 and 20 Enterprise\'s', (tester) async {
      service.context = const LineContext(code: 'internal');
      for (final (compat, shown) in [
        (const OdooCompat(18), false),
        (const OdooCompat(19), true),
        (const OdooCompat(20), true),
        (const OdooCompat(19, hasStockBarcode: false), false),
      ]) {
        OdooCompat.debugCurrent = compat;
        await open(tester, controllerFor(LineOperation.picking));
        await settle(tester);

        expect(field('line-outermost-package'), shown ? findsOneWidget : findsNothing, reason: '$compat');

        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('the fields of an order and a count', () {
    testWidgets('a component has a source, no destination, no packages', (tester) async {
      service.context = const LineContext(code: 'mrp_operation');
      await open(tester, controllerFor(LineOperation.manufacturing, documentId: 5));
      await settle(tester);

      expect(find.text('Add Component'), findsOneWidget);
      expect(field('line-source'), findsOneWidget);
      expect(field('line-destination'), findsNothing);
      expect(field('line-package'), findsNothing);
    });

    testWidgets('a count asks for the counted quantity and shows what is on hand', (tester) async {
      provider.onHand = 9;
      await open(tester, controllerFor(LineOperation.count, documentId: null));
      await settle(tester);

      expect(find.text('Physical Inventory'), findsOneWidget);
      expect(find.textContaining('Counted Quantity', findRichText: true), findsOneWidget);
      expect(find.byKey(const Key('line-on-hand')), findsNothing, reason: 'no product chosen yet');
      expect(field('line-destination'), findsNothing);
    });
  });

  group('after a product is chosen', () {
    testWidgets('a count shows what is on hand, and can be confirmed', (tester) async {
      provider.onHand = 9;
      final controller = controllerFor(LineOperation.count, documentId: null);
      await open(tester, controller);
      await settle(tester);

      await controller.selectProduct(chair);
      await settle(tester);

      expect(find.text('On Hand: 9.00'), findsOneWidget);
      expect(tester.widget<ElevatedButton>(field('line-confirm')).onPressed, isNotNull);
    });

    testWidgets('a transfer does not list where else the product is', (tester) async {
      service.context = const LineContext(code: 'internal', source: LinePlace(4, 'WH/Stock'));
      service.quants = [
        const StockQuant(id: 90, location: LinePlace(8, 'WH/Stock/Shelf 1'), quantity: 12),
      ];
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller);
      await settle(tester);

      await controller.selectProduct(chair);
      await settle(tester);

      expect(field('line-quants'), findsNothing);
      expect(find.text('Quantity in Stock'), findsNothing);
    });

    testWidgets('Confirm saves it and closes with true', (tester) async {
      service.context = const LineContext(code: 'internal', source: LinePlace(4, 'WH/Stock'), destination: LinePlace(9, 'WH/Out'));
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller);
      await settle(tester);

      await controller.selectProduct(chair);
      await settle(tester);
      await tester.ensureVisible(field('line-confirm'));
      await tester.tap(field('line-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(provider.calls['addPickingProduct']!['productId'], 11);
      expect(closedWith, isTrue);
    });

    testWidgets('while it saves nothing in the form can be changed or closed',
        (tester) async {
      service.context = const LineContext(code: 'internal', source: LinePlace(4, 'WH/Stock'), destination: LinePlace(9, 'WH/Out'));
      provider.saveGate = Completer<void>();
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller);
      await settle(tester);
      await controller.selectProduct(chair);
      await settle(tester);

      await tester.ensureVisible(field('line-confirm'));
      await tester.tap(field('line-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Saving...'), findsOneWidget);
      expect(tester.widget<BusyLock>(find.byType(BusyLock)).busy, isTrue);

      // The quantity, the product and the sheet itself are all out of reach.
      final quantity = controller.quantity;
      await tester.tap(field('line-qty-plus'), warnIfMissed: false);
      await tester.tap(field('line-qty-preset-10'), warnIfMissed: false);
      await tester.pump();
      expect(controller.quantity, quantity, reason: 'the quantity did not move');

      await tester.tap(field('line-close'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(field('line-sheet'), findsOneWidget, reason: 'the sheet is still open');
      expect(closedWith, isNull);

      // Odoo answers: the sheet closes with the save.
      provider.saveGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(closedWith, isTrue);
    });

    testWidgets('and is editable again when Odoo refuses', (tester) async {
      service.context = const LineContext(code: 'internal', source: LinePlace(4, 'WH/Stock'), destination: LinePlace(9, 'WH/Out'));
      provider
        ..saveGate = Completer<void>()
        ..failure = Exception('check_company');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller);
      await settle(tester);
      await controller.selectProduct(chair);
      await settle(tester);

      await tester.ensureVisible(field('line-confirm'));
      await tester.tap(field('line-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<BusyLock>(find.byType(BusyLock)).busy, isTrue);

      provider.saveGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(tester.widget<BusyLock>(find.byType(BusyLock)).busy, isFalse);
      final quantity = controller.quantity;
      await tester.ensureVisible(field('line-qty-plus'));
      await tester.tap(field('line-qty-plus'));
      await tester.pump();
      expect(controller.quantity, quantity + 1, reason: 'the form works again');
    });

    testWidgets('Odoo refusing leaves the form open to be fixed', (tester) async {
      service.context = const LineContext(code: 'internal', source: LinePlace(4, 'WH/Stock'), destination: LinePlace(9, 'WH/Out'));
      provider.failure = Exception('check_company');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller);
      await settle(tester);

      await controller.selectProduct(chair);
      await settle(tester);
      await tester.ensureVisible(field('line-confirm'));
      await tester.tap(field('line-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(closedWith, isNull);
      expect(find.byKey(const ValueKey('fields')), findsOneWidget);
      expect(tester.widget<ElevatedButton>(field('line-confirm')).onPressed, isNotNull,
          reason: 'it can be saved again');

      // The error is shown — in the app's notification, over the sheet (the
      // page's snack bar would be hidden behind it), at the bottom of the screen
      // like the page's snack bar.
      expect(find.text('Error'), findsOneWidget);
      expect(find.textContaining('check_company'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      final notice = tester.getRect(find.text('Error'));
      expect(notice.top, greaterThan(tester.getRect(field('line-sheet')).top),
          reason: 'over the sheet, not above it');
      final screenHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(notice.bottom, lessThanOrEqualTo(screenHeight), reason: 'on the screen');
      expect(notice.top, greaterThan(screenHeight / 2), reason: 'at the bottom, not the top');
    });
  });


  group('the opening', () {
    testWidgets('is a fixed part of the screen, not the whole of it', (tester) async {
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking), size: const Size(420, 900));
      await settle(tester);

      final rect = tester.getRect(field('line-sheet'));
      expect(rect.height, 900 * OperationLineSheet.openFraction);
      expect(rect.bottom, 900, reason: 'it sits on the bottom edge');
      expect(rect.top, greaterThan(100), reason: 'the screen behind it is still seen');
    });

    testWidgets('does not change size when the form takes the skeleton\'s place', (tester) async {
      final gate = Completer<void>();
      final controller = LineFormController(
        operation: LineOperation.picking,
        provider: provider,
        companyId: 1,
        service: _Slow(gate),
        documentId: 7,
      );
      await open(tester, controller, size: const Size(420, 900));
      final skeleton = tester.getRect(field('line-sheet'));

      gate.complete();
      await settle(tester);
      final form = tester.getRect(field('line-sheet'));

      expect(form, skeleton);
    });

    testWidgets('nor when a product is chosen and more fields appear', (tester) async {
      service.context = const LineContext(code: 'internal');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(420, 900));
      await settle(tester);
      final before = tester.getRect(field('line-sheet'));

      await controller.selectProduct(chair);
      await settle(tester);

      expect(tester.getRect(field('line-sheet')), before);
    });

    testWidgets('the fields scroll inside it, and the buttons stay in view', (tester) async {
      service.context = const LineContext(code: 'internal');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(360, 640));
      await settle(tester);
      await controller.selectProduct(chair);
      await settle(tester);

      expect(sheetScroll(tester).position.maxScrollExtent, greaterThan(0), reason: 'more than fits');
      final sheet = tester.getRect(field('line-sheet'));
      for (final key in ['line-close', 'line-confirm']) {
        final rect = tester.getRect(field(key));
        expect(rect.bottom, lessThanOrEqualTo(sheet.bottom), reason: key);
        expect(rect.top, greaterThanOrEqualTo(sheet.top), reason: key);
      }

      // Scrolling to the end moves the fields, not the buttons.
      final confirmBefore = tester.getRect(field('line-confirm'));
      sheetScroll(tester).position.jumpTo(sheetScroll(tester).position.maxScrollExtent);
      await tester.pump();
      expect(tester.getRect(field('line-confirm')), confirmBefore);
    });

    test('is the same part of any screen, and never more than the screen', () {
      for (final height in [480.0, 640.0, 800.0, 1024.0]) {
        final media = MediaQueryData(size: Size(400, height));
        expect(OperationLineSheet.heightFor(media), height * OperationLineSheet.openFraction);
        expect(OperationLineSheet.heightFor(media), lessThan(height));
      }
    });
  });

  group('with the keyboard up', () {
    testWidgets('the sheet rides on it, and keeps its buttons above it', (tester) async {
      service.context = const LineContext(code: 'internal');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(420, 900));
      await settle(tester);

      await keyboard(tester, 300);

      final rect = tester.getRect(field('line-sheet'));
      expect(rect.bottom, 900 - 300, reason: 'on top of the keyboard');
      expect(rect.top, greaterThanOrEqualTo(0), reason: 'not above the screen');
      expect(rect.height, lessThan(900 * OperationLineSheet.openFraction), reason: 'gave way to the keyboard');
      expect(tester.getRect(field('line-confirm')).bottom, lessThanOrEqualTo(600));
    });

    testWidgets('it opens up again when the keyboard goes', (tester) async {
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking), size: const Size(420, 900));
      await settle(tester);
      final before = tester.getRect(field('line-sheet'));

      await keyboard(tester, 300);
      await keyboard(tester, 0);

      expect(tester.getRect(field('line-sheet')), before);
    });

    testWidgets('the quantity being typed is in view above it', (tester) async {
      service.context = const LineContext(code: 'internal');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(360, 640));
      await settle(tester);
      await controller.selectProduct(chair);
      await settle(tester);

      await tester.ensureVisible(field('line-qty'));
      await tester.tap(field('line-qty'));
      await keyboard(tester, 300);

      final rect = tester.getRect(field('line-qty'));
      final sheet = tester.getRect(field('line-sheet'));
      expect(rect.bottom, lessThanOrEqualTo(640 - 300), reason: 'not behind the keyboard');
      expect(rect.top, greaterThanOrEqualTo(sheet.top), reason: 'inside the sheet');
    });

    testWidgets('a lot being typed is in view above it', (tester) async {
      service.context = const LineContext(code: 'incoming', createLots: true, existingLots: false, destination: LinePlace(9, 'WH/Stock'));
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(360, 640));
      await settle(tester);
      await controller.selectProduct(paint);
      await settle(tester);

      await tester.ensureVisible(field('line-lot'));
      await tester.tap(field('line-lot'));
      await keyboard(tester, 300);
      await tester.enterText(field('line-lot'), 'LOT-77');
      await tester.pump(const Duration(milliseconds: 400));

      final rect = tester.getRect(field('line-lot'));
      expect(rect.bottom, lessThanOrEqualTo(640 - 300));
      expect(rect.top, greaterThanOrEqualTo(tester.getRect(field('line-sheet')).top));
    });

    testWidgets('what is typed in a lot to choose stays, and is the lot saved',
        (tester) async {
      service.context = const LineContext(code: 'internal', createLots: false, existingLots: true, source: LinePlace(4, 'WH/Stock'));
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(360, 640));
      await settle(tester);
      await controller.selectProduct(paint);
      await settle(tester);

      await tester.ensureVisible(field('line-lot'));
      await tester.tap(field('line-lot'));
      await keyboard(tester, 300);
      await tester.enterText(field('line-lot'), 'LOT-77');
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.descendant(of: field('line-lot'), matching: find.text('LOT-77')),
        findsWidgets,
        reason: 'the letters are not erased as they are typed',
      );
      expect(controller.lotName, 'LOT-77');
    });
  });

  group('the quantity', () {
    testWidgets('a pill of − number +, typed in place, with Clear, 10, 50, 100', (tester) async {
      service.context = const LineContext(code: 'internal');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(420, 900));
      await settle(tester);
      await controller.selectProduct(chair);
      await settle(tester);

      await tester.enterText(field('line-qty'), '7');
      await settle(tester);
      expect(controller.quantity, 7, reason: 'typed');

      await tester.tap(field('line-qty-plus'));
      await settle(tester);
      expect(controller.quantity, 8);
      await tester.tap(field('line-qty-minus'));
      await settle(tester);
      expect(controller.quantity, 7);

      await tester.ensureVisible(field('line-qty-preset-50'));
      await settle(tester);
      await tester.tap(field('line-qty-preset-50'));
      await settle(tester);
      expect(controller.quantity, 50, reason: 'a quick value sets the quantity');
      await tester.ensureVisible(field('line-qty-preset-clear'));
      await settle(tester);
      await tester.tap(field('line-qty-preset-clear'));
      await settle(tester);
      expect(controller.quantity, 0);
      expect(field('line-qty-minus'), findsOneWidget);
    });
  });

  group('adding to a document that is done', () {
    testWidgets('the product can still be searched and scanned: its field is not locked', (tester) async {
      provider.currentPickingState = 'done';
      service.context = const LineContext(code: 'mrp_operation');
      await open(tester, controllerFor(LineOperation.manufacturing, documentId: 5), size: const Size(420, 900));
      await settle(tester);

      expect(find.text('Add Component'), findsOneWidget);
      expect(find.byIcon(Icons.qr_code_scanner), findsOneWidget, reason: 'the scan button');
      expect(field('line-scan'), findsOneWidget);
      expect(find.byType(AppSearchField<LineProduct>), findsOneWidget);
      expect(find.byKey(const Key('line-product')), findsOneWidget);
    });

    testWidgets('a line of it keeps its product', (tester) async {
      provider.currentPickingState = 'done';
      await open(
        tester,
        controllerFor(LineOperation.picking, item: line(moveId: 9)),
        item: line(moveId: 9),
        size: const Size(420, 900),
      );
      await settle(tester);

      expect(field('line-scan'), findsNothing);
      expect(find.byType(AppSearchField<LineProduct>), findsNothing);
    });
  });

  group('the product dropdown', () {
    Finder option(String text) => find.text(text).last;

    testWidgets('its list is white like the sheet, raised off it by elevation', (tester) async {
      service.products = catalogue();
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking), size: const Size(420, 900));
      await settle(tester);

      await tester.tap(field('line-product'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      final list = tester.widget<Material>(
        find.ancestor(of: option('[P1] Product 1'), matching: find.byType(Material)).first,
      );
      final sheetGround = (tester.widget<Container>(
        find.descendant(of: field('line-sheet'), matching: find.byType(Container)).first,
      ).decoration! as BoxDecoration).color;
      expect(sheetGround, AppSurfaces.light.card);
      expect(list.color, const Color(0xFFFFFFFF), reason: 'white, not a grey fill');
      expect(list.elevation, greaterThan(0), reason: 'elevation is what sets it apart');
      expect(list.shape ?? list.borderRadius, isNotNull);
      // No outline, no custom shadow, no lines between its rows.
      expect(
        find.descendant(of: field('line-product-field-list'), matching: find.byType(Divider)),
        findsNothing,
      );
      final custom = find.ancestor(
        of: option('[P1] Product 1'),
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && (w.decoration as BoxDecoration).boxShadow != null,
        ),
      );
      expect(custom, findsNothing, reason: 'the shadow is the elevation\'s, not a drawn one');
    });

    testWidgets('the elevation\'s shadow is not cut off at the side of the list', (tester) async {
      service.products = catalogue();
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking), size: const Size(420, 900));
      await settle(tester);

      final scroll = tester.getRect(field('line-scroll'));
      final sheet = tester.getRect(field('line-sheet'));
      final input = tester.getRect(find.byType(TextField).first);

      expect(scroll.left, sheet.left, reason: 'the scroll area spans the whole sheet');
      expect(scroll.right, sheet.right);
      expect(input.left, greaterThan(scroll.left + 10), reason: 'room beside the list for its shadow');
    });

    testWidgets('its list is in the space above the keyboard', (tester) async {
      service.products = catalogue();
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking), size: const Size(360, 640));
      await settle(tester);

      await tester.tap(field('line-product'));
      await keyboard(tester, 300);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      for (final row in ['[P1] Product 1', '[P2] Product 2', '[P3] Product 3']) {
        final rect = tester.getRect(option(row));
        expect(rect.bottom, lessThanOrEqualTo(640 - 300), reason: '$row is not behind the keyboard');
        expect(rect.top, greaterThanOrEqualTo(0), reason: '$row is on screen');
      }
    });

    testWidgets('the list scrolls on its own, to the last product, and the sheet stays', (tester) async {
      service.products = catalogue();
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking), size: const Size(360, 640));
      await settle(tester);

      await tester.tap(field('line-product'));
      await keyboard(tester, 300);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final sheetOffset = sheetScroll(tester).position.pixels;

      expect(find.text('[P30] Product 30'), findsNothing, reason: 'not built until scrolled to');
      final onList = tester.getCenter(option('[P2] Product 2'));
      for (var i = 0; i < 20 && find.text('[P30] Product 30').evaluate().isEmpty; i++) {
        await tester.dragFrom(onList, const Offset(0, -120));
        await tester.pump(const Duration(milliseconds: 300));
      }

      // On to the end of the list, so the last row is wholly in the box.
      for (var i = 0; i < 3; i++) {
        await tester.dragFrom(onList, const Offset(0, -120));
        await tester.pump(const Duration(milliseconds: 300));
      }

      expect(find.text('[P30] Product 30'), findsOneWidget, reason: 'the whole list is reachable');
      final last = tester.getRect(option('[P30] Product 30'));
      final box = tester.getRect(
        find.ancestor(of: option('[P30] Product 30'), matching: find.byType(Material)).first,
      );
      expect(box.bottom, lessThanOrEqualTo(640 - 300), reason: 'the list ends above the keyboard');
      expect(last.bottom, lessThanOrEqualTo(box.bottom), reason: 'the last row is wholly in the list');
      expect(sheetScroll(tester).position.pixels, sheetOffset, reason: 'the sheet did not move with it');
      expect(
        MediaQuery.of(tester.element(field('line-sheet'))).viewInsets.bottom,
        300,
        reason: 'the keyboard stayed',
      );
    });

    testWidgets('a tap on a row chooses it and puts the keyboard away', (tester) async {
      service.products = catalogue();
      service.context = const LineContext(code: 'internal');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(360, 640));
      await settle(tester);

      await tester.tap(field('line-product'));
      await keyboard(tester, 300);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.tap(option('[P2] Product 2'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(controller.product?.id, 102);
      expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()), reason: 'the keyboard is put away');
    });

    testWidgets('typing narrows the list, still above the keyboard', (tester) async {
      service.products = catalogue();
      service.context = const LineContext(code: 'internal');
      await open(tester, controllerFor(LineOperation.picking), size: const Size(360, 640));
      await settle(tester);

      await tester.tap(field('line-product'));
      await keyboard(tester, 300);
      await tester.enterText(find.descendant(of: field('line-product'), matching: find.byType(TextField)).first, 'Product 2');
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      final rect = tester.getRect(option('[P2] Product 2'));
      expect(rect.bottom, lessThanOrEqualTo(640 - 300));
      expect(find.text('[P1] Product 1'), findsNothing, reason: 'narrowed');
    });
  });

  group('the buttons', () {
    testWidgets('Confirm waits for a product', (tester) async {
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(tester.widget<ElevatedButton>(field('line-confirm')).onPressed, isNull);
    });

    testWidgets('the cross closes it without saving', (tester) async {
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      await tester.tap(field('line-close'));
      await tester.pump(const Duration(milliseconds: 500));

      expect(closedWith, isNull);
      expect(provider.calls, isEmpty);
    });

    testWidgets('an existing line has no Delete: that is in the card\'s menu', (tester) async {
      await open(tester, controllerFor(LineOperation.picking, item: line()), item: line(), size: const Size(420, 900));
      await settle(tester);

      expect(field('line-delete'), findsNothing);
      expect(find.text('DELETE'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('an edit saves what changed and closes with true', (tester) async {
      service.values = const LineValues(source: LinePlace(4, 'WH/Stock'));
      final controller = controllerFor(LineOperation.picking, item: line());
      await open(tester, controller, item: line());
      await settle(tester);
      expect(tester.widget<ElevatedButton>(field('line-confirm')).onPressed, isNull, reason: 'nothing changed yet');

      controller.setQuantity(3);
      await tester.pump();

      await tester.tap(field('line-confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(provider.calls, contains('updateTransferLine'));
      expect(closedWith, isTrue);
    });
  });

  group('under the product\'s name', () {
    testWidgets('there is no picture, reference or barcode: the name is all there is', (tester) async {
      service.context = const LineContext(code: 'internal');
      final controller = controllerFor(LineOperation.picking);
      await open(tester, controller, size: const Size(420, 900));
      await settle(tester);

      await controller.selectProduct(
        const LineProduct(
          id: 21,
          displayName: 'Plain Chair',
          code: 'PL',
          barcode: '2013378556671',
          image: 'iVBORw0KGgo=',
          tracking: 'none',
        ),
      );
      await settle(tester);

      expect(field('line-product-caption'), findsNothing);
      expect(find.textContaining('2013378556671'), findsNothing);
      expect(find.text('[PL]'), findsNothing);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('nor on an edit of a line', (tester) async {
      service.products = [chair];
      await open(tester, controllerFor(LineOperation.picking, item: line(moveId: 9)), item: line(moveId: 9), size: const Size(420, 900));
      await settle(tester);

      expect(field('line-product-caption'), findsNothing);
      expect(find.textContaining('4711'), findsNothing);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('what a scan took from the code is still said', (tester) async {
      service.context = const LineContext(code: 'internal');
      final controller = LineFormController(
        operation: LineOperation.picking,
        provider: provider,
        companyId: 1,
        service: service,
        documentId: 7,
        scanResolver: (_) async => const ScannedEntryDefaults(searchTerm: 'chair', quantity: 3),
      );
      await open(tester, controller, size: const Size(420, 900));
      await settle(tester);

      await controller.applyScan('label');
      await settle(tester);

      expect(find.textContaining('From barcode'), findsOneWidget);
    });
  });

  group('the product', () {
    testWidgets('an existing line shows its product, not editable', (tester) async {
      await open(tester, controllerFor(LineOperation.picking, item: line(moveId: 9)), item: line(moveId: 9));
      await settle(tester);

      expect(find.text('[CH] Office Chair'), findsWidgets);
      expect(field('line-scan'), findsNothing, reason: 'a line\'s product is not changed');
    });

    testWidgets('a new line has a scan button', (tester) async {
      await open(tester, controllerFor(LineOperation.picking));
      await settle(tester);

      expect(field('line-scan'), findsOneWidget);
    });
  });
}

/// A service that holds the form's first reads back until told.
class _Slow extends FakeLineService {
  final Completer<void> gate;
  _Slow(this.gate);

  @override
  Future<LineGroups> fetchGroups({operations}) async {
    await gate.future;
    return groups;
  }
}
