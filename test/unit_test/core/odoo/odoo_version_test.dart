import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/odoo/odoo_version.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';

void main() {
  _effectiveMajorTests();

  group('OdooVersion.parseMajor', () {
    test('parses the plain release string', () {
      expect(OdooVersion.parseMajor('16.0'), 16);
      expect(OdooVersion.parseMajor('17.0'), 17);
      expect(OdooVersion.parseMajor('18.0'), 18);
      expect(OdooVersion.parseMajor('19.0'), 19);
    });

    test('parses the enterprise and dated suffixes Odoo reports', () {
      expect(OdooVersion.parseMajor('16.0+e'), 16);
      expect(OdooVersion.parseMajor('17.0-20240101'), 17);
      expect(OdooVersion.parseMajor('18.0+e-20250110'), 18);
    });

    test('parses the SaaS form', () {
      expect(OdooVersion.parseMajor('saas~16.3'), 16);
      expect(OdooVersion.parseMajor('saas~18.1+e'), 18);
    });

    test('parses the base module version used for discovery', () {
      expect(OdooVersion.parseMajor('16.0.1.3'), 16);
      expect(OdooVersion.parseMajor('19.0.1.0'), 19);
    });

    test('rejects values that must not be mistaken for a version', () {
      // Older builds persisted the literal string 'null' for an unknown
      // version; treating it as a real value is what broke account switching.
      expect(OdooVersion.parseMajor('null'), isNull);
      expect(OdooVersion.parseMajor(''), isNull);
      expect(OdooVersion.parseMajor(null), isNull);
      expect(OdooVersion.parseMajor('unknown'), isNull);
      expect(OdooVersion.parseMajor('0'), isNull);
    });
  });

  group('OdooCompat field selection', () {
    test('storable filter matches each release', () {
      expect(const OdooCompat(16).storableLeaf, ['type', '=', 'product']);
      expect(const OdooCompat(17).storableLeaf, ['type', '=', 'product']);
      expect(const OdooCompat(18).storableLeaf, ['is_storable', '=', true]);
      expect(const OdooCompat(19).storableLeaf, ['is_storable', '=', true]);
    });

    test('move line quantity field renamed in 17', () {
      expect(const OdooCompat(16).moveLineQty, 'qty_done');
      expect(const OdooCompat(17).moveLineQty, 'quantity');
      expect(const OdooCompat(18).moveLineQty, 'quantity');
      expect(const OdooCompat(19).moveLineQty, 'quantity');
    });

    test('move quantity field renamed in 17', () {
      expect(const OdooCompat(16).moveQty, 'quantity_done');
      expect(const OdooCompat(17).moveQty, 'quantity');
    });

    test('capabilities gated by release', () {
      expect(const OdooCompat(16).hasPicked, isFalse);
      expect(const OdooCompat(17).hasPicked, isTrue);

      expect(const OdooCompat(16).hasWebSave, isFalse);
      expect(const OdooCompat(17).hasWebSave, isTrue);

      expect(const OdooCompat(16).hasQuantBarcodeFields, isFalse);
      expect(const OdooCompat(17).hasQuantBarcodeFields, isTrue);

      expect(const OdooCompat(16).hasBarcodeReturnPicking, isFalse);
      expect(const OdooCompat(17).hasBarcodeReturnPicking, isTrue);

      expect(const OdooCompat(18).hasTrackConfirmation, isTrue);
      expect(const OdooCompat(19).hasTrackConfirmation, isFalse);

      expect(const OdooCompat(18).hasMobileField, isTrue);
      expect(const OdooCompat(19).hasMobileField, isFalse);
    });

    test('package model renamed in 19', () {
      expect(const OdooCompat(16).packageModel, 'stock.quant.package');
      expect(const OdooCompat(17).packageModel, 'stock.quant.package');
      expect(const OdooCompat(18).packageModel, 'stock.quant.package');
      expect(const OdooCompat(19).packageModel, 'stock.package');

      // The barcode endpoint keys its payload by model name, so the two must
      // stay in step — reading the wrong key is why package scans were
      // silently ignored.
      for (final major in [16, 17, 18, 19]) {
        expect(
          OdooCompat(major).packageDataKey,
          OdooCompat(major).packageModel,
        );
      }
    });

    test('packaging model replaced in 19', () {
      expect(const OdooCompat(18).packagingModel, 'product.packaging');
      expect(const OdooCompat(19).packagingModel, 'product.uom');
      expect(const OdooCompat(18).packagingCarriesQty, isTrue);
      expect(const OdooCompat(19).packagingCarriesQty, isFalse);
    });

    test('UoM conversion direction flips in 19', () {
      // A dozen is 12 units. Up to 18 `factor` is a ratio (dozen = 1/12);
      // from 19 it is an absolute quantity (dozen = 12).
      expect(const OdooCompat(18).convertUomQty(1, 1 / 12, 1), closeTo(12, 1e-9));
      expect(const OdooCompat(19).convertUomQty(1, 12, 1), closeTo(12, 1e-9));

      // A zero factor would divide by zero; the quantity passes through.
      expect(const OdooCompat(18).convertUomQty(5, 0, 1), 5);
      expect(const OdooCompat(19).convertUomQty(5, 1, 0), 5);
    });

    test('onchange spec is flattened only for 16', () {
      const nested = {
        'location_id': {'fields': {}},
        'quantity': {},
      };
      expect(const OdooCompat(16).usesNestedOnchangeSpec, isFalse);
      expect(const OdooCompat(17).usesNestedOnchangeSpec, isTrue);
      expect(
        OdooCompat.flattenOnchangeSpec(nested),
        {'location_id': '', 'quantity': ''},
      );
    });
  });

  group('InventoryItem.fromMoveLine quantities', () {
    Map<String, dynamic> base() => {
          'id': 1,
          'product_id': [7, '[FURN_7888] Desk Stand with Screen'],
          'location_id': [8, 'WH/Stock'],
          'lot_name': false,
          'product_uom_id': [1, 'Units'],
        };

    test('Odoo 16 row reads demand from reserved_uom_qty', () {
      final item = InventoryItem.fromMoveLine({
        ...base(),
        'qty_done': 0.0,
        'reserved_uom_qty': 12.0,
      });
      expect(item.quantity, 0.0);
      // Was 0 before: the parser read product_uom_qty, which stock.move.line
      // does not have on any release.
      expect(item.theoreticalQuantity, 12.0);
    });

    test('Odoo 16 row reports a partially scanned line', () {
      final item = InventoryItem.fromMoveLine({
        ...base(),
        'qty_done': 5.0,
        'reserved_uom_qty': 12.0,
      });
      expect(item.quantity, 5.0);
      expect(item.theoreticalQuantity, 12.0);
    });

    test('Odoo 19 qty_done shim is not mistaken for a 16 row', () {
      // stock_barcode on 19 re-adds qty_done as a compute/inverse dummy, so a
      // 19 payload carries both keys. Absence of reserved_uom_qty is what marks
      // it as 17+, so the processed amount comes from `quantity` + `picked`,
      // not from the shimmed qty_done.
      final item = InventoryItem.fromMoveLine({
        ...base(),
        'qty_done': 0.0,
        'quantity': 4.0,
        'picked': true,
      });
      expect(item.quantity, 4.0);
    });
  });

  group('InventoryItem.fromMoveLine on Odoo 17+', () {
    Map<String, dynamic> base() => {
          'id': 1,
          'product_id': [7, '[FURN_9001] Flipover'],
          'location_id': [8, 'WH/Stock'],
          'lot_name': false,
          'product_uom_id': [1, 'Units'],
          'move_id': [55, 'WH/IN/00013'],
        };

    test('unpicked line is not counted as processed', () {
      // 17+ pre-fills `quantity` with the reserved amount, so without the
      // `picked` flag the app would report a full line as already scanned.
      final item = InventoryItem.fromMoveLine(
        {...base(), 'quantity': 12.0, 'picked': false},
      );
      expect(item.quantity, 0.0);
      // Demand is the line's own quantity — its reservation, which is what
      // Odoo's barcode client seeds `reserved_uom_qty` from on load.
      expect(item.theoreticalQuantity, 12.0);
    });

    test('picked line reports what was actually processed', () {
      final item = InventoryItem.fromMoveLine(
        {...base(), 'quantity': 3.0, 'picked': true},
        );
      // Once picked, done and demand are both `quantity`, so the line reads
      // 3/3 — exactly what Odoo's own barcode screen shows for it.
      expect(item.quantity, 3.0);
      expect(item.theoreticalQuantity, 3.0);
    });

    test('demand comes from the line, never from its move', () {
      // Regression: the demand used to be read from
      // `stock.move.product_uom_qty`, which counts the *whole* move. A move
      // demanding 125 but only partly reserved onto this line rendered as
      // "10/125" where Odoo shows "10/10".
      final item = InventoryItem.fromMoveLine(
        {...base(), 'quantity': 10.0, 'picked': true},
      );
      expect(item.quantity, 10.0);
      expect(item.theoreticalQuantity, 10.0);
    });

    test('line added in the app reports its own quantity as demand', () {
      // Such a line has no reservation and its move carries no demand at all,
      // which used to render as "2/0". Odoo shows "2/2".
      final item = InventoryItem.fromMoveLine(
        {...base(), 'quantity': 2.0, 'picked': true},
      );
      expect(item.quantity, 2.0);
      expect(item.theoreticalQuantity, 2.0);
    });
  });
}

