import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/exceptions/app_exceptions.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/count/services/line_form_service.dart';

import '../../../helpers/fake_odoo.dart';

/// Odoo's **Assign Serial Numbers**, on 16 to 20: a receipt line of ten with no
/// serial number becomes ten lines of one, numbered from the first.
///
/// The server here counts the way Odoo's `stock.lot.generate_lot_names` does (the
/// same rule, written out below), and keeps no state of its own — nothing links a
/// line to its move, nothing creates a lot — so what is checked is what the app
/// itself sends, on each release's field names.
void main() {
  /// `stock.lot.generate_lot_names(first_lot, count)`, verbatim in what it does:
  /// the last number in the name goes up and keeps its zeros; a name with no
  /// number gets a `0` and is counted from that.
  List<Map<String, dynamic>> generateLotNames(String first, int count) {
    final numbers = RegExp(r'\d+').allMatches(first).toList();
    if (numbers.isEmpty) return generateLotNames('${first}0', count);
    final initial = numbers.last.group(0)!;
    final parts = first.split(initial);
    final prefix = parts.sublist(0, parts.length - 1).join(initial);
    final suffix = parts.last;
    final start = int.parse(initial);
    return [
      for (var i = 0; i < count; i++)
        {
          'lot_name':
              '$prefix${(start + i).toString().padLeft(initial.length, '0')}$suffix',
        },
    ];
  }

  for (final version in [16, 17, 18, 19, 20]) {
    group('Odoo $version', () => _assignment(version, generateLotNames));
  }

  group('the numbering the tests rely on is Odoo\'s', () {
    test('counts up the last number and keeps its zeros', () {
      expect(
        [for (final n in generateLotNames('SN009', 3)) n['lot_name']],
        ['SN009', 'SN010', 'SN011'],
      );
      expect(
        [for (final n in generateLotNames('A1B007C', 2)) n['lot_name']],
        ['A1B007C', 'A1B008C'],
      );
    });

    test('numbers a name that has none from zero', () {
      expect(
        [for (final n in generateLotNames('mm', 3)) n['lot_name']],
        ['mm0', 'mm1', 'mm2'],
      );
    });
  });
}

