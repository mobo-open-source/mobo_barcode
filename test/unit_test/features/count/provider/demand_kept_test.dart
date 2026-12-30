import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mocktail/mocktail.dart';

import '../services/mock_count_services.dart';

/// Scanning a product must not change how many of it were asked for.
///
/// From Odoo 17 a move line's one `quantity` is the reservation until the line
/// is picked and the processed amount after, so a screen that reads the demand
/// off the line after every scan shows "1 of 1" where it showed "0 of 5".
void main() {
  late CountProvider provider;
  late MockCountServices service;
  late List<Map<String, dynamic>> lines;
  late List<Map<String, dynamic>> demands;

  /// An Odoo 17+ move line of move [move].
  Map<String, dynamic> line({
    int id = 3,
    num quantity = 5,
    bool picked = false,
    int move = 7,
  }) => {
    'id': id,
    'product_id': [11, '[LAMP] Office Lamp'],
    'quantity': quantity,
    'picked': picked,
    'move_id': [move, 'WH/OUT/00005: Office Lamp'],
    'location_id': [4, 'WH/Stock'],
    'location_dest_id': [9, 'Partners/Customers'],
    'picking_id': [5, 'WH/OUT/00005'],
  };

  /// A move with demand and no line yet.
  Map<String, dynamic> demandMove({int id = 7, num demand = 50}) => {
    'id': id,
    'product_id': [11, '[LAMP] Office Lamp'],
    'product_uom_qty': demand,
    'product_uom': [1, 'Units'],
    'location_id': [4, 'WH/Stock'],
    'location_dest_id': [9, 'Partners/Customers'],
    'picking_id': [5, 'WH/OUT/00005'],
    'has_tracking': 'none',
  };

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
    lines = [];
    demands = [];
    when(() => service.isPackingEnabled()).thenAnswer((_) async => false);
    when(() => service.fetchPickingDetails(pickingId: 5)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [4, 'WH/Stock'],
        'location_dest_id': [9, 'Partners/Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
    ).thenAnswer((_) async => lines);
    when(
      () => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false),
    ).thenAnswer((_) async => demands);
    when(() => service.fetchPickingDetails(pickingId: 6)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [4, 'WH/Stock'],
        'location_dest_id': [9, 'Partners/Customers'],
      },
    );
    when(
      () => service.fetchPickingMoveLines(pickingId: 6, isBatch: false),
    ).thenAnswer((_) async => lines);
    when(
      () => service.fetchMovesWithoutLines(pickingId: 6, isBatch: false),
    ).thenAnswer((_) async => demands);
  });

  group('a reserved line', () {
    test('opens as 0 of its reservation', () async {
      lines = [line(quantity: 5)];

      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      expect(provider.items.single.quantity, 0);
      expect(provider.items.single.theoreticalQuantity, 5);
    });

    test('keeps its demand once a scan has picked some of it', () async {
      lines = [line(quantity: 5)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      // The scan writes quantity = 1 and picked = true; the screen reloads.
      lines = [line(quantity: 1, picked: true)];
      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.items.single.quantity, 1);
      expect(provider.items.single.theoreticalQuantity, 5);
    });

    test('keeps it through every further scan', () async {
      lines = [line(quantity: 5)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      for (final done in [1, 2, 3, 4, 5]) {
        lines = [line(quantity: done, picked: true)];
        await provider.fetchPickingItems(pickingId: 5);

        expect(provider.items.single.quantity, done);
        expect(provider.items.single.theoreticalQuantity, 5);
      }
    });

    test(
      'scanning past the demand shows the excess, not a bigger demand',
      () async {
        lines = [line(quantity: 5)];
        await provider.fetchPickingItems(pickingId: 5, newVisit: true);

        lines = [line(quantity: 6, picked: true)];
        await provider.fetchPickingItems(pickingId: 5);

        expect(provider.items.single.quantity, 6);
        expect(provider.items.single.theoreticalQuantity, 5);
        expect(provider.items.single.isFulfilled, isTrue);
      },
    );

    test('an unpicked line takes a changed reservation', () async {
      lines = [line(quantity: 5)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      // Someone re-reserved it on the server.
      lines = [line(quantity: 3)];
      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.items.single.theoreticalQuantity, 3);
    });

    test('each line of a product has its own demand', () async {
      lines = [line(id: 3, quantity: 5), line(id: 4, quantity: 2)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      lines = [
        line(id: 3, quantity: 1, picked: true),
        line(id: 4, quantity: 2),
      ];
      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.items.map((i) => i.theoreticalQuantity), [5, 2]);
    });
  });

  group('a visit', () {
    test('opening the transfer again starts from what the lines say', () async {
      lines = [line(quantity: 5)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);
      lines = [line(quantity: 1, picked: true)];
      await provider.fetchPickingItems(pickingId: 5);

      // Closed and opened again: Odoo's client forgets the reservation too.
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      expect(provider.items.single.theoreticalQuantity, 1);
    });

    test('another transfer does not inherit the demand of this one', () async {
      lines = [line(quantity: 5)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);
      lines = [line(quantity: 1, picked: true)];
      await provider.fetchPickingItems(pickingId: 5);

      await provider.fetchPickingItems(pickingId: 6);

      expect(provider.items.single.theoreticalQuantity, 1);
    });

    test(
      'a line added in the app shows its own quantity as its demand',
      () async {
        lines = [line(id: 3, quantity: 5)];
        await provider.fetchPickingItems(pickingId: 5, newVisit: true);

        lines = [
          line(id: 3, quantity: 5),
          line(id: 8, quantity: 2, picked: true, move: 20),
        ];
        await provider.fetchPickingItems(pickingId: 5);

        expect(provider.items[1].quantity, 2);
        expect(provider.items[1].theoreticalQuantity, 2);
      },
    );
  });

  group('a move that had no line', () {
    test('keeps its demand once a scan has created its line', () async {
      demands = [demandMove(demand: 50)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);
      expect(provider.items.single.theoreticalQuantity, 50);
      expect(provider.items.single.isDemandOnly, isTrue);

      // The scan creates the line; the move is no longer line-less.
      lines = [line(id: 99, quantity: 1, picked: true)];
      demands = [];
      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.items.single.moveLineId, 99);
      expect(provider.items.single.quantity, 1);
      expect(provider.items.single.theoreticalQuantity, 50);
    });

    test('and through the scans after it', () async {
      demands = [demandMove(demand: 50)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);
      lines = [line(id: 99, quantity: 1, picked: true)];
      demands = [];
      await provider.fetchPickingItems(pickingId: 5);

      lines = [line(id: 99, quantity: 2, picked: true)];
      await provider.fetchPickingItems(pickingId: 5);
      lines = [line(id: 99, quantity: 3, picked: true)];
      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.items.single.quantity, 3);
      expect(provider.items.single.theoreticalQuantity, 50);
    });

    test(
      'is given to the first line only, not to every line of the move',
      () async {
        demands = [demandMove(demand: 50)];
        await provider.fetchPickingItems(pickingId: 5, newVisit: true);

        lines = [
          line(id: 99, quantity: 1, picked: true),
          line(id: 100, quantity: 1, picked: true),
        ];
        demands = [];
        await provider.fetchPickingItems(pickingId: 5);

        expect(provider.items.map((i) => i.theoreticalQuantity), [50, 1]);
      },
    );

    test('a move that is still line-less stays a demand row', () async {
      demands = [demandMove(demand: 50)];
      await provider.fetchPickingItems(pickingId: 5, newVisit: true);

      await provider.fetchPickingItems(pickingId: 5);

      expect(provider.items.single.isDemandOnly, isTrue);
      expect(provider.items.single.theoreticalQuantity, 50);
    });
  });

  group('Odoo 16', () {
    test(
      'keeps what the server says, as its lines carry the reservation',
      () async {
        Map<String, dynamic> sixteen(num done) => {
          'id': 3,
          'product_id': [11, '[LAMP] Office Lamp'],
          'qty_done': done,
          'reserved_uom_qty': 5,
          'move_id': [7, 'x'],
          'location_dest_id': [9, 'Partners/Customers'],
          'picking_id': [5, 'WH/OUT/00005'],
        };
        lines = [sixteen(0)];
        await provider.fetchPickingItems(pickingId: 5, newVisit: true);

        // Re-reserved on the server while the screen was open.
        lines = [
          {...sixteen(1), 'reserved_uom_qty': 4},
        ];
        await provider.fetchPickingItems(pickingId: 5);

        expect(provider.items.single.quantity, 1);
        expect(provider.items.single.theoreticalQuantity, 4);
      },
    );
  });
}
