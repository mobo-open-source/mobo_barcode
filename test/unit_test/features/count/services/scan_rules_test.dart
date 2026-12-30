import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/services/scan_rules.dart';

/// The rules mirror Odoo 20's `stock_barcode` client (`barcode_picking_model.js`
/// `_setLocationFromBarcode`, `_isSublocation`) — the comment on each test
/// names the behaviour it pins.
void main() {
  group('ScanRules.locationRole', () {
    test('a delivery can only scan where to take from', () {
      for (final pending in [true, false]) {
        expect(
          ScanRules.locationRole(
            pickingTypeCode: 'outgoing',
            hasPendingLines: pending,
          ),
          LocationScanRole.source,
        );
      }
    });

    test('a receipt can only scan where to put to', () {
      for (final pending in [true, false]) {
        expect(
          ScanRules.locationRole(
            pickingTypeCode: 'incoming',
            hasPendingLines: pending,
          ),
          LocationScanRole.destination,
        );
      }
    });

    test('an internal transfer scans its source first', () {
      expect(
        ScanRules.locationRole(
          pickingTypeCode: 'internal',
          hasPendingLines: false,
        ),
        LocationScanRole.source,
      );
    });

    test(
      'an internal transfer scans the destination once lines are scanned',
      () {
        expect(
          ScanRules.locationRole(
            pickingTypeCode: 'internal',
            hasPendingLines: true,
          ),
          LocationScanRole.destination,
        );
      },
    );

    test('an unknown operation type is treated like an internal one', () {
      expect(
        ScanRules.locationRole(pickingTypeCode: null, hasPendingLines: false),
        LocationScanRole.source,
      );
      expect(
        ScanRules.locationRole(pickingTypeCode: null, hasPendingLines: true),
        LocationScanRole.destination,
      );
    });
  });

  group('ScanRules.isSublocation', () {
    test('a location is inside itself and inside its ancestors', () {
      expect(ScanRules.isSublocation('1/7/22/', '1/7/22/'), isTrue);
      expect(ScanRules.isSublocation('1/7/22/', '1/7/'), isTrue);
      expect(ScanRules.isSublocation('1/7/22/', '1/'), isTrue);
    });

    test('a sibling or a parent is not inside', () {
      expect(ScanRules.isSublocation('1/7/23/', '1/7/22/'), isFalse);
      expect(ScanRules.isSublocation('1/7/', '1/7/22/'), isFalse);
    });

    test('compares whole path segments, not digits', () {
      // "1/70/" starts with "1/7" as text, but 70 is not under 7.
      expect(ScanRules.isSublocation('1/70/', '1/7/'), isFalse);
    });

    test('an unreadable path never counts against the location', () {
      expect(ScanRules.isSublocation(null, '1/7/'), isTrue);
      expect(ScanRules.isSublocation('1/7/22/', null), isTrue);
      expect(ScanRules.isSublocation(false, '1/7/'), isTrue);
      expect(ScanRules.isSublocation('', '1/7/'), isTrue);
    });
  });

  group('ScanRules.rankLots', () {
    Map<String, dynamic> lot(int id, String name, int product) => {
      'id': id,
      'name': name,
      'product_id': product,
    };

    List<int> ids(List<Map<String, dynamic>> rows) => [
      for (final row in rows) row['id'] as int,
    ];

    test('with nothing to go on the server order stands', () {
      final ranked = ScanRules.rankLots([
        lot(1, 'L1', 10),
        lot(2, 'L1', 20),
      ], scanned: 'L1');

      expect(ids(ranked), [1, 2]);
    });

    test('the product scanned last wins', () {
      final ranked = ScanRules.rankLots(
        [lot(1, 'L1', 10), lot(2, 'L1', 20)],
        scanned: 'L1',
        lastProductId: 20,
      );

      expect(ids(ranked), [2, 1]);
    });

    test('a product the transfer is moving beats one it is not', () {
      final ranked = ScanRules.rankLots(
        [lot(1, 'L1', 10), lot(2, 'L1', 20)],
        scanned: 'L1',
        transferProductIds: {20},
      );

      expect(ids(ranked), [2, 1]);
    });

    test('the last scanned product beats merely being on the transfer', () {
      final ranked = ScanRules.rankLots(
        [lot(1, 'L1', 10), lot(2, 'L1', 20), lot(3, 'L1', 30)],
        scanned: 'L1',
        lastProductId: 30,
        transferProductIds: {10, 20, 30},
      );

      expect(ids(ranked).first, 3);
    });

    test('an exact name beats a lot an ilike let in', () {
      final ranked = ScanRules.rankLots(
        [lot(1, '2024001', 10), lot(2, '024001', 20)],
        scanned: '024001',
        // Even the product scanned last does not rescue a different lot name.
        lastProductId: 10,
        transferProductIds: {10},
      );

      expect(ids(ranked).first, 2);
    });

    test('reads a many2one that arrived as [id, name]', () {
      final ranked = ScanRules.rankLots(
        [
          {
            'id': 1,
            'name': 'L1',
            'product_id': [10, 'A'],
          },
          {
            'id': 2,
            'name': 'L1',
            'product_id': [20, 'B'],
          },
        ],
        scanned: 'L1',
        lastProductId: 20,
      );

      expect(ids(ranked), [2, 1]);
    });

    test('does not change the list it was given', () {
      final candidates = [lot(1, 'L1', 10), lot(2, 'L1', 20)];
      ScanRules.rankLots(candidates, scanned: 'L1', lastProductId: 20);

      expect(ids(candidates), [1, 2]);
    });
  });

  group('ScanRules.unknownBarcodeMessage', () {
    test('names the code that was read', () {
      expect(
        ScanRules.unknownBarcodeMessage('8901234567890'),
        'No product, location, lot or package found for barcode '
        '8901234567890.',
      );
    });

    test('is a sentence for the operator, not a bare tag', () {
      final message = ScanRules.unknownBarcodeMessage('X1');

      expect(message, isNot(contains('invalide')));
      expect(message, endsWith('.'));
    });

    test('cuts a long label short', () {
      final label = '01${'9' * 60}';
      final message = ScanRules.unknownBarcodeMessage(label);

      expect(message, contains('${label.substring(0, 40)}…'));
      expect(message, isNot(contains(label)));
    });

    test('ignores whitespace around the code', () {
      expect(
        ScanRules.unknownBarcodeMessage('  ABC \n'),
        'No product, location, lot or package found for barcode ABC.',
      );
    });
  });
}
