import 'fake_odoo.dart';

/// `/stock_barcode/get_specific_barcode_data` of Odoo 19 and 20, answering from
/// a [FakeOdoo]'s tables: every model is searched, a digits-only barcode is
/// matched with `ilike` on its zero-stripped value in a GS1 database, and the
/// product of a matched lot or packaging comes back beside it. Records are
/// returned the way `read(load=False)` gives them, many2one as a bare id.
Future<dynamic> Function(String, String, Map<String, dynamic>)
fakeBarcodeController(FakeOdoo odoo, {bool gs1 = false}) {
  const fields = {
    'stock.location': [
      'barcode',
      'display_name',
      'name',
      'parent_path',
      'usage',
    ],
    'product.product': [
      'barcode',
      'categ_id',
      'code',
      'default_code',
      'display_name',
      'is_storable',
      'tracking',
      'uom_id',
    ],
    'product.uom': ['barcode', 'product_id', 'uom_id'],
    'stock.lot': ['name', 'ref', 'product_id'],
    'stock.package': ['name', 'location_id', 'package_type_id'],
  };
  const barcodeField = {
    'stock.location': 'barcode',
    'product.product': 'barcode',
    'product.uom': 'barcode',
    'stock.lot': 'name',
    'stock.package': 'name',
  };

  Map<String, dynamic> read(String model, Map<String, dynamic> row) => {
    'id': row['id'],
    for (final field in fields[model]!)
      if (row.containsKey(field)) field: row[field],
  };

  return (path, method, args) async {
    var barcode = args['barcode'] as String;
    var operator = '=';
    if (gs1 && RegExp(r'^\d+$').hasMatch(barcode)) {
      barcode = BigInt.parse(barcode).toString();
      operator = 'ilike';
    }
    final domains =
        (args['domains_by_model'] as Map?)?.cast<String, dynamic>() ?? {};
    final result = <String, List<Map<String, dynamic>>>{};

    void add(String model, Iterable<Map<String, dynamic>> rows) {
      if (rows.isEmpty) return;
      (result[model] ??= []).addAll(rows.map((row) => read(model, row)));
    }

    for (final model in barcodeField.keys) {
      final rows = odoo.tables[model] ?? const <Map<String, dynamic>>[];
      final found = [
        for (final row in rows)
          if (_matches(row[barcodeField[model]], operator, barcode) &&
              _extra(row, domains[model]))
            row,
      ];
      add(model, found);
      if (model == 'stock.lot' || model == 'product.uom') {
        final ids = {for (final row in found) row['product_id']};
        add('product.product', [
          for (final p
              in odoo.tables['product.product'] ??
                  const <Map<String, dynamic>>[])
            if (ids.contains(p['id'])) p,
        ]);
      }
    }
    return result;
  };
}

bool _matches(Object? stored, String operator, String wanted) {
  if (stored is! String) return false;
  return operator == '='
      ? stored == wanted
      : stored.toLowerCase().contains(wanted.toLowerCase());
}

bool _extra(Map<String, dynamic> row, Object? domain) {
  if (domain is! List) return true;
  return domain.every((leaf) => row[(leaf as List)[0]] == leaf[2]);
}
