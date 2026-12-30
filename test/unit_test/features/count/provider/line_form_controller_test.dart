import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/model/line_form_data.dart';
import 'package:mobo_barcode/features/count/model/line_form_spec.dart';
import 'package:mobo_barcode/features/count/providers/line_form_controller.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';

import '../line_form_fakes.dart';

/// The line form's logic — what is loaded, what each field starts as, and what is
/// saved or deleted for each operation — with no widgets, on Odoo 16 to 20 and on
/// Community.
void main() {
  late FakeLineService service;
  late FakeLineProvider provider;

  const chair = LineProduct(
    id: 11,
    displayName: '[CH] Office Chair',
    code: 'CH',
    barcode: '4711',
    tracking: 'none',
    unit: LinePlace(1, 'Units'),
  );
  const paint = LineProduct(id: 12, displayName: '[PNT] Paint', code: 'PNT', tracking: 'lot', unit: LinePlace(2, 'kg'));
  const gear = LineProduct(id: 13, displayName: '[GR] Gear', code: 'GR', tracking: 'serial', unit: LinePlace(1, 'Units'));

  setUp(() {
    service = FakeLineService()..products = [chair, paint, gear];
    provider = FakeLineProvider();
    OdooCompat.debugCurrent = const OdooCompat(18);
  });

  tearDown(() => OdooCompat.debugCurrent = null);

  LineFormController form(
    LineOperation operation, {
    InventoryItem? item,
    int? documentId = 7,
    bool isBatch = false,
    bool byProduct = false,
    int? pickingTypeId,
    int? excludeProductId,
    ScanResolver? scan,
  }) => LineFormController(
    operation: operation,
    provider: provider,
    companyId: 1,
    service: service,
    editItem: item,
    documentId: documentId,
    isBatch: isBatch,
    byProduct: byProduct,
    pickingTypeId: pickingTypeId,
    excludeProductId: excludeProductId,
    scanResolver: scan,
  );

  InventoryItem line({
    int id = 41,
    double quantity = 2,
    double demand = 0,
    int? moveId,
    bool demandOnly = false,
    String? tracking,
    int productId = 11,
  }) => InventoryItem(
    id: demandOnly ? -9 : id,
    productId: productId,
    locationId: 4,
    name: 'Office Chair',
    productCode: '[CH]',
    quantity: quantity,
    theoreticalQuantity: demand,
    moveLineId: demandOnly ? null : id,
    moveId: moveId,
    tracking: tracking ?? 'none',
  );

  group('loading', () {
    test('the form is not ready until what it needs is known', () async {
      final f = form(LineOperation.picking);
      expect(f.ready, isFalse);

      await f.load();

      expect(f.ready, isTrue);
    });

    test('a transfer: starts from its own source and destination', () async {
      service.context = const LineContext(
        code: 'internal',
        source: LinePlace(4, 'WH/Stock'),
        destination: LinePlace(9, 'WH/Output'),
        companyId: 1,
      );
      final f = form(LineOperation.picking);

      await f.load();

      expect(f.source, const LinePlace(4, 'WH/Stock'));
      expect(f.destination, const LinePlace(9, 'WH/Output'));
      expect(f.spec.showSourceLocation, isTrue);
    });

    test('an order\'s component starts from the order\'s source', () async {
      service.context = const LineContext(
        code: 'mrp_operation',
        source: LinePlace(4, 'WH/Stock'),
        destination: LinePlace(8, 'WH/Finished'),
      );
      final f = form(LineOperation.manufacturing);

      await f.load();

      expect(f.source, const LinePlace(4, 'WH/Stock'));
      expect(f.destination, isNull);
    });

    test('an order\'s by-product goes to the order\'s destination', () async {
      service.context = const LineContext(
        code: 'mrp_operation',
        source: LinePlace(4, 'WH/Stock'),
        destination: LinePlace(8, 'WH/Finished'),
      );
      final f = form(LineOperation.manufacturing, byProduct: true);

      await f.load();

      expect(f.destination, const LinePlace(8, 'WH/Finished'));
      expect(f.source, isNull);
    });

    test('a count starts with nothing chosen', () async {
      final f = form(LineOperation.count, documentId: null);

      await f.load();

      expect(f.source, isNull);
      expect(f.product, isNull);
      expect(f.spec.quantityLabel, 'Counted Quantity');
    });

    test('a document that cannot be read still gives a form', () async {
      service.contextFailure = Exception('offline');
      final f = form(LineOperation.picking);

      await f.load();

      expect(f.ready, isTrue);
      expect(f.context.code, isNull);
    });

    test('the groups decide the blocks', () async {
      service.groups = const LineGroups(multiLocations: false, packages: true);
      final f = form(LineOperation.picking);

      await f.load();
      await f.selectProduct(chair);

      expect(f.spec.showSourceLocation, isFalse);
      expect(f.spec.showSourcePackage, isTrue);
      expect(f.spec.showOwner, isFalse);
    });
  });

  group('choosing a product', () {
    test('starts again from one, with no lot', () async {
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(paint);
      f.setQuantity(7);
      f.setLot(const LinePlace(41, 'LOT-A'));

      await f.selectProduct(chair);

      expect(f.quantity, 1);
      expect(f.lot, isNull);
      expect(f.unit, const LinePlace(1, 'Units'));
    });

    test('a count reads what is on hand, and the location if it has none', () async {
      provider.onHand = 9;
      final f = form(LineOperation.count, documentId: null);
      await f.load();

      await f.selectProduct(chair);

      expect(f.onHand, 9);
      expect(f.source, const LinePlace(8, 'WH/Stock'));
      expect(f.loadingDetails, isFalse);
    });

    test('a transfer does not read where else the product is', () async {
      service.quants = [
        const StockQuant(id: 90, location: LinePlace(8, 'WH/Stock'), quantity: 12),
      ];
      final f = form(LineOperation.picking);
      await f.load();

      await f.selectProduct(chair);

      expect(f.quants, isEmpty, reason: 'Quantity in Stock is not shown');
    });

    test('is shown loading while its details are read', () async {
      final f = form(LineOperation.picking);
      await f.load();
      final seen = <bool>[];
      f.addListener(() => seen.add(f.loadingDetails));

      await f.selectProduct(chair);

      expect(seen.first, isTrue);
      expect(seen.last, isFalse);
    });

    test('a batch\'s new line starts from the transfer that moves the product', () async {
      provider.target = (pickingId: 21, locationId: 5, locationDestId: 6);
      final f = form(LineOperation.picking, isBatch: true);
      await f.load();

      await f.selectProduct(chair);

      expect(f.source?.id, 5);
      expect(f.destination?.id, 6);
    });

    test('a new count waits for its location, which is read with what is on hand', () async {
      final f = form(LineOperation.count, documentId: null);
      await f.load();

      final choosing = f.selectProduct(chair);
      expect(f.canSave, isFalse);
      expect(f.problem, 'Loading the product');
      await choosing;

      expect(f.canSave, isTrue);
    });

    test('a product cleared forgets what was read for it', () async {
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(chair);

      f.clearProduct();

      expect(f.product, isNull);
      expect(f.quants, isEmpty);
      expect(f.canSave, isFalse);
    });

    test('the product an order makes is not offered', () async {
      final f = form(LineOperation.manufacturing, excludeProductId: 12);
      await f.load();

      final found = await f.searchProducts('');

      expect(found.map((p) => p.id), [11, 13]);
    });
  });

  group('the lot', () {
    test('a serial-numbered product is free until a serial number is entered',
        () async {
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(gear);
      f.setQuantity(5);

      expect(f.quantityLocked, isFalse);
      expect(f.effectiveQuantity, 5);

      f.setLotName('SN-001');

      expect(f.quantityLocked, isTrue);
      expect(f.effectiveQuantity, 1);
    });

    test('unless there is no lot field to ask for it', () async {
      service.groups = const LineGroups();
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(gear);
      f.setQuantity(5);

      expect(f.quantityLocked, isFalse);
      expect(f.effectiveQuantity, 5);
    });

    test('a lot chosen and a lot typed replace each other', () async {
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(paint);

      f.setLot(const LinePlace(41, 'LOT-A'));
      expect(f.lot?.id, 41);
      f.setLotName('NEW');
      expect(f.lot, isNull);
      expect(f.lotName, 'NEW');
      f.setLot(const LinePlace(42, 'LOT-B'));
      expect(f.lotName, '');
    });
  });

  group('quantity in stock', () {
    test('taking a line from a row takes its location, lot, package and owner', () async {
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(chair);

      f.useQuant(const StockQuant(
        id: 90,
        location: LinePlace(8, 'WH/Stock/Shelf'),
        lot: LinePlace(41, 'LOT-A'),
        package: LinePlace(5, 'PACK1'),
        owner: LinePlace(21, 'Azure'),
        quantity: 3,
      ));

      expect(f.source, const LinePlace(8, 'WH/Stock/Shelf'));
      expect(f.lot, const LinePlace(41, 'LOT-A'));
      expect(f.package, const LinePlace(5, 'PACK1'));
      expect(f.owner, const LinePlace(21, 'Azure'));
    });

    test('only into the fields the form shows', () async {
      service.groups = const LineGroups(lots: true);
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(paint);

      f.useQuant(const StockQuant(
        id: 90,
        location: LinePlace(8, 'WH/Stock/Shelf'),
        lot: LinePlace(41, 'LOT-A'),
        package: LinePlace(5, 'PACK1'),
        owner: LinePlace(21, 'Azure'),
        quantity: 3,
      ));

      expect(f.lot?.id, 41);
      expect(f.package, isNull, reason: 'no Packages group');
      expect(f.owner, isNull, reason: 'no Consignment group');
    });
  });

  group('a scan', () {
    ScanResolver resolves(String term, {double? quantity, String? lot}) =>
        (_) async => ScannedEntryDefaults(searchTerm: term, quantity: quantity, lotName: lot);

    test('chooses the product it names', () async {
      final f = form(LineOperation.picking, scan: resolves('chair'));
      await f.load();

      final note = await f.applyScan('4711');

      expect(f.product?.id, 11);
      expect(note, '');
    });

    test('and takes the quantity and the lot the label stated', () async {
      final f = form(LineOperation.picking, scan: resolves('paint', quantity: 3, lot: 'LOT-9'));
      await f.load();

      final note = await f.applyScan('label');

      expect(f.product?.id, 12);
      expect(f.quantity, 3);
      expect(f.lotName, 'LOT-9');
      expect(note, 'quantity 3, lot LOT-9');
      expect(f.scanNote, 'quantity 3, lot LOT-9');
    });

    test('a quantity is not taken for a serial number, which is one', () async {
      final f = form(
        LineOperation.picking,
        scan: resolves('gear', quantity: 3, lot: 'SN-1'),
      );
      await f.load();

      await f.applyScan('label');

      expect(f.effectiveQuantity, 1);
    });

    test('a serial product scanned with no serial number keeps its quantity',
        () async {
      final f = form(LineOperation.picking, scan: resolves('gear', quantity: 3));
      await f.load();

      await f.applyScan('label');

      expect(f.effectiveQuantity, 3);
    });

    test('a lot is not taken where the form has no lot field', () async {
      final f = form(LineOperation.picking, scan: resolves('chair', lot: 'LOT-9'));
      await f.load();

      await f.applyScan('label');

      expect(f.lotName, '');
    });

    test('a code that names nothing changes nothing', () async {
      final f = form(LineOperation.picking, scan: resolves('no such thing'));
      await f.load();

      final note = await f.applyScan('???');

      expect(note, isNull);
      expect(f.product, isNull);
    });
  });

  group('saving a product to a transfer', () {
    Future<LineFormController> ready({
      String code = 'internal',
      bool createLots = false,
      bool existingLots = true,
      LineGroups groups = LineGroups.all,
      LineProduct product = chair,
    }) async {
      service.groups = groups;
      service.context = LineContext(
        code: code,
        createLots: createLots,
        existingLots: existingLots,
        source: const LinePlace(4, 'WH/Stock'),
        destination: const LinePlace(9, 'WH/Output'),
      );
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(product);
      return f;
    }

    test('there is nothing to save until a product is chosen', () async {
      service.context = const LineContext(code: 'internal');
      final f = form(LineOperation.picking);
      await f.load();

      expect(f.canSave, isFalse);
      expect(f.problem, 'Please select a product');
      await expectLater(f.save(), throwsA(isA<StateError>()));
    });

    test('adds it with what the form shows', () async {
      OdooCompat.debugCurrent = const OdooCompat(19);
      final f = await ready();
      f.setQuantity(3);
      f.setSource(const LinePlace(5, 'WH/Stock/Shelf'));
      f.setDestination(const LinePlace(10, 'WH/Out/Dock'));
      f.setPackage(const LinePlace(30, 'PACK1'));
      f.setResultPackage(const LinePlace(31, 'PACK2'));
      f.setOutermostPackage(const LinePlace(32, 'BOX'));
      f.setOwner(const LinePlace(21, 'Azure'));

      final message = await f.save();

      expect(message, 'Product added to picking successfully');
      final call = provider.calls['addPickingProduct']!;
      expect(call['pickingId'], 7);
      expect(call['productId'], 11);
      expect(call['qtyDone'], 3);
      expect(call['locationId'], 5);
      expect(call['locationDestId'], 10);
      expect(call['packageId'], 30);
      expect(call['resultPackageId'], 31);
      expect(call['outermostPackageId'], 32);
      expect(call['ownerId'], 21);
    });

    test('a receipt has no source: the transfer\'s own is used', () async {
      final f = await ready(code: 'incoming');
      f.setSource(const LinePlace(5, 'ignored'));

      await f.save();

      final call = provider.calls['addPickingProduct']!;
      expect(call['locationId'], 4, reason: 'the form shows no source for a receipt');
      expect(call['locationDestId'], 9);
    });

    test('a delivery has no destination: the transfer\'s own is used', () async {
      final f = await ready(code: 'outgoing');
      f.setDestination(const LinePlace(10, 'ignored'));

      await f.save();

      expect(provider.calls['addPickingProduct']!['locationDestId'], 9);
    });

    test('without Storage Locations both are the transfer\'s', () async {
      final f = await ready(groups: const LineGroups());

      await f.save();

      final call = provider.calls['addPickingProduct']!;
      expect(call['locationId'], 4);
      expect(call['locationDestId'], 9);
    });

    test('fields the groups hide are not sent', () async {
      final f = await ready(groups: const LineGroups(multiLocations: true));
      f.setPackage(const LinePlace(30, 'PACK1'));
      f.setOwner(const LinePlace(21, 'Azure'));

      await f.save();

      final call = provider.calls['addPickingProduct']!;
      expect(call['packageId'], isNull);
      expect(call['ownerId'], isNull);
    });

    test('the container package is not sent on Community', () async {
      OdooCompat.debugCurrent = const OdooCompat(19, hasStockBarcode: false);
      final f = await ready();
      f.setOutermostPackage(const LinePlace(32, 'BOX'));
      f.setResultPackage(const LinePlace(31, 'PACK2'));

      await f.save();

      final call = provider.calls['addPickingProduct']!;
      expect(call['resultPackageId'], 31);
      expect(call['outermostPackageId'], isNull);
    });

    test('a receipt that creates its lots keeps the typed name on the line', () async {
      final f = await ready(code: 'incoming', createLots: true, existingLots: false, product: paint);
      f.setLotName('NEW-LOT');

      await f.save();

      final call = provider.calls['addPickingProduct']!;
      expect(call['lotNameOnLine'], 'NEW-LOT');
      expect(call['lotId'], isNull);
      expect(call['lotName'], isNull);
    });

    test('where lots are chosen, the lot chosen goes by id', () async {
      final f = await ready(code: 'outgoing', product: paint);
      f.setLot(const LinePlace(41, 'LOT-A'));

      await f.save();

      final call = provider.calls['addPickingProduct']!;
      expect(call['lotId'], 41);
      expect(call['lotNameOnLine'], isNull);
    });

    test('where lots may also be created, a typed name makes one', () async {
      final f = await ready(code: 'incoming', createLots: true, existingLots: true, product: paint);
      f.setLotName('BRAND-NEW');

      await f.save();

      final call = provider.calls['addPickingProduct']!;
      expect(call['lotName'], 'BRAND-NEW');
      expect(call['lotId'], isNull);
    });

    test('a serial number is saved as one unit', () async {
      final f = await ready(code: 'outgoing', product: gear);
      f.setLot(const LinePlace(51, 'SN-1'));
      f.setQuantity(4);

      await f.save();

      expect(provider.calls['addPickingProduct']!['qtyDone'], 1);
    });

    test('a unit other than the product\'s is sent', () async {
      final f = await ready();

      await f.save();
      expect(provider.calls['addPickingProduct']!['uomId'], isNull);
    });

    test('a transfer with no places to start from is refused, not guessed', () async {
      provider.target = null;
      final f = await ready();

      await expectLater(
        f.save(),
        throwsA(predicate((e) => e.toString().contains('Picking locations not available'))),
      );
      expect(f.submitting, isFalse);
    });

    test('Odoo refusing is passed on, and the form can be saved again', () async {
      final f = await ready();
      provider.failure = Exception('check_company');

      await expectLater(f.save(), throwsException);

      expect(f.submitting, isFalse);
      provider.failure = null;
      await f.save();
      expect(provider.calls, contains('addPickingProduct'));
    });

    test('shows it is saving while it does', () async {
      final f = await ready();
      final seen = <bool>[];
      f.addListener(() => seen.add(f.submitting));

      await f.save();

      expect(seen.first, isTrue);
      expect(seen.last, isFalse);
    });
  });

  group('saving a component to an order', () {
    Future<LineFormController> ready({
      int? documentId = 5,
      bool createComponentsLots = false,
      LineProduct product = chair,
    }) async {
      service.context = LineContext(
        code: 'mrp_operation',
        createComponentsLots: createComponentsLots,
        source: const LinePlace(4, 'WH/Stock'),
        destination: const LinePlace(8, 'WH/Finished'),
      );
      final f = form(LineOperation.manufacturing, documentId: documentId, pickingTypeId: 3);
      await f.load();
      await f.selectProduct(product);
      return f;
    }

    test('adds it from the order\'s source', () async {
      final f = await ready();
      f.setQuantity(2);

      final message = await f.save();

      expect(message, 'Component added successfully');
      final call = provider.calls['addComponents']!;
      expect(call['productionId'], 5);
      expect(call['quantity'], 2);
      expect(call['locationId'], 4);
      expect(call['destinationLocationId'], isNull, reason: 'a component has no destination');
    });

    test('from another source, when one was chosen', () async {
      final f = await ready();
      f.setSource(const LinePlace(5, 'WH/Stock/Shelf'));

      await f.save();

      expect(provider.calls['addComponents']!['locationId'], 5);
    });

    test('with a lot chosen, or one created where the order type creates them', () async {
      final f = await ready(createComponentsLots: true, product: paint);
      f.setLotName('FRESH');

      await f.save();

      expect(provider.calls['addComponents']!['lotName'], 'FRESH');
    });

    test('with an owner', () async {
      final f = await ready();
      f.setOwner(const LinePlace(21, 'Azure'));

      await f.save();

      expect(provider.calls['addComponents']!['ownerId'], 21);
    });

    test('with no order yet, starts one', () async {
      final f = await ready(documentId: null);

      final message = await f.save();

      expect(message, 'Add Product successfully');
      expect(provider.calls['addProductManufacture'], {'moveId': 3, 'productId': 11, 'quantity': 1});
    });
  });

  group('saving a count', () {
    Future<LineFormController> ready({LineProduct product = chair, LineGroups groups = LineGroups.all}) async {
      service.groups = groups;
      final f = form(LineOperation.count, documentId: null);
      await f.load();
      await f.selectProduct(product);
      return f;
    }

    test('adds a counted line at the location the form holds', () async {
      final f = await ready();
      f.setQuantity(6);

      final message = await f.save();

      expect(message, 'Added to inventory successfully');
      final call = provider.calls['addInventoryCount']!;
      expect(call['productId'], 11);
      expect(call['quantity'], 6);
      expect(call['locationId'], 8, reason: 'the location read with what is on hand');
    });

    test('with a package and an owner', () async {
      final f = await ready();
      f.setPackage(const LinePlace(30, 'PACK1'));
      f.setOwner(const LinePlace(21, 'Azure'));

      await f.save();

      final call = provider.calls['addInventoryCount']!;
      expect(call['packageId'], 30);
      expect(call['ownerId'], 21);
    });

    test('a lot typed is found or created first, the count points at its id', () async {
      final f = await ready(product: paint);
      f.setLotName('LOT-NEW');

      await f.save();

      expect(provider.calls['findOrCreateLot'], {'productId': 12, 'name': 'LOT-NEW'});
      expect(provider.calls['addInventoryCount']!['lotId'], 900);
    });

    test('a lot chosen is used as it is', () async {
      final f = await ready(product: paint);
      f.setLot(const LinePlace(41, 'LOT-A'));

      await f.save();

      expect(provider.calls, isNot(contains('findOrCreateLot')));
      expect(provider.calls['addInventoryCount']!['lotId'], 41);
    });

    test('zero is a count', () async {
      final f = await ready();
      f.setQuantity(0);

      expect(f.canSave, isTrue);
      await f.save();
      expect(provider.calls['addInventoryCount']!['quantity'], 0);
    });

    test('editing one saves its quantity, and leaves its place alone', () async {
      service.values = const LineValues(
        source: LinePlace(8, 'WH/Stock'),
        lot: LinePlace(41, 'LOT-A'),
        package: LinePlace(30, 'PACK1'),
      );
      final item = InventoryItem(
        id: 90,
        productId: 12,
        locationId: 8,
        name: 'Paint',
        productCode: '[PNT]',
        quantity: 3,
        theoreticalQuantity: 10,
        tracking: 'lot',
        lotId: 41,
      );
      final f = form(LineOperation.count, item: item, documentId: null);
      await f.load();

      expect(f.product?.id, 12);
      expect(f.quantity, 3);
      expect(f.source, const LinePlace(8, 'WH/Stock'));
      expect(f.lot, const LinePlace(41, 'LOT-A'));
      expect(f.spec.sourceLocationEditable, isFalse);
      expect(f.spec.productEditable, isFalse);

      f.setQuantity(8);
      final message = await f.save();

      expect(message, 'Quantity updated successfully');
      expect(provider.calls['updateInventoryQuantity'], {'id': 90, 'quantity': 8, 'serialNumber': null});
    });
  });

  group('editing a transfer\'s line', () {
    Future<LineFormController> editing(
      InventoryItem item, {
      LineValues values = const LineValues(),
      LineOperation operation = LineOperation.picking,
      LineGroups groups = LineGroups.all,
      LineContext? context,
    }) async {
      service.values = values;
      service.groups = groups;
      service.context = context ?? const LineContext(code: 'internal');
      final f = form(operation, item: item);
      await f.load();
      return f;
    }

    test('starts from the line as it stands', () async {
      final f = await editing(
        line(quantity: 3, demand: 5, moveId: 9),
        values: const LineValues(
          source: LinePlace(4, 'WH/Stock'),
          destination: LinePlace(9, 'WH/Out'),
          package: LinePlace(30, 'PACK1'),
          owner: LinePlace(21, 'Azure'),
          lotName: 'NEW-LOT',
          unit: LinePlace(1, 'Units'),
        ),
      );

      expect(f.quantity, 3);
      expect(f.source, const LinePlace(4, 'WH/Stock'));
      expect(f.destination, const LinePlace(9, 'WH/Out'));
      expect(f.package, const LinePlace(30, 'PACK1'));
      expect(f.owner, const LinePlace(21, 'Azure'));
      expect(f.lotName, 'NEW-LOT');
      expect(f.fulfilTarget, 5, reason: 'what was reserved');
    });

    test('keeps the product of a line that belongs to a move', () async {
      final f = await editing(line(moveId: 9));

      expect(f.spec.productEditable, isFalse);
    });

    test('saves only what changed', () async {
      final f = await editing(
        line(quantity: 3),
        values: const LineValues(owner: LinePlace(21, 'Azure'), package: LinePlace(30, 'PACK1')),
      );
      f.setPackage(const LinePlace(31, 'PACK2'));

      await f.save();

      final call = provider.calls['updateTransferLine']!;
      expect(call['quantity'], isNull, reason: 'unchanged: not written, so not marked picked');
      expect(call['package'], isA<LineChange<int>>());
      expect((call['package'] as LineChange<int>).value, 31);
      expect(call['owner'], isNull, reason: 'unchanged');
      expect(call['source'], isNull);
    });

    test('a quantity changed is written', () async {
      final f = await editing(line(quantity: 3));
      f.setQuantity(5);

      await f.save();

      expect(provider.calls['updateTransferLine']!['quantity'], 5);
    });

    test('a field cleared is written as cleared', () async {
      final f = await editing(
        line(quantity: 3),
        values: const LineValues(owner: LinePlace(21, 'Azure')),
      );
      f.setOwner(null);

      await f.save();

      final change = provider.calls['updateTransferLine']!['owner'] as LineChange<int>;
      expect(change.value, isNull);
    });

    test('a row that was only a demand is given its quantity, for its line to be made', () async {
      final f = await editing(line(quantity: 0, demand: 4, demandOnly: true, moveId: 9));

      await f.save();

      expect(provider.calls['updateTransferLine']!['quantity'], 0);
    });

    test('a serial number or lot typed on the line is written', () async {
      service.context = const LineContext(code: 'incoming', createLots: true, existingLots: false);
      final f = await editing(
        line(quantity: 1, tracking: 'lot', productId: 12),
        context: const LineContext(code: 'incoming', createLots: true, existingLots: false),
      );
      f.setLotName('TYPED');

      await f.save();

      final change = provider.calls['updateTransferLine']!['lotName'] as LineChange<String>;
      expect(change.value, 'TYPED');
    });

    test('a lot chosen is written by id', () async {
      final f = await editing(
        line(quantity: 1, tracking: 'lot', productId: 12),
        context: const LineContext(code: 'outgoing'),
      );
      f.setLot(const LinePlace(41, 'LOT-A'));

      await f.save();

      final change = provider.calls['updateTransferLine']!['lot'] as LineChange<int>;
      expect(change.value, 41);
    });

    test('an order\'s line is edited the same way', () async {
      final f = await editing(
        line(quantity: 2, moveId: 9),
        operation: LineOperation.manufacturing,
        context: const LineContext(code: 'mrp_operation'),
      );
      f.setQuantity(4);

      await f.save();

      expect(provider.calls['updateTransferLine']!['quantity'], 4);
      expect(f.spec.showSourcePackage, isFalse, reason: 'an order has no packages');
    });
  });

  group('adding a serial-numbered product with a quantity above one', () {
    const receipt = LineContext(code: 'incoming', createLots: true, existingLots: false, companyId: 1);

    /// The Add Product form for the gear, with [typed] in the serial number field.
    Future<LineFormController> adding({
      String typed = 't',
      LineContext context = receipt,
      LineProduct product = gear,
    }) async {
      service.context = context;
      final f = form(LineOperation.picking);
      await f.load();
      await f.selectProduct(product);
      if (typed.isNotEmpty) f.setLotName(typed);
      return f;
    }

    test('the quantity is kept, not dropped to one, when a serial number is typed', () async {
      final f = await adding();
      f.setQuantity(10);

      expect(f.canNumberSerials, isTrue);
      expect(f.quantityLocked, isFalse);
      expect(f.effectiveQuantity, 10);
    });

    test('and says what will be made', () async {
      final f = await adding();
      f.setQuantity(10);

      expect(f.serialNote!.error, isFalse);
      expect(f.serialNote!.text, contains('10 serial numbers will be made'));
      expect(f.serialNote!.text, contains('t0 … t9'));
    });

    test('typing the serial number before the quantity leaves the quantity free', () async {
      final f = await adding();

      // The quantity is still one, and it can be raised.
      expect(f.quantityLocked, isFalse);
      expect(f.serialNote!.text, contains('A higher quantity makes more serial numbers'));
      f.setQuantity(5);
      expect(f.numbersSerials, isTrue);
      expect(f.serialNote!.text, contains('5 serial numbers will be made'));
    });

    test('saving makes that many serial numbers, counted up from the one typed', () async {
      final f = await adding(typed: 'SN001');
      f.setQuantity(10);

      final message = await f.save();

      expect(message, '10 serial numbers added to picking successfully');
      expect(provider.calls['addPickingSerials'], {
        'pickingId': 7,
        'productId': 13,
        'locationId': 4,
        'locationDestId': 9,
        'companyId': 1,
        'firstSerial': 'SN001',
        'count': 10,
        'packageId': null,
        'resultPackageId': null,
        'outermostPackageId': null,
        'ownerId': null,
        'uomId': null,
      });
      expect(provider.calls.containsKey('addPickingProduct'), isFalse);
    });

    test('a quantity of one is the one serial number, added as it always was', () async {
      final f = await adding();

      await f.save();

      expect(provider.calls.containsKey('addPickingSerials'), isFalse);
      expect(provider.calls['addPickingProduct']!['qtyDone'], 1);
      expect(provider.calls['addPickingProduct']!['lotNameOnLine'], 't');
    });

    test('a lot that exists, chosen, is one unit: the quantity is fixed at one', () async {
      final f = await adding(typed: '');
      f.setLot(const LinePlace(5, 'SN-1'));
      f.setQuantity(10);

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
      expect(f.effectiveQuantity, 1);
      expect(f.serialNote, isNull);
    });

    test('where the operation does not create serial numbers, a serial number is one unit', () async {
      final f = await adding(context: const LineContext(code: 'outgoing', createLots: false));
      f.setQuantity(10);

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
      expect(f.serialNote, isNull);
    });

    test('Odoo 16 does not offer it where the operation also uses existing lots; 17 and later do', () async {
      const both = LineContext(code: 'incoming', createLots: true, existingLots: true);

      OdooCompat.debugCurrent = const OdooCompat(16);
      final old = await adding(context: both);
      expect(old.canNumberSerials, isFalse);

      OdooCompat.debugCurrent = const OdooCompat(17);
      final newer = await adding(context: both);
      expect(newer.canNumberSerials, isTrue);
    });

    test('a product that is not serial-numbered is untouched', () async {
      final f = await adding(product: paint);
      f.setQuantity(10);

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isFalse);
      expect(f.serialNote, isNull);
    });

    test('a line already on the transfer is not numbered here: it has its own button', () async {
      service.context = receipt;
      final f = form(LineOperation.picking, item: line(productId: 13, tracking: 'serial', moveId: 300));
      await f.load();
      f.setLotName('t');
      f.setQuantity(10);

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
    });

    test('a quantity that is not whole cannot be saved', () async {
      final f = await adding();
      f.setQuantity(2.5);

      expect(f.serialNote!.error, isTrue);
      expect(f.canSave, isFalse);
      expect(f.problem, contains('whole quantity'));
    });

    test('nor one past what a single request may make', () async {
      final f = await adding();
      f.setQuantity(1001);

      expect(f.serialNote!.error, isTrue);
      expect(f.canSave, isFalse);
      expect(f.problem, contains('At most 1000'));
    });

    test('what Odoo refuses is thrown, and the form is free again', () async {
      final f = await adding(typed: 'SN001');
      f.setQuantity(10);
      provider.failure = Exception('refused');

      await expectLater(f.save(), throwsException);

      expect(f.submitting, isFalse);
    });
  });

  group('editing a line that has no serial number yet', () {
    const receipt = LineContext(
      code: 'incoming',
      createLots: true,
      existingLots: false,
      source: LinePlace(4, 'Vendors'),
      destination: LinePlace(8, 'WH/Stock'),
      companyId: 1,
    );

    /// The Edit Product form of the gear's line: [quantity] of it, no serial number.
    Future<LineFormController> editing({
      double quantity = 10,
      bool demandOnly = false,
      int? moveId = 300,
      SerialAssignment? answer,
      LineValues? values,
      LineContext context = receipt,
    }) async {
      service.context = context;
      // The line knows its own places and unit, as a line read from Odoo does: none
      // of them is a change.
      service.values =
          values ??
          const LineValues(
            source: LinePlace(4, 'Vendors'),
            destination: LinePlace(8, 'WH/Stock'),
            unit: LinePlace(1, 'Units'),
          );
      service.serialAssignment = answer ?? const SerialAssignment(allowed: true, remaining: 10);
      final f = form(
        LineOperation.picking,
        item: line(productId: 13, tracking: 'serial', moveId: moveId, quantity: quantity, demandOnly: demandOnly),
      );
      await f.load();
      await pumpEventQueue(); // what is read behind the form
      return f;
    }

    test('keeps its quantity when a serial number is typed, as adding a line does', () async {
      final f = await editing();

      f.setLotName('mm');

      expect(f.canNumberSerials, isTrue);
      expect(f.numbersSerials, isTrue);
      expect(f.quantityLocked, isFalse, reason: 'the ten units are not dropped to one');
      expect(f.effectiveQuantity, 10);
    });

    test('and says what will be made', () async {
      final f = await editing();
      f.setLotName('mm');

      expect(f.serialNote!.error, isFalse);
      expect(f.serialNote!.text, contains('10 serial numbers will be made'));
      expect(f.serialNote!.text, contains('mm0 … mm9'));
    });

    test('saving numbers them: the line being edited first, as Odoo\'s Assign Serial Numbers does', () async {
      final f = await editing();
      f.setLotName('mm');

      final message = await f.save();

      expect(message, '10 serial numbers assigned');
      expect(provider.calls['assignSerialNumbers'], {
        'itemId': 41,
        'moveId': 300,
        'firstSerial': 'mm',
        'count': 10,
        'changes': isEmpty,
      });
      expect(provider.calls.containsKey('updateTransferLine'), isFalse, reason: 'not saved as one line');
    });

    test('whatever else was changed in the form goes with it', () async {
      final f = await editing();
      f.setLotName('mm');
      f.setDestination(const LinePlace(9, 'WH/Output'));
      f.setOwner(const LinePlace(21, 'Azure'));

      await f.save();

      final changes = provider.calls['assignSerialNumbers']!['changes'] as Map;
      expect(changes['destination'], 9);
      expect(changes['owner'], 21);
      expect(changes.containsKey('source'), isFalse, reason: 'a field left alone is not given');
    });

    test('a quantity of one is the one serial number, saved as it always was', () async {
      final f = await editing(quantity: 1);
      f.setLotName('mm');

      expect(f.serialNote, isNull, reason: 'one of several units is the common case: no comment');
      await f.save();

      expect(provider.calls.containsKey('assignSerialNumbers'), isFalse);
      expect(provider.calls['updateTransferLine']!['lotName'], isA<LineChange<String>>());
    });

    test('a reserved line with nothing counted yet is counted as one when it is given a serial number', () async {
      // One of a receipt's lines of one unit: reserved, not yet picked, so nothing counted.
      final f = await editing(quantity: 0);
      f.setLotName('mm');

      expect(f.effectiveQuantity, 1, reason: 'a serial number is a unit; it is not left at nothing');
      expect(f.numbersSerials, isFalse);

      await f.save();

      expect(provider.calls.containsKey('assignSerialNumbers'), isFalse);
      final saved = provider.calls['updateTransferLine']!;
      expect(saved['quantity'], 1, reason: 'counted, as before');
      expect(saved['lotName'], isA<LineChange<String>>());
    });

    test('a row that is only a demand is numbered too', () async {
      final f = await editing(demandOnly: true, quantity: 4);
      f.setLotName('mm');

      expect(f.numbersSerials, isTrue);
      await f.save();

      expect(provider.calls['assignSerialNumbers'], containsPair('count', 4));
    });

    test('a line that already has a serial number is renamed, not numbered', () async {
      final f = await editing(
        values: const LineValues(
          lotName: 'KEEP',
          source: LinePlace(4, 'Vendors'),
          destination: LinePlace(8, 'WH/Stock'),
          unit: LinePlace(1, 'Units'),
        ),
      );
      f.setLotName('other');

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
      expect(f.serialNote, isNull);
    });

    test('so is a line whose lot is already chosen', () async {
      final f = await editing(values: const LineValues(lot: LinePlace(5, 'SN-1'), unit: LinePlace(1, 'Units')));

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
    });

    test('a lot that exists, chosen for it, is one unit', () async {
      final f = await editing();
      f.setLot(const LinePlace(5, 'SN-1'));

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
      expect(f.effectiveQuantity, 1);
    });

    test('only where Odoo offers the numbering for the move', () async {
      final f = await editing(answer: SerialAssignment.none);
      f.setLotName('mm');

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
    });

    test('and not for a line with no move', () async {
      final f = await editing(moveId: null);
      f.setLotName('mm');

      expect(f.canNumberSerials, isFalse);
      expect(f.quantityLocked, isTrue);
    });

    test('a quantity that is not whole, or too many, cannot be saved', () async {
      final f = await editing();
      f.setLotName('mm');

      f.setQuantity(2.5);
      expect(f.canSave, isFalse);
      expect(f.problem, contains('whole quantity'));

      f.setQuantity(1001);
      expect(f.canSave, isFalse);
      expect(f.problem, contains('At most 1000'));

      f.setQuantity(10);
      expect(f.canSave, isTrue);
    });

    test('what Odoo refuses is thrown, and the form is free again', () async {
      final f = await editing();
      f.setLotName('mm');
      provider.failure = Exception('refused');

      await expectLater(f.save(), throwsException);

      expect(f.submitting, isFalse);
    });

    test('the Assign serial numbers button carries what else was changed, too', () async {
      final f = await editing();
      f.setDestination(const LinePlace(9, 'WH/Output'));

      await f.assignSerialNumbers(first: 'SN001', count: 3);

      expect((provider.calls['assignSerialNumbers']!['changes'] as Map)['destination'], 9);
    });

    test('an order\'s or a count\'s line is untouched by all of this', () async {
      for (final operation in [LineOperation.count, LineOperation.manufacturing]) {
        service.context = receipt;
        service.serialAssignment = const SerialAssignment(allowed: true, remaining: 10);
        final f = form(operation, item: line(productId: 13, tracking: 'serial', moveId: 300, quantity: 10));
        await f.load();
        await pumpEventQueue();
        f.setLotName('mm');

        expect(f.canNumberSerials, isFalse, reason: '$operation');
        expect(f.numbersSerials, isFalse, reason: '$operation');
      }
    });
  });

  group('assigning serial numbers', () {
    Future<LineFormController> editing({
      LineOperation operation = LineOperation.picking,
      int productId = 13,
      String tracking = 'serial',
      int? moveId = 300,
      bool demandOnly = false,
    }) async {
      // The line knows its own unit, as a line read from Odoo does: it is not a change.
      service.values = const LineValues(unit: LinePlace(1, 'Units'));
      final f = form(
        operation,
        item: line(productId: productId, tracking: tracking, moveId: moveId, demandOnly: demandOnly),
      );
      await f.load();
      await pumpEventQueue(); // what is read behind the form
      return f;
    }

    setUp(() => service.serialAssignment = const SerialAssignment(allowed: true, remaining: 10));

    test('is offered for the line of a serial-numbered product when Odoo allows it', () async {
      final f = await editing();

      expect(f.canAssignSerials, isTrue);
      expect(f.serialsRemaining, 10);
      expect(service.serialAssignmentAsked, [300]);
    });

    test('a row that is only a demand, with no line yet, can have it too', () async {
      final f = await editing(demandOnly: true);

      expect(f.canAssignSerials, isTrue);
    });

    test('not when Odoo does not allow it', () async {
      service.serialAssignment = SerialAssignment.none;

      expect((await editing()).canAssignSerials, isFalse);
    });

    test('not for a product tracked by lot, and Odoo is not asked', () async {
      final f = await editing(productId: 12, tracking: 'lot');

      expect(f.canAssignSerials, isFalse);
      expect(service.serialAssignmentAsked, isEmpty);
    });

    test('not for a line with no move', () async {
      final f = await editing(moveId: null);

      expect(f.canAssignSerials, isFalse);
      expect(service.serialAssignmentAsked, isEmpty);
    });

    test('not when adding, nor on a count or an order', () async {
      final adding = form(LineOperation.picking);
      await adding.load();
      await pumpEventQueue();
      expect(adding.canAssignSerials, isFalse);

      for (final operation in [LineOperation.count, LineOperation.manufacturing]) {
        final f = await editing(operation: operation);
        expect(f.canAssignSerials, isFalse, reason: '$operation');
      }
      expect(service.serialAssignmentAsked, isEmpty);
    });

    test('assigning gives Odoo the line, the first serial number and the count', () async {
      final f = await editing();

      final message = await f.assignSerialNumbers(first: 'SN001', count: 10);

      expect(message, '10 serial numbers assigned');
      expect(provider.calls['assignSerialNumbers'], {
        'itemId': 41,
        'moveId': 300,
        'firstSerial': 'SN001',
        'count': 10,
        'changes': isEmpty, // nothing else was changed in the form
      });
    });

    test('one is said in the singular', () async {
      final f = await editing();

      expect(await f.assignSerialNumbers(first: 'SN001', count: 1), '1 serial number assigned');
    });

    test('the form is busy while Odoo works, and free again after', () async {
      final f = await editing();
      final gate = Completer<void>();
      provider.saveGate = gate;

      final pending = f.assignSerialNumbers(first: 'SN001', count: 3);
      await pumpEventQueue();
      expect(f.submitting, isTrue);

      gate.complete();
      await pending;
      expect(f.submitting, isFalse);
    });

    test('what Odoo refuses is thrown, and the form is free again', () async {
      final f = await editing();
      provider.failure = Exception('refused');

      await expectLater(f.assignSerialNumbers(first: 'SN001', count: 3), throwsException);

      expect(f.submitting, isFalse);
    });
  });

  group('on every release and on Community', () {
    for (final (version, enterprise) in [
      (16, true), (17, true), (18, true), (19, true), (20, true),
      (16, false), (17, false), (18, false), (19, false), (20, false),
    ]) {
      test('Odoo $version ${enterprise ? 'Enterprise' : 'Community'}: a transfer line saves', () async {
        OdooCompat.debugCurrent = OdooCompat(version, hasStockBarcode: enterprise);
        service.context = const LineContext(
          code: 'internal',
          source: LinePlace(4, 'WH/Stock'),
          destination: LinePlace(9, 'WH/Out'),
        );
        final f = form(LineOperation.picking);
        await f.load();
        await f.selectProduct(chair);
        f.setResultPackage(const LinePlace(31, 'PACK2'));
        f.setOutermostPackage(const LinePlace(32, 'BOX'));

        await f.save();

        final call = provider.calls['addPickingProduct']!;
        expect(call['resultPackageId'], 31);
        expect(call['outermostPackageId'], (version >= 19 && enterprise) ? 32 : isNull);
      });
    }
  });
}
