import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/operations/widgets/scrap/scrap_form_parts.dart';
import 'package:mobo_barcode/shared/widgets/forms/quantity_field.dart';
import 'package:mobo_barcode/features/operations/widgets/scrap/scrap_scan.dart';

/// A scan on the Scrap form, read the way `stock.scrap.on_barcode_scanned` reads
/// it, and the arithmetic of the digipad.
void main() {
  Map<String, dynamic> product(int id, {String tracking = 'none'}) => {
    'id': id,
    'display_name': 'Product $id',
    'tracking': tracking,
  };

  Map<String, dynamic> scanned(Map<String, dynamic> p) => {'kind': 'product', 'product': p};

  Map<String, dynamic> scannedLot(Map<String, dynamic> p, int lotId) => {
    'kind': 'lot',
    'product': p,
    'lot': {'id': lotId, 'name': 'LOT-$lotId'},
  };

  group('a product\'s barcode', () {
    test('on an empty form chooses it, at one', () {
      final entry = ScrapScan.apply(
        const ScrapEntry(),
        scanned(product(3)),
        severalLots: false,
      )!;

      expect(entry.product!['id'], 3);
      expect(entry.quantity, 1);
      expect(entry.lots, isEmpty);
    });

    test('the product already chosen is one more of it', () {
      final entry = ScrapScan.apply(
        ScrapEntry(product: product(3), quantity: 2),
        scanned(product(3)),
        severalLots: false,
      )!;

      expect(entry.quantity, 3);
    });

    test('scanning it again keeps the lot it already has', () {
      final entry = ScrapScan.apply(
        ScrapEntry(product: product(4, tracking: 'lot'), lots: const [ScrapChip(41, 'LOT-41')]),
        scanned(product(4, tracking: 'lot')),
        severalLots: false,
      )!;

      expect(entry.lots.single.id, 41);
      expect(entry.quantity, 2);
    });

    test('another product starts again at one, with none of the last one\'s lots', () {
      final entry = ScrapScan.apply(
        ScrapEntry(
          product: product(4, tracking: 'lot'),
          lots: const [ScrapChip(41, 'LOT-41')],
          quantity: 5,
        ),
        scanned(product(3)),
        severalLots: false,
      )!;

      expect(entry.product!['id'], 3);
      expect(entry.quantity, 1);
      expect(entry.lots, isEmpty);
    });

    test('a serial-numbered product is not added to by scanning it again', () {
      final entry = ScrapScan.apply(
        ScrapEntry(product: product(5, tracking: 'serial'), quantity: 1),
        scanned(product(5, tracking: 'serial')),
        severalLots: false,
      )!;

      expect(entry.quantity, 1, reason: 'one unit per serial number');
    });
  });

  group('a lot or serial number', () {
    test('names its product, and is chosen, at one', () {
      final entry = ScrapScan.apply(
        const ScrapEntry(),
        scannedLot(product(4, tracking: 'lot'), 41),
        severalLots: false,
      )!;

      expect(entry.product!['id'], 4);
      expect(entry.lots.single.id, 41);
      expect(entry.quantity, 1);
    });

    test('the lot already chosen, scanned again, is one more', () {
      final entry = ScrapScan.apply(
        ScrapEntry(
          product: product(4, tracking: 'lot'),
          lots: const [ScrapChip(41, 'LOT-41')],
          quantity: 2,
        ),
        scannedLot(product(4, tracking: 'lot'), 41),
        severalLots: false,
      )!;

      expect(entry.quantity, 3);
      expect(entry.lots.single.id, 41);
    });

    test('another lot of the same product replaces it, at one', () {
      final entry = ScrapScan.apply(
        ScrapEntry(
          product: product(4, tracking: 'lot'),
          lots: const [ScrapChip(41, 'LOT-41')],
          quantity: 4,
        ),
        scannedLot(product(4, tracking: 'lot'), 42),
        severalLots: false,
      )!;

      expect(entry.lots.single.id, 42);
      expect(entry.quantity, 1);
    });

    test('a lot of another product changes the product too', () {
      final entry = ScrapScan.apply(
        ScrapEntry(product: product(3), quantity: 6),
        scannedLot(product(4, tracking: 'lot'), 41),
        severalLots: false,
      )!;

      expect(entry.product!['id'], 4);
      expect(entry.lots.single.id, 41);
      expect(entry.quantity, 1);
    });

    test('where several can be chosen (Odoo 20 serials), each scan adds one', () {
      var entry = ScrapScan.apply(
        const ScrapEntry(),
        scannedLot(product(5, tracking: 'serial'), 51),
        severalLots: true,
      )!;
      entry = ScrapScan.apply(
        entry,
        scannedLot(product(5, tracking: 'serial'), 52),
        severalLots: true,
      )!;

      expect(entry.lots.map((l) => l.id), [51, 52]);
    });

    test('and the same serial number twice is still one', () {
      var entry = ScrapScan.apply(
        const ScrapEntry(),
        scannedLot(product(5, tracking: 'serial'), 51),
        severalLots: true,
      )!;
      entry = ScrapScan.apply(
        entry,
        scannedLot(product(5, tracking: 'serial'), 51),
        severalLots: true,
      )!;

      expect(entry.lots.map((l) => l.id), [51]);
    });
  });

  group('what is not a scan to act on', () {
    test('not one of the order\'s products', () {
      expect(
        ScrapScan.apply(const ScrapEntry(), {'kind': 'notAllowed'}, severalLots: false),
        isNull,
      );
    });

    test('neither a product nor a lot', () {
      expect(
        ScrapScan.apply(const ScrapEntry(), {'kind': 'unknown'}, severalLots: false),
        isNull,
      );
    });
  });

  group('the digipad\'s arithmetic', () {
    test('steps by one and stops at zero', () {
      expect(QuantityMath.step(2, 1), 3);
      expect(QuantityMath.step(1, -1), 0);
      expect(QuantityMath.step(0, -1), 0, reason: '`Math.max(quantity + interval, 0)`');
    });

    test('keeps the two decimals of Product Unit', () {
      expect(QuantityMath.step(0.1, 0.2), 0.3, reason: 'no 0.30000000000000004');
      expect(QuantityMath.round(2.345), anyOf(2.34, 2.35));
      expect(QuantityMath.round(2.5), 2.5);
    });

    test('shows whole numbers without a decimal point', () {
      expect(QuantityMath.format(3), '3');
      expect(QuantityMath.format(2.5), '2.5');
      expect(QuantityMath.format(2.25), '2.25');
      expect(QuantityMath.format(0), '0');
    });

    test('reads what was typed', () {
      expect(QuantityMath.parse('2.5'), 2.5);
      expect(QuantityMath.parse('1,5'), 1.5);
      expect(QuantityMath.parse('  4 '), 4);
      expect(QuantityMath.parse(''), isNull);
      expect(QuantityMath.parse('abc'), isNull);
    });
  });
}