void _effectiveMajorTests() {
  group('OdooVersion.effectiveMajor', () {
    late List<Map<String, dynamic>> probes;
    late Object? Function() answer;

    setUp(() {
      OdooVersion.reset();
      probes = [];
      answer = () => <String, dynamic>{};
      OdooVersion.probeCall = (payload) async {
        probes.add(payload);
        final result = answer();
        if (result is Exception) throw result;
        return result;
      };
    });

    tearDown(OdooVersion.reset);

    test('a development build of 20 reports 19 and is recognised by uom_id',
        () async {
      answer = () => {
            'uom_id': {'type': 'many2one'},
          };

      expect(await OdooVersion.effectiveMajor(19, identity: 'a'), 20);
    });

    test('a real 19 has no uom_id on stock.move', () async {
      answer = () => <String, dynamic>{};

      expect(await OdooVersion.effectiveMajor(19, identity: 'a'), 19);
    });

    test('asks stock.move for uom_id and nothing else', () async {
      await OdooVersion.effectiveMajor(19, identity: 'a');

      expect(probes.single['model'], 'stock.move');
      expect(probes.single['method'], 'fields_get');
      expect(probes.single['args'], [
        ['uom_id'],
        ['type'],
      ]);
    });

    test('only a server that reports 19 is asked', () async {
      for (final major in [16, 17, 18, 20]) {
        expect(await OdooVersion.effectiveMajor(major, identity: 'a'), major);
      }
      expect(probes, isEmpty);
    });

    test('the answer is kept for the account, not asked again', () async {
      answer = () => {
            'uom_id': {'type': 'many2one'},
          };

      await OdooVersion.effectiveMajor(19, identity: 'a');
      await OdooVersion.effectiveMajor(19, identity: 'a');
      await OdooVersion.effectiveMajor(19, identity: 'a');

      expect(probes, hasLength(1));
    });

    test('another account is asked for itself', () async {
      answer = () => {
            'uom_id': {'type': 'many2one'},
          };
      await OdooVersion.effectiveMajor(19, identity: 'a');
      answer = () => <String, dynamic>{};

      expect(await OdooVersion.effectiveMajor(19, identity: 'b'), 19);
      expect(await OdooVersion.effectiveMajor(19, identity: 'a'), 20);
    });

    test('concurrent callers share one probe', () async {
      answer = () => {
            'uom_id': {'type': 'many2one'},
          };

      final results = await Future.wait([
        OdooVersion.effectiveMajor(19, identity: 'a'),
        OdooVersion.effectiveMajor(19, identity: 'a'),
      ]);

      expect(results, [20, 20]);
      expect(probes, hasLength(1));
    });

    test('a probe that fails keeps the reported number and asks again',
        () async {
      answer = () => Exception('offline');
      expect(await OdooVersion.effectiveMajor(19, identity: 'a'), 19);

      answer = () => {
            'uom_id': {'type': 'many2one'},
          };
      expect(await OdooVersion.effectiveMajor(19, identity: 'a'), 20);
      expect(probes, hasLength(2));
    });

    test('an answer that is not a field map says nothing', () async {
      answer = () => 'garbage';

      expect(await OdooVersion.effectiveMajor(19, identity: 'a'), 19);
    });

    test('reset forgets what was learned', () async {
      answer = () => {
            'uom_id': {'type': 'many2one'},
          };
      await OdooVersion.effectiveMajor(19, identity: 'a');

      OdooVersion.reset();
      await OdooVersion.effectiveMajor(19, identity: 'a');

      expect(probes, hasLength(2));
    });
  });
}
