import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';

import '../../../helpers/fake_odoo.dart';

/// The manufacturing-order list against an in-memory Odoo, once per release.
///
/// What differs between them, from the `mrp` sources: the scheduled start is
/// `date_start` from 17 but `date_planned_start` in 16 (where `date_start` is
/// the *actual* start, empty until work begins); the unit of the product is
/// `product_uom_id` until 19 and `uom_id` in 20. `scheduled_date` — what the
/// grouped list used — exists on `mrp.production` in none of them.
void main() {
  for (final version in [16, 17, 18, 19, 20]) {
    group('Odoo $version', () => _listing(version));
  }
}

void _listing(int version) {
  late FakeOdoo odoo;
  final dateField = version >= 17 ? 'date_start' : 'date_planned_start';
  final uomField = version >= 20 ? 'uom_id' : 'product_uom_id';

  Map<String, dynamic> row(
    int id,
    String state, {
    bool starred = false,
    String? scheduled,
  }) => {
    'id': id,
    'name': 'WH/MO/0000$id',
    'display_name': 'WH/MO/0000$id',
    'state': state,
    'origin': 'SO$id',
    'picking_type_id': 3,
    'product_id': 20,
    'product_qty': 4.0,
    uomField: 1,
    'priority': starred ? '1' : '0',
    'user_id': 2,
    'reservation_state': state == 'draft' ? false : 'assigned',
    // 16's own `date_start` is the actual start: empty until work begins.
    if (version < 17) 'date_start': false,
    dateField: scheduled ?? '2026-03-05 08:30:00',
  };

  late List<Map<String, dynamic>> readGroupCalls;

  setUp(() {
    readGroupCalls = [];
    odoo = FakeOdoo(
      relations: {
        'mrp.production.product_id': 'product.product',
        'mrp.production.user_id': 'res.users',
        'mrp.production.$uomField': 'uom.uom',
        'mrp.production.picking_type_id': 'stock.picking.type',
      },
      tables: {
        'product.product': [
          {'id': 20, 'display_name': '[BIKE] Bike'},
        ],
        'res.users': [
          {'id': 2, 'name': 'Mitchell Admin'},
        ],
        'uom.uom': [
          {'id': 1, 'name': 'Units'},
        ],
        'stock.picking.type': [
          {'id': 3, 'name': 'Manufacturing'},
        ],
        'mrp.production': [
          row(1, 'confirmed', starred: true),
          row(2, 'progress'),
          row(3, 'draft'),
        ],
      },
      methods: {
        // 20 dropped `fields`/`lazy` from `read_group`; its dict-shaped
        // grouping is `formatted_read_group`, whose rows carry only the
        // group's own domain.
        if (version >= 20)
          'mrp.production.formatted_read_group': (args, kwargs) {
            readGroupCalls.add({'domain': args.first, ...kwargs});
            final groupby = (kwargs['groupby'] as List).first as String;
            final value = groupby == 'reservation_state'
                ? 'assigned'
                : groupby == 'state'
                ? 'progress'
                : false;
            return [
              {
                groupby: value,
                '__count': 2,
                '__extra_domain': [
                  [groupby.split(':').first, '=', value],
                ],
              },
            ];
          }
        else
          'mrp.production.read_group': (args, kwargs) {
            readGroupCalls.add({'domain': args.first, ...kwargs});
            final groupby = (kwargs['groupby'] as List).first as String;
            return [
              {
                groupby: groupby == 'reservation_state'
                    ? 'assigned'
                    : groupby == 'state'
                    ? 'progress'
                    : false,
                '__count': 2,
                '__domain': [
                  ['picking_type_id', '=', 3],
                ],
              },
            ];
          },
      },
    );
    OdooCompat.debugCurrent = OdooCompat(version);
    OperationsService.listCallKw = odoo.call;
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    OperationsService.listCallKw = OdooSessionManager.safeCallKw;
  });

  Map<String, dynamic> lastCall(String method) =>
      odoo.calls.lastWhere((c) => c['method'] == method);

  List<dynamic> domainOf(String method) =>
      (lastCall(method)['args'] as List).first as List;

  group('the list', () {
    test('asks for the card\'s fields only, not every field of every order',
        () async {
      await OperationsService().fetchPickingsManufact(pickingTypeId: 3);

      final fields = (lastCall('search_read')['kwargs'] as Map)['fields'] as List;
      expect(fields, containsAll(['name', 'state', 'product_id', 'product_qty']));
      expect(fields, contains(dateField));
      expect(fields, contains(uomField));
      expect(fields.length, lessThan(20));
    });

    test('is ordered as Odoo orders it: starred first, then by start', () async {
      await OperationsService().fetchPickingsManufact(pickingTypeId: 3);

      expect(
        (lastCall('search_read')['kwargs'] as Map)['order'],
        'priority desc, $dateField asc, id asc',
      );
    });

    test('reads the date from the field this release schedules on', () async {
      final orders = await OperationsService().fetchPickingsManufact(
        pickingTypeId: 3,
      );

      final first = orders.firstWhere((o) => o.id == 1);
      expect(first.scheduledDate, isNotNull,
          reason: version < 17
              ? '16 keeps the schedule in date_planned_start'
              : 'date_start');
      expect(first.scheduledDate!.year, 2026);
    });

    test('carries the product, quantity, unit, star and responsible', () async {
      final orders = await OperationsService().fetchPickingsManufact(
        pickingTypeId: 3,
      );

      final first = orders.firstWhere((o) => o.id == 1);
      expect(first.productName, '[BIKE] Bike');
      expect(first.productQty, 4);
      expect(first.uom, 'Units');
      expect(first.isStarred, isTrue);
      expect(first.responsibleName, 'Mitchell Admin');
      expect(orders.firstWhere((o) => o.id == 2).isStarred, isFalse);
    });

    test('leaves cancelled orders out unless asked for', () async {
      await OperationsService().fetchPickingsManufact(pickingTypeId: 3);

      expect(
        domainOf('search_read'),
        contains(
          equals([
            'state',
            'in',
            ['draft', 'confirmed', 'progress', 'to_close', 'done'],
          ]),
        ),
      );
    });

    test('a search matches the name, the source document or the product',
        () async {
      await OperationsService().fetchPickingsManufact(
        pickingTypeId: 3,
        searchQuery: ' bike ',
      );

      final domain = domainOf('search_read');
      expect(domain, contains(equals(['name', 'ilike', 'bike'])));
      expect(domain, contains(equals(['origin', 'ilike', 'bike'])));
      expect(domain, contains(equals(['product_id', 'ilike', 'bike'])));
      expect(domain.where((d) => d == '|'), hasLength(2));
    });

    test('the date range bounds the scheduled start, to the end of the last day',
        () async {
      await OperationsService().fetchPickingsManufact(
        pickingTypeId: 3,
        startDate: DateTime(2026, 3, 1),
        endDate: DateTime(2026, 3, 5),
      );

      final domain = domainOf('search_read');
      String utc(DateTime d) {
        String two(int v) => v.toString().padLeft(2, '0');
        final u = d.toUtc();
        return '${u.year}-${two(u.month)}-${two(u.day)} '
            '${two(u.hour)}:${two(u.minute)}:${two(u.second)}';
      }

      expect(
        domain,
        contains(equals([dateField, '>=', utc(DateTime(2026, 3, 1))])),
      );
      expect(
        domain,
        contains(
          equals([dateField, '<=', utc(DateTime(2026, 3, 5, 23, 59, 59))]),
        ),
        reason: 'one day picked as both bounds must show that day',
      );
      // Not the end-of-production date the list used to compare against.
      expect(domain.toString(), isNot(contains('date_finished')));
    });
  });

  test('the count and the list apply the same filters', () async {
    await OperationsService().fetchPickingsManufact(
      pickingTypeId: 3,
      states: ['progress'],
      moState: ['assigned'],
      searchQuery: 'bike',
    );
    await OperationsService().fetchPickingsManuCount(
      pickingTypeId: 3,
      states: ['progress'],
      moState: ['assigned'],
      searchQuery: 'bike',
    );

    expect(domainOf('search_count'), domainOf('search_read'));
  });

  group('grouping', () {
    test('by date groups the scheduled start by day, on this release\'s field',
        () async {
      await OperationsService().fetchGroupSummaryManu(
        pickingTypeId: 3,
        groupByField: 'date',
      );

      expect(
        (readGroupCalls.single['groupby'] as List).single,
        '$dateField:day',
      );
      // `scheduled_date` is on mrp.production in no release.
      expect(readGroupCalls.single.toString(), isNot(contains('scheduled_date')));
    });

    test(
      version >= 20
          ? 'asks formatted_read_group, which no longer takes fields or lazy'
          : 'asks read_group for a count per group',
      () async {
        await OperationsService().fetchGroupSummaryManu(
          pickingTypeId: 3,
          groupByField: 'state',
        );

        final call = readGroupCalls.single;
        if (version >= 20) {
          expect(odoo.calls.last['method'], 'formatted_read_group');
          expect(call.containsKey('fields'), isFalse);
          expect(call.containsKey('lazy'), isFalse);
          expect(call['aggregates'], ['__count']);
        } else {
          expect(odoo.calls.last['method'], 'read_group');
          expect(call['fields'], ['id']);
          expect(call['lazy'], isFalse);
        }
      },
    );

    if (version >= 20) {
      test('a section\'s domain is the search plus the group\'s own part',
          () async {
        final groups = await OperationsService().fetchGroupSummaryManu(
          pickingTypeId: 3,
          groupByField: 'state',
        );

        final search = readGroupCalls.single['domain'] as List;
        expect(groups.single.domain, [
          ...search,
          ['state', '=', 'progress'],
        ]);
      });
    }

    test('by readiness is labelled the way Odoo words it', () async {
      final groups = await OperationsService().fetchGroupSummaryManu(
        pickingTypeId: 3,
        groupByField: 'reservation_state',
      );

      expect(groups.single.label, 'Ready');
      expect(groups.single.count, 2);
    });

    test('by status says "In Progress", not the raw value', () async {
      final groups = await OperationsService().fetchGroupSummaryManu(
        pickingTypeId: 3,
        groupByField: 'state',
      );

      expect(groups.single.label, 'In Progress');
    });
  });
}