void _assignment(
  int version,
  List<Map<String, dynamic>> Function(String, int) generateLotNames,
) {
  final qty = version >= 17 ? 'quantity' : 'qty_done';
  late FakeOdoo odoo;

  Map<String, dynamic> line({
    int id = 401,
    int move = 300,
    int picking = 70,
    int product = 11,
    Object lot = false,
    Object lotName = false,
    int? owner,
    int? package,
    int dest = 8,
    double demand = 10,
  }) => {
    'id': id,
    'move_id': move,
    'picking_id': picking,
    'product_id': product,
    'lot_id': lot,
    'lot_name': lotName,
    'location_id': 4,
    'location_dest_id': dest,
    'owner_id': ?owner,
    'package_id': ?package,
    if (version == 16) ...{'reserved_uom_qty': demand, 'qty_done': 0.0},
    if (version >= 17) ...{'quantity': demand, 'picked': false},
  };

  FakeOdoo database({
    bool allowed = true,
    bool useExisting = false,
    bool createsLots = true,
    List<Map<String, dynamic>>? lines,
    List<Map<String, dynamic>> lots = const [],
    double demand = 10,
  }) {
    return odoo = FakeOdoo(
      relations: const {
        'stock.move.product_id': 'product.product',
        'stock.move.picking_id': 'stock.picking',
        'stock.move.picking_type_id': 'stock.picking.type',
        'stock.move.location_id': 'stock.location',
        'stock.move.location_dest_id': 'stock.location',
        'stock.move.company_id': 'res.company',
        'stock.move.line.location_id': 'stock.location',
        'stock.move.line.location_dest_id': 'stock.location',
        'stock.move.line.owner_id': 'res.partner',
        'stock.move.line.package_id': 'stock.quant.package',
        'stock.move.line.lot_id': 'stock.lot',
        'stock.picking.picking_type_id': 'stock.picking.type',
        'stock.picking.company_id': 'res.company',
      },
      methods: {
        // Odoo 16 answers the names themselves; 17 and later `{'lot_name': name}`.
        'stock.lot.generate_lot_names': (args, kwargs) {
          final names = generateLotNames(args[0] as String, args[1] as int);
          return version == 16 ? [for (final n in names) n['lot_name']] : names;
        },
      },
      tables: {
        'stock.move': [
          {
            'id': 300,
            'product_id': 11,
            'picking_id': 70,
            'picking_type_id': 5,
            'location_id': 4,
            'location_dest_id': 8,
            'company_id': 1,
            'display_assign_serial': allowed,
            'product_uom_qty': demand,
          },
        ],
        'stock.picking': [
          {'id': 70, 'picking_type_id': 5, 'company_id': 1},
        ],
        'stock.picking.type': [
          {
            'id': 5,
            'use_create_lots': createsLots,
            'use_existing_lots': useExisting,
          },
        ],
        'stock.move.line': lines ?? [line(demand: demand)],
        'stock.lot': lots,
      },
    );
  }

  setUp(() {
    OdooCompat.debugCurrent = OdooCompat(version);
  });

  void use(FakeOdoo db) {
    CountInventoryService.callKw = db.call;
    LineFormService.callKw = db.call;
  }

  tearDown(() {
    OdooCompat.debugCurrent = null;
    CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
    LineFormService.callKw = OdooSessionManager.callKwWithCompany;
  });

  Future<int> assign(String first, int count) => CountInventoryService()
      .assignSerialNumbers(moveId: 300, firstSerial: first, count: count);

  Map<String, dynamic> row(String model, int id) =>
      odoo.tables[model]!.firstWhere((r) => r['id'] == id);
  List<Map<String, dynamic>> made(String model) => [
    for (final r in odoo.tables[model]!)
      if ((r['id'] as int) >= 1000) r,
  ];
  bool wrote() => odoo.calls.any(
    (c) => (c['method'] == 'write' || c['method'] == 'create'),
  );
  Matcher refusal(String text) => throwsA(
    isA<ValidationException>().having(
      (e) => e.message,
      'message',
      contains(text),
    ),
  );

  group('a receipt line of ten', () {
    setUp(() => use(database()));

    test(
      'the line with no serial number takes the first, and the other nine are lines of their own',
      () async {
        final assigned = await assign('SN001', 10);

        expect(assigned, 10);
        final first = row('stock.move.line', 401);
        expect(first['lot_name'], 'SN001');
        expect(first[qty], 1, reason: 'a serial number is one unit');
        if (version >= 17) expect(first['picked'], true);

        final others = made('stock.move.line');
        expect(
          [for (final l in others) l['lot_name']],
          [for (var i = 2; i <= 10; i++) 'SN${i.toString().padLeft(3, '0')}'],
        );
        for (final l in others) {
          expect(
            l['move_id'],
            300,
            reason: 'a line with no move is lost on Community',
          );
          expect(l['picking_id'], 70);
          expect(l['company_id'], 1);
          expect(l['product_id'], 11);
          expect(l[qty], 1);
          expect(l['location_id'], 4);
          expect(l['location_dest_id'], 8);
          expect(
            l.containsKey('lot_id'),
            isFalse,
            reason: 'this operation only creates serial numbers',
          );
          if (version >= 17) expect(l['picked'], true);
        }
      },
    );

    test('they are made in one request, not one for each', () async {
      await assign('SN001', 10);

      final creates = odoo.calls.where(
        (c) => c['model'] == 'stock.move.line' && c['method'] == 'create',
      );
      expect(creates, hasLength(1));
    });

    test('a name with no number is counted from zero', () async {
      await assign('mm', 3);

      expect(row('stock.move.line', 401)['lot_name'], 'mm0');
      expect(
        [for (final l in made('stock.move.line')) l['lot_name']],
        ['mm1', 'mm2'],
      );
    });

    test('zeros are kept', () async {
      await assign('SN009', 3);

      expect(row('stock.move.line', 401)['lot_name'], 'SN009');
      expect(
        [for (final l in made('stock.move.line')) l['lot_name']],
        ['SN010', 'SN011'],
      );
    });

    test('fewer than the line holds: the demand that is left stays', () async {
      await assign('SN001', 1);

      expect(row('stock.move.line', 401)['lot_name'], 'SN001');
      expect(made('stock.move.line'), isEmpty);
    });

    test('more than the demand is allowed, as Odoo allows it', () async {
      await assign('SN001', 12);

      expect(made('stock.move.line'), hasLength(11));
    });
  });

  group('where the new lines start', () {
    test(
      'from the line that had no serial number: its owner and package are copied',
      () async {
        use(database(lines: [line(owner: 21, package: 31)]));

        await assign('SN001', 3);

        for (final l in made('stock.move.line')) {
          expect(l['owner_id'], 21);
          expect(l['package_id'], 31);
        }
      },
    );

    test('with no such line, from the move\'s own places', () async {
      use(database(lines: []));

      await assign('SN001', 3);

      final lines = made('stock.move.line');
      expect(lines, hasLength(3));
      expect(lines.first['location_id'], 4);
      expect(lines.first['location_dest_id'], 8);
      expect(
        [for (final l in lines) l['lot_name']],
        ['SN001', 'SN002', 'SN003'],
      );
    });

    test('a line that already has a serial number is left alone', () async {
      use(
        database(
          lines: [
            line(id: 401, lotName: 'KEEP'),
            line(id: 402),
          ],
        ),
      );

      await assign('SN001', 2);

      expect(row('stock.move.line', 401)['lot_name'], 'KEEP');
      expect(row('stock.move.line', 402)['lot_name'], 'SN001');
      expect(
        [for (final l in made('stock.move.line')) l['lot_name']],
        ['SN002'],
      );
    });
  });

  group('the line being edited', () {
    Future<int> assignTo(
      int? preferred, {
      String first = 'SN001',
      int count = 3,
      LineFieldChanges? changes,
    }) => CountInventoryService().assignSerialNumbers(
      moveId: 300,
      firstSerial: first,
      count: count,
      preferredLineId: preferred,
      changes: changes,
    );

    test(
      'is the first to be numbered, and the new lines start from it',
      () async {
        use(
          database(
            lines: [
              line(id: 401),
              line(id: 402, owner: 21, package: 31, dest: 9),
            ],
          ),
        );

        await assignTo(402);

        expect(row('stock.move.line', 402)['lot_name'], 'SN001');
        expect(row('stock.move.line', 401)['lot_name'], 'SN002');
        final created = made('stock.move.line').single;
        expect(created['lot_name'], 'SN003');
        expect(
          created['owner_id'],
          21,
          reason: 'from the line being edited, not the first one',
        );
        expect(created['package_id'], 31);
        expect(created['location_dest_id'], 9);
      },
    );

    test(
      'without it, the first line of the move is the first, as before',
      () async {
        use(database(lines: [line(id: 401), line(id: 402, dest: 9)]));

        await assignTo(null);

        expect(row('stock.move.line', 401)['lot_name'], 'SN001');
        expect(row('stock.move.line', 402)['lot_name'], 'SN002');
      },
    );

    test(
      'a line that already has a serial number is left alone, whatever it was asked for',
      () async {
        use(
          database(
            lines: [
              line(id: 401, lotName: 'KEEP'),
              line(id: 402),
            ],
          ),
        );

        await assignTo(401, count: 1);

        expect(row('stock.move.line', 401)['lot_name'], 'KEEP');
        expect(row('stock.move.line', 402)['lot_name'], 'SN001');
      },
    );
  });

  group('what else the operator changed in the same form', () {
    final lineUom = version >= 20 ? 'uom_id' : 'product_uom_id';

    Future<int> assignWith(LineFieldChanges changes, {int count = 3}) =>
        CountInventoryService().assignSerialNumbers(
          moveId: 300,
          firstSerial: 'SN001',
          count: count,
          changes: changes,
        );

    test(
      'goes on every line numbered: the one reused and the new ones',
      () async {
        use(database());

        await assignWith(
          const LineFieldChanges(
            source: LineChange(5),
            destination: LineChange(9),
            package: LineChange(31),
            resultPackage: LineChange(32),
            outermostPackage: LineChange(33),
            owner: LineChange(21),
            unit: LineChange(1),
          ),
        );

        final lines = [row('stock.move.line', 401), ...made('stock.move.line')];
        expect(lines, hasLength(3));
        for (final l in lines) {
          expect(l['location_id'], 5);
          expect(l['location_dest_id'], 9);
          expect(l['package_id'], 31);
          expect(l['result_package_id'], 32);
          expect(l['owner_id'], 21);
          expect(l[lineUom], 1);
          // The container package is Odoo 19's.
          expect(l.containsKey('outermost_result_package_id'), version >= 19);
          expect(l['lot_name'], isNotNull);
        }
      },
    );

    test('a field cleared is cleared on them', () async {
      use(database(lines: [line(owner: 21)]));

      await assignWith(
        const LineFieldChanges(owner: LineChange(null)),
        count: 2,
      );

      expect(row('stock.move.line', 401)['owner_id'], false);
      expect(made('stock.move.line').single['owner_id'], false);
    });

    test('nothing changed leaves the lines as they were', () async {
      use(database(lines: [line(owner: 21, dest: 9)]));

      await assignWith(const LineFieldChanges(), count: 2);

      final created = made('stock.move.line').single;
      expect(created['owner_id'], 21);
      expect(created['location_dest_id'], 9);
    });

    test(
      'its serial number and quantity are not something a change can touch',
      () async {
        use(database());

        await assignWith(
          const LineFieldChanges(destination: LineChange(9)),
          count: 2,
        );

        expect(row('stock.move.line', 401)['lot_name'], 'SN001');
        expect(row('stock.move.line', 401)[qty], 1);
        expect(made('stock.move.line').single['lot_name'], 'SN002');
      },
    );
  });

  group('an operation type that uses the lots that exist', () {
    test(
      'the serial numbers are lots: found where they exist, made where they do not',
      () async {
        use(
          database(
            useExisting: true,
            lots: [
              {
                'id': 900,
                'name': 'SN002',
                'product_id': 11,
                'company_id': false,
              },
            ],
          ),
        );

        await assign('SN001', 3);

        final lots = made('stock.lot');
        expect([for (final l in lots) l['name']], ['SN001', 'SN003']);
        for (final l in lots) {
          expect(l['product_id'], 11);
          expect(l['company_id'], 1);
        }
        final lotCreates = odoo.calls.where(
          (c) => c['model'] == 'stock.lot' && c['method'] == 'create',
        );
        expect(lotCreates, hasLength(1), reason: 'made together');

        final ids = [
          row('stock.move.line', 401)['lot_id'],
          for (final l in made('stock.move.line')) l['lot_id'],
        ];
        expect(ids, [lots[0]['id'], 900, lots[1]['id']]);
        expect(
          row('stock.move.line', 401)['lot_name'],
          false,
          reason: 'the lot, not a name',
        );
        for (final l in made('stock.move.line')) {
          expect(l.containsKey('lot_name'), isFalse);
        }
      },
    );

    test(
      'a serial number that already is a lot is reused, not refused',
      () async {
        use(
          database(
            useExisting: true,
            lots: [
              {
                'id': 900,
                'name': 'SN001',
                'product_id': 11,
                'company_id': false,
              },
            ],
          ),
        );

        await expectLater(assign('SN001', 2), completion(2));
      },
    );
  });

  group('what is refused, before anything is written', () {
    test('a move Odoo does not offer it for', () async {
      use(database(allowed: false));

      await expectLater(assign('SN001', 3), refusal('cannot be assigned'));

      expect(wrote(), isFalse);
    });

    test('a serial number already on the transfer, as a name', () async {
      use(
        database(
          lines: [
            line(),
            line(id: 402, move: 301, lotName: 'SN003'),
          ],
        ),
      );

      await expectLater(assign('SN001', 5), refusal('SN003'));

      expect(wrote(), isFalse);
    });

    test('and as a lot', () async {
      use(
        database(
          lines: [line(), line(id: 402, move: 301, lot: 910)],
          lots: [
            {'id': 910, 'name': 'SN004', 'product_id': 11, 'company_id': false},
          ],
          useExisting: true,
        ),
      );

      await expectLater(assign('SN001', 5), refusal('SN004'));

      expect(wrote(), isFalse);
    });

    test(
      'another product\'s serial number of the same name is not in the way',
      () async {
        use(
          database(
            lines: [
              line(),
              line(id: 402, move: 301, product: 99, lotName: 'SN002'),
            ],
          ),
        );

        await expectLater(assign('SN001', 3), completion(3));
      },
    );

    test(
      'where lots are only created: a serial number that already is a lot of the product',
      () async {
        use(
          database(
            lots: [
              {
                'id': 920,
                'name': 'SN005',
                'product_id': 11,
                'company_id': false,
              },
            ],
          ),
        );

        await expectLater(assign('SN001', 6), refusal('SN005'));

        expect(wrote(), isFalse);
      },
    );

    test(
      'a first serial number, and a count that is at least one and not too many',
      () async {
        use(database());

        await expectLater(assign('  ', 3), refusal('first serial number'));
        await expectLater(assign('SN001', 0), refusal('how many'));
        await expectLater(assign('SN001', -2), refusal('how many'));
        await expectLater(assign('SN001', 1001), refusal('At most 1000'));

        expect(odoo.calls, isEmpty, reason: 'not even asked');
      },
    );
  });

  group('adding a serial-numbered product with a quantity above one', () {
    final lineUom = version >= 20 ? 'uom_id' : 'product_uom_id';

    Future<int> add(
      String first,
      int count, {
      int picking = 70,
      int? owner,
      int? package,
      int? resultPackage,
      int? outermost,
      int? uom,
    }) => CountInventoryService().addSerialLinesToPicking(
      pickingId: picking,
      productId: 11,
      locationId: 4,
      locationDestId: 8,
      companyId: 1,
      firstSerial: first,
      count: count,
      ownerId: owner,
      packageId: package,
      resultPackageId: resultPackage,
      outermostPackageId: outermost,
      uomId: uom,
    );

    test(
      'each serial number is a line of one on the transfer, made in one request',
      () async {
        use(database(lines: []));

        final added = await add('SN001', 5);

        expect(added, 5);
        final lines = made('stock.move.line');
        expect(
          [for (final l in lines) l['lot_name']],
          [for (var i = 1; i <= 5; i++) 'SN00$i'],
        );
        for (final l in lines) {
          expect(l['picking_id'], 70);
          expect(
            l.containsKey('move_id'),
            isFalse,
            reason: 'Odoo finds or makes the transfer\'s move',
          );
          expect(l['company_id'], 1);
          expect(l['product_id'], 11);
          expect(l[qty], 1, reason: 'a serial number is one unit');
          if (version >= 17) expect(l['picked'], true);
          expect(l['location_id'], 4);
          expect(l['location_dest_id'], 8);
          expect(
            l.containsKey('lot_id'),
            isFalse,
            reason: 'this operation only creates serial numbers',
          );
        }
        final creates = odoo.calls.where(
          (c) => c['model'] == 'stock.move.line' && c['method'] == 'create',
        );
        expect(creates, hasLength(1));
      },
    );

    test(
      'a transfer that already has the product numbers its lines with no serial number first',
      () async {
        // The reserved line of a receipt: on the product's move, with no serial number yet.
        use(database());

        final added = await add('SN001', 3);

        expect(added, 3);
        final first = row('stock.move.line', 401);
        expect(first['lot_name'], 'SN001');
        expect(first[qty], 1);
        expect(
          [for (final l in made('stock.move.line')) l['lot_name']],
          ['SN002', 'SN003'],
        );
        for (final l in made('stock.move.line')) {
          expect(l['move_id'], 300, reason: 'on the move it already has');
        }
      },
    );

    test('and what the form chose goes on the lines it numbers', () async {
      use(database());

      await add('SN001', 2, owner: 21, package: 31, resultPackage: 32, uom: 1);

      for (final l in [
        row('stock.move.line', 401),
        ...made('stock.move.line'),
      ]) {
        expect(l['owner_id'], 21);
        expect(l['package_id'], 31);
        expect(l['result_package_id'], 32);
        expect(l[lineUom], 1);
        expect(l['location_id'], 4);
        expect(l['location_dest_id'], 8);
      }
    });

    test(
      'but a move whose lines all have a serial number already gets new lines beside them',
      () async {
        use(database(lines: [line(lotName: 'KEEP')]));

        await add('SN001', 2);

        expect(row('stock.move.line', 401)['lot_name'], 'KEEP');
        final lines = made('stock.move.line');
        expect([for (final l in lines) l['lot_name']], ['SN001', 'SN002']);
        for (final l in lines) {
          expect(
            l.containsKey('move_id'),
            isFalse,
            reason: 'Odoo links them to the move',
          );
          expect(l['picking_id'], 70);
        }
      },
    );

    test(
      'a name with no number is counted from zero, as Odoo counts it',
      () async {
        use(database(lines: []));

        await add('mm', 3);

        expect(
          [for (final l in made('stock.move.line')) l['lot_name']],
          ['mm0', 'mm1', 'mm2'],
        );
      },
    );

    test(
      'the owner, packages and unit the form chose go on every line',
      () async {
        use(database(lines: []));

        await add(
          'SN001',
          2,
          owner: 21,
          package: 31,
          resultPackage: 32,
          outermost: 33,
          uom: 1,
        );

        for (final l in made('stock.move.line')) {
          expect(l['owner_id'], 21);
          expect(l['package_id'], 31);
          expect(l['result_package_id'], 32);
          expect(l[lineUom], 1);
          // The container package is Odoo 19's.
          expect(l.containsKey('outermost_result_package_id'), version >= 19);
        }
      },
    );

    test(
      'where the operation uses existing lots they are lots: found where they exist, made where not',
      () async {
        use(
          database(
            useExisting: true,
            lines: [],
            lots: [
              {
                'id': 900,
                'name': 'SN002',
                'product_id': 11,
                'company_id': false,
              },
            ],
          ),
        );

        if (version == 16) {
          // Odoo 16 does not offer Assign Serial Numbers on such an operation.
          await expectLater(add('SN001', 3), refusal('cannot be numbered'));
          expect(wrote(), isFalse);
          return;
        }

        await add('SN001', 3);

        final lots = made('stock.lot');
        expect([for (final l in lots) l['name']], ['SN001', 'SN003']);
        final lines = made('stock.move.line');
        expect(
          [for (final l in lines) l['lot_id']],
          [lots[0]['id'], 900, lots[1]['id']],
        );
        for (final l in lines) {
          expect(l.containsKey('lot_name'), isFalse);
        }
      },
    );

    test(
      'refused where the operation does not create serial numbers, and nothing is written',
      () async {
        use(database(createsLots: false, lines: []));

        await expectLater(add('SN001', 3), refusal('cannot be numbered'));

        expect(wrote(), isFalse);
      },
    );

    test('refused: a serial number already on the transfer', () async {
      use(database(lines: [line(id: 402, move: 301, lotName: 'SN003')]));

      await expectLater(add('SN001', 5), refusal('SN003'));

      expect(wrote(), isFalse);
    });

    test(
      'refused where lots are only created: a serial number that already is a lot',
      () async {
        use(
          database(
            lines: [],
            lots: [
              {
                'id': 920,
                'name': 'SN005',
                'product_id': 11,
                'company_id': false,
              },
            ],
          ),
        );

        await expectLater(add('SN001', 6), refusal('SN005'));

        expect(wrote(), isFalse);
      },
    );

    test(
      'a first serial number, and a count that is at least one and not too many',
      () async {
        use(database(lines: []));

        await expectLater(add('  ', 3), refusal('first serial number'));
        await expectLater(add('SN001', 0), refusal('how many'));
        await expectLater(add('SN001', 1001), refusal('At most 1000'));

        expect(odoo.calls, isEmpty, reason: 'not even asked');
      },
    );

    test('a transfer that is not there', () async {
      use(database(lines: []));

      await expectLater(
        add('SN001', 3, picking: 999),
        refusal('could not be found'),
      );

      expect(wrote(), isFalse);
    });
  });

  group('whether the form offers it', () {
    test('where Odoo does, with how many the move still needs', () async {
      use(database());

      final answer = await LineFormService().fetchSerialAssignment(300);

      expect(answer.allowed, isTrue);
      expect(answer.remaining, 10);
    });

    test('less the ones that already have a serial number', () async {
      use(
        database(
          lines: [
            for (var i = 0; i < 4; i++) line(id: 500 + i, lotName: 'SN00$i'),
            line(id: 520, lot: 910),
            line(id: 521),
          ],
        ),
      );

      final answer = await LineFormService().fetchSerialAssignment(300);

      expect(answer.remaining, 5, reason: '10 less 4 named and 1 with a lot');
    });

    test('never less than one', () async {
      use(
        database(
          lines: [
            for (var i = 0; i < 10; i++) line(id: 500 + i, lotName: 'SN$i'),
          ],
        ),
      );

      expect((await LineFormService().fetchSerialAssignment(300)).remaining, 1);
    });

    test('and not where Odoo does not', () async {
      use(database(allowed: false));

      final answer = await LineFormService().fetchSerialAssignment(300);

      expect(answer.allowed, isFalse);
    });

    test(
      'a failure to ask means not offered, and does not break the form',
      () async {
        LineFormService.callKw = (_) async => throw Exception('no access');

        final answer = await LineFormService().fetchSerialAssignment(300);

        expect(answer.allowed, isFalse);
      },
    );
  });
}
