import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/model/serial_numbers.dart';

/// What the form shows for "10 serial numbers will be made" is Odoo's own counting.
/// The expected values below were produced by running `generate_lot_names` from the
/// Odoo 16, 18 and 20 sources themselves (they agree on every one of these), so a
/// change in the helper that departs from Odoo fails here.
void main() {
  const fromOdoo = <(String, int, List<String>)>[
    ('SN001', 3, ['SN001', 'SN002', 'SN003']),
    ('SN009', 3, ['SN009', 'SN010', 'SN011']),
    ('mm', 3, ['mm0', 'mm1', 'mm2']),
    ('mm5', 3, ['mm5', 'mm6', 'mm7']),
    ('A1B007C', 2, ['A1B007C', 'A1B008C']),
    (
      'BAV023B00001S00001',
      3,
      ['BAV023B00001S00001', 'BAV023B00001S00002', 'BAV023B00001S00003'],
    ),
    ('007', 4, ['007', '008', '009', '010']),
    ('x9', 3, ['x9', 'x10', 'x11']),
    ('9', 3, ['9', '10', '11']),
    ('abc0099', 3, ['abc0099', 'abc0100', 'abc0101']),
    ('LOT-0009-X', 3, ['LOT-0009-X', 'LOT-0010-X', 'LOT-0011-X']),
    ('1-1', 3, ['1-1', '1-2', '1-3']),
    ('a1b1', 2, ['a1b1', 'a1b2']),
    ('99', 3, ['99', '100', '101']),
    ('0', 3, ['0', '1', '2']),
    ('t', 3, ['t0', 't1', 't2']),
    ('t0', 1, ['t0']),
    ('SN-0099', 3, ['SN-0099', 'SN-0100', 'SN-0101']),
    ('2024-05-0007', 3, ['2024-05-0007', '2024-05-0008', '2024-05-0009']),
  ];

  for (final (first, count, expected) in fromOdoo) {
    test('$first x $count counts as Odoo does', () {
      expect(SerialNumbers.countUp(first, count), expected);
    });
  }

  test('the last number goes up and keeps its zeros', () {
    expect(SerialNumbers.countUp('SN009', 3), ['SN009', 'SN010', 'SN011']);
  });

  test('a name with no number is counted from zero', () {
    expect(SerialNumbers.countUp('mm', 3), ['mm0', 'mm1', 'mm2']);
  });

  test('a number too long for an int does not overflow', () {
    expect(SerialNumbers.countUp('SN99999999999999999999', 2), [
      'SN99999999999999999999',
      'SN100000000000000000000',
    ]);
  });

  test('none, and one', () {
    expect(SerialNumbers.countUp('SN001', 0), isEmpty);
    expect(SerialNumbers.countUp('SN001', 1), ['SN001']);
  });
}
