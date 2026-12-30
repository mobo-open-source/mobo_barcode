import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/barcode_nomenclature.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';

import '../../../helpers/fake_controller.dart';
import '../../../helpers/fake_odoo.dart';

/// The Manufacturing barcode screen against an in-memory Odoo, once per release
/// whose data shape differs (16's move lines carry `reserved_uom_qty` / `qty_done`,
/// 17 and later one `quantity` + `picked`, 20 renames the move's unit field).
///
/// What Odoo itself does, per its `stock_barcode_mrp` source (17 to 20):
///
/// * the rows are the order's `move_raw_ids` / `move_byproduct_ids` — a draft
///   order has those moves and no move lines, so listing lines alone left its
///   screen empty;
/// * both fields leave scrap moves out, with a domain that differs by release;
/// * a draft order is confirmed (`action_confirm`) the first time anything is
///   saved to it.
void main() {
  for (final version in [16, 17, 18, 19, 20]) {
    group('Odoo $version', () => _manufacturing(version));
  }
}

const _frame = 11;
const _wheel = 12;
const _bike = 20;
const _sawdust = 21;

/// A product no order asks for: adding it is what creates a move.
const _glue = 22;

void _manufacturing(int version) {
  late FakeOdoo odoo;
  late CountProvider provider;
  final is16 = version == 16;
  final uomField = version >= 20 ? 'uom_id' : 'product_uom';

  Map<String, dynamic> line({
    required int id,
    required int move,
    required int product,
    required double reserved,
    double done = 0,
    bool picked = false,
  }) => {
    'id': id,
    'move_id': move,
    'product_id': product,
    'lot_id': false,
    'location_id': 4,
    'location_dest_id': 8,
    if (is16) ...{'reserved_uom_qty': reserved, 'qty_done': done},
    if (!is16) ...{'quantity': picked ? done : reserved, 'picked': picked},
  };

  Map<String, dynamic> move({
    required int id,
    required int product,
    required double demand,
    String state = 'draft',
    List<int> lines = const [],
    Map<String, dynamic> extra = const {},
  }) => {
    'id': id,
    'product_id': product,
    'product_uom_qty': demand,
    // Demand per unit of the order (4 bikes).
    'unit_factor': demand / 4,
    'manual_consumption': false,
    'reserved_availability': demand,
    uomField: 1,
    'state': state,
    'location_id': 4,
    'location_dest_id': 8,
    'has_tracking': 'none',
    'move_line_ids': lines,
    ...extra,
  };

  /// A manufacturing order of 4 bikes: two components (frame 4, wheel 8), a
  /// by-product (sawdust 1) and the finished-product move, plus a *scrap* move
  /// of the frame — it carries the order in `raw_material_production_id` but is
  /// not in `move_raw_ids`, which is what excludes it in every release.
  FakeOdoo database({
    required String state,
    List<Map<String, dynamic>> lines = const [],
    List<int> frameLines = const [],
    List<int> wheelLines = const [],
    bool scrapped = true,
    String bikeTracking = 'none',
  }) {
    final open = state == 'draft' ? 'draft' : 'confirmed';
    return FakeOdoo(
      relations: const {
        'stock.move.line.move_id': 'stock.move',
        'stock.move.line.product_id': 'product.product',
        'stock.move.line.location_id': 'stock.location',
        'stock.move.line.location_dest_id': 'stock.location',
        'stock.move.product_id': 'product.product',
        'stock.move.location_id': 'stock.location',
        'stock.move.location_dest_id': 'stock.location',
        'stock.move.product_uom': 'uom.uom',
        'stock.move.uom_id': 'uom.uom',
        'mrp.production.product_id': 'product.product',
        'mrp.production.location_src_id': 'stock.location',
        'mrp.production.location_dest_id': 'stock.location',
        'mrp.production.production_location_id': 'stock.location',
        'mrp.production.company_id': 'res.company',
        'stock.move.company_id': 'res.company',
      },
      methods: {
        // Odoo 17 to 20 carry `qty_producing` over to the component lines;
        // 16 has no such public method, so a call to it there fails the test.
        if (!is16)
          'mrp.production.set_qty_producing': (args, kwargs) {
            final mo = odoo.tables['mrp.production']!.firstWhere(
              (r) => r['id'] == (args[0] as List).first,
            );
            final ratio =
                (mo['qty_producing'] as num) / (mo['product_qty'] as num);
            for (final moveId in (mo['move_raw_ids'] as List).cast<int>()) {
              final m = odoo.tables['stock.move']!.firstWhere(
                (r) => r['id'] == moveId,
              );
              for (final l in odoo.tables['stock.move.line']!) {
                if (l['move_id'] != moveId) continue;
                l['quantity'] = (m['product_uom_qty'] as num) * ratio;
                l['picked'] = true;
              }
            }
            return true;
          },
        // What confirming does: the moves are confirmed and stock reserved,
        // which is what creates the lines.
        'mrp.production.action_confirm': (args, kwargs) {
          final mo = odoo.tables['mrp.production']!.firstWhere(
            (r) => r['id'] == (args[0] as List).first,
          );
          if (mo['state'] != 'draft') return true;
          mo['state'] = 'confirmed';
          var nextLine = 900;
          for (final moveId in (mo['move_raw_ids'] as List).cast<int>()) {
            final m = odoo.tables['stock.move']!.firstWhere(
              (r) => r['id'] == moveId,
            );
            m['state'] = 'assigned';
            final id = nextLine++;
            odoo.tables['stock.move.line']!.add(
              line(
                id: id,
                move: moveId,
                product: m['product_id'] as int,
                reserved: (m['product_uom_qty'] as num).toDouble(),
              ),
            );
            m['move_line_ids'] = [id];
          }
          return true;
        },
      },
      tables: {
        'stock.location': [
          {'id': 4, 'name': 'Stock', 'display_name': 'WH/Stock'},
          {'id': 8, 'name': 'Production', 'display_name': 'Virtual/Production'},
        ],
        'uom.uom': [
          {'id': 1, 'name': 'Units', 'rounding': 0.01},
        ],
        'stock.lot': <Map<String, dynamic>>[],
        'res.company': [
          {'id': 1, 'name': 'YourCompany'},
        ],
        'product.product': [
          for (final p in [
            (_frame, '[FRAME] Bike Frame', '1111'),
            (_wheel, '[WHEEL] Wheel', '2222'),
            (_bike, '[BIKE] Bike', '3333'),
            (_sawdust, '[DUST] Sawdust', '4444'),
            (_glue, '[GLUE] Glue', '5555'),
          ])
            {
              'id': p.$1,
              'display_name': p.$2,
              'barcode': p.$3,
              'default_code': p.$2.substring(1, p.$2.indexOf(']')),
              'code': p.$2.substring(1, p.$2.indexOf(']')),
              'tracking': p.$1 == _bike ? bikeTracking : 'none',
              'uom_id': 1,
              'is_storable': true,
            },
        ],
        'mrp.production': [
          {
            'id': 5,
            'name': 'WH/MO/00005',
            'state': state,
            'product_id': _bike,
            'product_qty': 4.0,
            'qty_producing': 0.0,
            'qty_produced': 0.0,
            'use_auto_consume_components_lots': false,
            'location_src_id': 4,
            'location_dest_id': 4,
            'production_location_id': 8,
            'company_id': 1,
            // `move_raw_ids` leaves the scrap move (105) out.
            'move_raw_ids': [101, 102],
            'move_finished_ids': [103, 104],
            'move_byproduct_ids': [104],
          },
        ],
        'stock.move': [
          move(id: 101, product: _frame, demand: 4, state: open, lines: frameLines),
          move(id: 102, product: _wheel, demand: 8, state: open, lines: wheelLines),
          move(id: 103, product: _bike, demand: 4, state: open),
          move(id: 104, product: _sawdust, demand: 1, state: open),
          if (scrapped)
            move(
              id: 105,
              product: _frame,
              demand: 1,
              state: 'done',
              lines: const [150],
              extra: const {'raw_material_production_id': 5, 'scrapped': true},
            ),
        ],
        'stock.move.line': [
          if (scrapped)
            // Lower id than the real lines: first in any unordered search.
            line(
              id: 150,
              move: 105,
              product: _frame,
              reserved: 1,
              done: 1,
              picked: true,
            ),
          ...lines,
        ],
      },
    );
  }

  void use(FakeOdoo db) {
    odoo = db;
    provider = CountProvider(CountInventoryService());
    OdooCompat.debugCurrent = OdooCompat(version);
    CountProvider.callKw = odoo.call;
    CountInventoryService.callKw = odoo.call;
    BarcodeScanResolver.callRpc = fakeBarcodeController(odoo);
    BarcodeScanResolver.callKw = odoo.call;
    BarcodeScanResolver.retryDelay = Duration.zero;
    BarcodeNomenclatureService.invalidate();
    BarcodeNomenclatureService.activeCompanyId = () async => null;
  }

  tearDown(() {
    OdooCompat.debugCurrent = null;
    CountProvider.callKw = OdooSessionManager.callKwWithCompany;
    CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
    BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
    BarcodeScanResolver.callRpc = OdooSessionManager.safeCallRPC;
    BarcodeScanResolver.retryDelay = const Duration(milliseconds: 250);
    BarcodeNomenclatureService.invalidate();
  });

  List<InventoryItem> components() => [
    for (final i in provider.items)
      if (!i.isByProduct) i,
  ];
  List<InventoryItem> byProducts() => [
    for (final i in provider.items)
      if (i.isByProduct) i,
  ];
  Map<String, dynamic> row(String model, int id) =>
      odoo.tables[model]!.firstWhere((r) => r['id'] == id);
  bool confirmedOnce() => odoo.calls.any(
    (c) => c['model'] == 'mrp.production' && c['method'] == 'action_confirm',
  );

  group('a draft order', () {
    setUp(() => use(database(state: 'draft')));

    test('lists its components as demand instead of an empty screen', () async {
      await provider.load(5);

      expect(provider.loadError, isNull);
      expect(provider.currentPickingState, 'draft');
      expect(provider.isManufacturingDraft, isTrue);

      final rows = components();
      expect([for (final r in rows) r.productId], [_frame, _wheel]);
      expect([for (final r in rows) r.theoreticalQuantity], [4, 8]);
      expect([for (final r in rows) r.quantity], [0, 0]);
      expect(rows.every((r) => r.isDemandOnly), isTrue);
    });

    test('keeps the by-product apart from the components', () async {
      await provider.load(5);

      expect([for (final r in byProducts()) r.productId], [_sawdust]);
      expect(components().any((r) => r.productId == _sawdust), isFalse);
    });

    test('shows the finished product from the order, 0 of 4', () async {
      await provider.load(5);

      final header = provider.producingProd!;
      expect(header.productId, _bike);
      expect(header.name, 'Bike');
      expect(header.quantity, 0);
      expect(header.theoreticalQuantity, 4);
    });

    test('never lists the scrap move, though it points at the order', () async {
      await provider.load(5);

      expect(provider.items.any((r) => r.moveId == 105), isFalse);
      expect(provider.items.any((r) => r.moveLineId == 150), isFalse);
    });

    test('the first scan confirms the order, and the rows keep their demand',
        () async {
      await provider.load(5);

      await provider.scanBarcode(
        barcode: '1111',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );
      await provider.load(5, keepScanState: true);

      expect(confirmedOnce(), isTrue);
      expect(provider.isManufacturingDraft, isFalse);
      final rows = components();
      expect(rows.every((r) => r.moveLineId != null), isTrue);
      // The reservation line's quantity is the demand, not something done: the
      // scanned frame shows 1 of 4, the untouched wheels 0 of 8.
      expect([for (final r in rows) r.theoreticalQuantity], [4, 8]);
      expect([for (final r in rows) r.quantity], [1, 0]);
    });

    test('a scanned component confirms the order first, then counts', () async {
      await provider.load(5);

      final result = await provider.scanBarcode(
        barcode: '1111',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );

      expect(result['success'], isTrue, reason: '$result');
      expect(confirmedOnce(), isTrue);
      expect(row('mrp.production', 5)['state'], 'confirmed');
      final lines = [
        for (final l in odoo.tables['stock.move.line']!)
          if (l['move_id'] == 101) l,
      ];
      expect(lines, hasLength(1));
      expect(is16 ? lines.single['qty_done'] : lines.single['quantity'], 1);
      if (!is16) expect(lines.single['picked'], true);
    });

    test('a typed quantity on a demand row confirms, then lands on its line',
        () async {
      await provider.load(5);
      final wheel = components().firstWhere((r) => r.productId == _wheel);

      await provider.updatePickingQuantity(
        item: wheel,
        quantity: 3,
        companyId: 1,
      );

      expect(confirmedOnce(), isTrue);
      final moveLines = [
        for (final l in odoo.tables['stock.move.line']!)
          if (l['move_id'] == 102) l,
      ];
      expect(moveLines, hasLength(1));
      expect(is16 ? moveLines.single['qty_done'] : moveLines.single['quantity'], 3);
      final shown = components().firstWhere((r) => r.productId == _wheel);
      expect(shown.quantity, 3);
      expect(shown.theoreticalQuantity, 8);
    });

    test('editing the produced quantity confirms the order first', () async {
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 1);

      expect(confirmedOnce(), isTrue);
      expect(row('mrp.production', 5)['qty_producing'], 1);
    });

    test('a scan shows a pending card while it is processed, then removes it',
        () async {
      await provider.load(5);

      final pending = <int>[];
      provider.addListener(() => pending.add(provider.pendingCards));

      await provider.scanBarcode(
        barcode: '1111',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );
      await provider.load(5, keepScanState: true, silent: true);

      expect(pending.any((p) => p >= 1), isTrue);
      expect(pending.last, 0);
      expect(provider.isWorking, isFalse);
    });

    test('a scan that matches nothing does not confirm the order', () async {
      await provider.load(5);

      await provider.scanBarcode(
        barcode: 'NOPE',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );

      expect(confirmedOnce(), isFalse);
      expect(row('mrp.production', 5)['state'], 'draft');
    });
  });

  group('a confirmed order waiting for stock', () {
    // Frame reserved (line 201); the wheels are not — a move and no line, the
    // same empty-row situation as a draft order.
    setUp(
      () => use(
        database(
          state: 'confirmed',
          frameLines: const [201],
          lines: [line(id: 201, move: 101, product: _frame, reserved: 4)],
        ),
      ),
    );

    test('lists the reserved line and the unreserved demand, in BoM order',
        () async {
      await provider.load(5);

      final rows = components();
      expect([for (final r in rows) r.productId], [_frame, _wheel]);
      expect(rows[0].moveLineId, 201);
      expect(rows[0].theoreticalQuantity, 4);
      expect(rows[1].isDemandOnly, isTrue);
      expect(rows[1].theoreticalQuantity, 8);
    });

    test('does not list the scrapped frame next to the real one', () async {
      await provider.load(5);

      expect(components().where((r) => r.productId == _frame), hasLength(1));
      expect(provider.items.any((r) => r.moveLineId == 150), isFalse);
    });

    test('scanning the frame counts the reserved line, not the scrap line',
        () async {
      await provider.load(5);

      final result = await provider.scanBarcode(
        barcode: '1111',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );

      expect(result['success'], isTrue, reason: '$result');
      final real = row('stock.move.line', 201);
      expect(is16 ? real['qty_done'] : real['quantity'], 1);
      final scrap = row('stock.move.line', 150);
      expect(is16 ? scrap['qty_done'] : scrap['quantity'], 1,
          reason: 'the scrap line must be left alone');
      expect(confirmedOnce(), isFalse, reason: 'not a draft');
    });

    test('a quantity typed on the unreserved wheels creates their own line',
        () async {
      await provider.load(5);
      final wheel = components().firstWhere((r) => r.productId == _wheel);

      await provider.updatePickingQuantity(
        item: wheel,
        quantity: 2,
        companyId: 1,
      );

      final created = [
        for (final l in odoo.tables['stock.move.line']!)
          if (l['move_id'] == 102) l,
      ];
      expect(created, hasLength(1));
      expect(created.single['production_id'], 5);
      expect(is16 ? created.single['qty_done'] : created.single['quantity'], 2);
      expect(confirmedOnce(), isFalse);
    });

    test('the header counts toward the order quantity after a scan of the bike',
        () async {
      await provider.load(5);

      final result = await provider.scanBarcode(
        barcode: '3333',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );

      expect(result['success'], isTrue, reason: '$result');
      expect(row('mrp.production', 5)['qty_producing'], 1);
      await provider.load(5, keepScanState: true);
      expect(provider.producingProd!.quantity, 1);
      expect(provider.producingProd!.theoreticalQuantity, 4,
          reason: 'of the order quantity, not of what is done');
    });
  });

  /// What the components have consumed, on whichever field the release keeps
  /// it: the move's `quantity_done` in 16, the picked lines' `quantity` after.
  double consumed(int moveId) {
    if (is16) {
      return (row('stock.move', moveId)['quantity_done'] as num?)
              ?.toDouble() ??
          0;
    }
    return [
      for (final l in odoo.tables['stock.move.line']!)
        if (l['move_id'] == moveId && l['picked'] == true)
          (l['quantity'] as num).toDouble(),
    ].fold<double>(0, (a, b) => a + b);
  }

  bool carriedOver() => odoo.calls.any(
    (c) =>
        c['method'] == 'set_qty_producing' ||
        (c['model'] == 'stock.move' && c['method'] == 'write'),
  );

  group('editing the produced quantity', () {
    List<Map<String, dynamic>> reserved() => [
      line(id: 201, move: 101, product: _frame, reserved: 4),
      line(id: 202, move: 102, product: _wheel, reserved: 8),
    ];

    void confirmedOrder({String tracking = 'none', String state = 'confirmed'}) =>
        use(
          database(
            state: state,
            frameLines: const [201],
            wheelLines: const [202],
            lines: reserved(),
            bikeTracking: tracking,
          ),
        );

    test('carries over to the components, in proportion', () async {
      confirmedOrder();
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 2);

      expect(row('mrp.production', 5)['qty_producing'], 2);
      // 2 of 4 bikes: half of the frame (4) and of the wheels (8).
      expect(consumed(101), 2);
      expect(consumed(102), 4);
    });

    test('scanning what is made produces one more each time', () async {
      confirmedOrder();
      await provider.load(5);

      for (var i = 0; i < 2; i++) {
        final result = await provider.scanBarcode(
          barcode: '3333',
          pickingId: 5,
          companyId: 1,
          isManufacture: true,
        );
        expect(result['success'], isTrue, reason: '$result');
        await provider.load(5, keepScanState: true, silent: true);
      }

      expect(row('mrp.production', 5)['qty_producing'], 2);
      // As for 2 bikes typed on the card, and not the difference on top of it.
      expect(consumed(101), 2);
      expect(consumed(102), 4);
    });

    test('goes down as well as up', () async {
      confirmedOrder();
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 3);
      await provider.updateProduction(moid: 5, quantity: 1);

      expect(consumed(101), 1);
      expect(consumed(102), 2);
    });

    test('reloads without the loading shimmer or emptying the screen',
        () async {
      confirmedOrder();
      await provider.load(5);

      final before = provider.items.length;
      final loading = <bool>[];
      final rowCounts = <int>[];
      provider.addListener(() {
        loading.add(provider.isLoading);
        rowCounts.add(provider.items.length);
      });

      await provider.updateProduction(moid: 5, quantity: 1);

      expect(loading, isNotEmpty);
      expect(loading, everyElement(isFalse),
          reason: 'a stepper tap must not blink the screen to the shimmer');
      expect(rowCounts, everyElement(before),
          reason: 'the rows are swapped in one step, never cleared first');
    });

    test('shows on the Producing card, out of the order quantity', () async {
      confirmedOrder();
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 2);

      expect(provider.producingProd!.quantity, 2);
      expect(provider.producingProd!.theoreticalQuantity, 4);
    });

    test('on a draft order confirms it first, then carries over', () async {
      use(database(state: 'draft'));
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 2);

      expect(confirmedOnce(), isTrue);
      expect(consumed(101), 2);
      expect(consumed(102), 4);
    });

    test('is allowed on a done order, which has no moves to carry it to',
        () async {
      confirmedOrder(state: 'done');
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 3);

      expect(row('mrp.production', 5)['qty_producing'], 3);
      expect(carriedOver(), isFalse);
      expect(provider.producingProd!.quantity, 3);
    });

    test('is refused on a cancelled order', () async {
      confirmedOrder(state: 'cancel');
      await provider.load(5);

      expect(
        () => provider.updateProduction(moid: 5, quantity: 1),
        throwsA(isA<Exception>()),
      );
      expect(row('mrp.production', 5)['qty_producing'], 0);
    });

    test('cannot go below zero', () async {
      confirmedOrder();
      await provider.load(5);

      expect(
        () => provider.updateProduction(moid: 5, quantity: -1),
        throwsA(isA<Exception>()),
      );
    });

    test(
      version >= 19
          ? 'a serial-tracked order takes more than one unit'
          : 'a serial-tracked order is held to one unit',
      () async {
        confirmedOrder(tracking: 'serial');
        await provider.load(5);

        final edit = provider.updateProduction(moid: 5, quantity: 2);

        if (version >= 19) {
          await edit;
          expect(row('mrp.production', 5)['qty_producing'], 2);
        } else {
          await expectLater(
            edit,
            throwsA(
              predicate(
                (e) => e.toString().contains('create a new MO'),
              ),
            ),
          );
          expect(row('mrp.production', 5)['qty_producing'], 0);
        }
      },
    );
  });

  // A component added to an order — from the form or by a scan — has to arrive
  // with the move it belongs to. Enterprise's `stock_barcode_mrp` links a line
  // sent without one; Community links nothing, so such a line was accepted and
  // then never listed and never consumed. These run against a database that
  // links nothing, so what is asserted is what the app itself sends.
  group('a component added to the order', () {
    setUp(
      () => use(
        database(
          state: 'confirmed',
          frameLines: const [201],
          lines: [line(id: 201, move: 101, product: _frame, reserved: 4)],
        ),
      ),
    );

    String qty() => is16 ? 'qty_done' : 'quantity';
    List<Map<String, dynamic>> created(String model) => [
      for (final r in odoo.tables[model]!)
        if ((r['id'] as int) >= 1000) r,
    ];

    test('is given a move of its own, and the line points at it', () async {
      await provider.load(5);

      await provider.addComponents(
        productionId: 5,
        quantity: 3,
        productId: _glue,
        locationId: 4,
      );

      final move = created('stock.move').single;
      expect(move['raw_material_production_id'], 5);
      expect(move.containsKey('production_id'), isFalse);
      expect(move['product_id'], _glue);
      final line = created('stock.move.line').single;
      expect(line['move_id'], move['id'], reason: 'a line with no move is lost');
      expect(line['production_id'], 5);
      expect(line[qty()], 3);
      if (!is16) {
        expect(line['picked'], true, reason: 'unpicked reads as 0 and is dropped');
      }
    });

    test('is taken from the place chosen and consumed into Production', () async {
      await provider.load(5);

      await provider.addComponents(
        productionId: 5,
        quantity: 1,
        productId: _glue,
        locationId: 6,
      );

      final move = created('stock.move').single;
      final line = created('stock.move.line').single;
      // Production is 8. The order's own finished-goods location (4 here) as a
      // destination makes a Stock-to-Stock move that consumes nothing.
      for (final place in [move, line]) {
        expect(place['location_id'], 6);
        expect(place['location_dest_id'], 8);
      }
    });

    test('goes on the move the order already has for that product', () async {
      await provider.load(5);

      await provider.addComponents(
        productionId: 5,
        quantity: 2,
        productId: _wheel,
        locationId: 4,
      );

      expect(created('stock.move'), isEmpty, reason: 'no duplicate move');
      expect(created('stock.move.line').single['move_id'], 102);
    });

    test('keeps its lot and owner', () async {
      await provider.load(5);

      await provider.addComponents(
        productionId: 5,
        quantity: 1,
        productId: _glue,
        locationId: 4,
        lotId: 41,
        ownerId: 21,
      );

      final line = created('stock.move.line').single;
      expect(line['lot_id'], 41);
      expect(line['owner_id'], 21);
      expect(line.containsKey('lot_name'), isFalse);
    });

    test('a by-product is the order\'s output, going where it was asked to', () async {
      await provider.load(5);

      await provider.addComponents(
        productionId: 5,
        quantity: 1,
        productId: _glue,
        locationId: 4,
        destinationLocationId: 6,
        byProduct: true,
      );

      final move = created('stock.move').single;
      expect(move['production_id'], 5);
      expect(move.containsKey('raw_material_production_id'), isFalse);
      // Made in Production, put away at the place chosen.
      expect(move['location_id'], 8);
      expect(move['location_dest_id'], 6);
      final line = created('stock.move.line').single;
      expect(line['move_id'], move['id']);
      expect(line['location_id'], 8);
      expect(line['location_dest_id'], 6);
    });

    test('a scan of a product the order has no move for makes the move too', () async {
      await provider.load(5);

      final result = await provider.scanBarcode(
        barcode: '5555',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );

      expect(result['success'], isTrue, reason: '$result');
      final move = created('stock.move').single;
      expect(move['raw_material_production_id'], 5);
      expect(move['location_dest_id'], 8);
      final line = created('stock.move.line').single;
      expect(line['move_id'], move['id']);
      expect(line['location_dest_id'], 8);
      expect(line[qty()], 1);
      if (!is16) expect(line['picked'], true);
    });
  });

  group('the lot being produced', () {
    final lotField = version >= 19 ? 'lot_producing_ids' : 'lot_producing_id';

    void order({String state = 'confirmed', String tracking = 'lot'}) => use(
      database(
        state: state,
        frameLines: const [201],
        lines: [line(id: 201, move: 101, product: _frame, reserved: 4)],
        bikeTracking: tracking,
      ),
    );

    List<Map<String, dynamic>> lots() => odoo.tables['stock.lot']!;

    test('is created, stored in the release\'s own field, and shown', () async {
      order();
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 1, lotName: 'LOT-1');

      expect(lots(), hasLength(1));
      expect(lots().single['product_id'], _bike);
      final lotId = lots().single['id'];
      expect(
        row('mrp.production', 5)[lotField],
        version >= 19 ? [lotId] : lotId,
      );
      expect(provider.producingProd!.lotName, 'LOT-1');
    });

    test('an existing lot is reused, not created twice', () async {
      order();
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 1, lotName: 'LOT-1');
      await provider.updateProduction(moid: 5, quantity: 2, lotName: 'LOT-1');

      expect(lots(), hasLength(1));
    });

    test('is ignored for a product that is not tracked', () async {
      order(tracking: 'none');
      await provider.load(5);

      await provider.updateProduction(moid: 5, quantity: 1, lotName: 'LOT-1');

      expect(lots(), isEmpty);
      expect(row('mrp.production', 5).containsKey(lotField), isFalse);
    });

    test(
      version >= 19
          ? 'cannot be changed on a done order — the lines would not follow'
          : 'can be changed on a done order — the finished lines follow',
      () async {
        order(state: 'done');
        await provider.load(5);

        final edit = provider.updateProduction(
          moid: 5,
          quantity: 1,
          lotName: 'LOT-2',
        );

        if (version >= 19) {
          await expectLater(edit, throwsA(isA<Exception>()));
          expect(lots(), isEmpty);
        } else {
          await edit;
          expect(lots(), hasLength(1));
        }
      },
    );
  });

  group('a finished order', () {
    setUp(
      () => use(
        database(
          state: 'done',
          frameLines: const [201],
          lines: [line(id: 201, move: 101, product: _frame, reserved: 4, done: 4, picked: true)],
        ),
      ),
    );

    test('refuses a scan, as Odoo does ("This order is already done")', () async {
      await provider.load(5);

      final result = await provider.scanBarcode(
        barcode: '1111',
        pickingId: 5,
        companyId: 1,
        isManufacture: true,
      );

      expect(result['success'], isFalse);
      expect(result['reason'], 'order_closed');
      expect(result['message'], 'This order is already done');
      final writes = odoo.calls.where(
        (c) =>
            c['model'] == 'stock.move.line' &&
            (c['method'] == 'write' || c['method'] == 'create'),
      );
      expect(writes, isEmpty);
    });
  });

  test('a finished order lists only what was consumed', () async {
    use(
      database(
        state: 'done',
        frameLines: const [201],
        wheelLines: const [202],
        lines: [
          line(id: 201, move: 101, product: _frame, reserved: 4, done: 4, picked: true),
          line(id: 202, move: 102, product: _wheel, reserved: 8, done: 8, picked: true),
        ],
      ),
    );
    // Done moves are never offered as demand.
    for (final m in odoo.tables['stock.move']!) {
      if (m['id'] != 105) m['state'] = 'done';
    }

    await provider.load(5);

    expect(components().every((r) => !r.isDemandOnly), isTrue);
    expect([for (final r in components()) r.moveLineId], [201, 202]);
    expect(provider.isManufacturingDraft, isFalse);
  });
}
