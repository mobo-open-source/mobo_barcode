import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/barcode_nomenclature.dart';
import 'package:mobo_barcode/core/odoo/barcode_parser.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';

/// A GS1 label scanned on Odoo 16, 17, 18, 19 and 20, with and without
/// Enterprise `stock_barcode`, resolved end to end: nomenclature, decoding and
/// the server lookup.
///
/// The server is a small in-memory database behind two fakes. The first
/// behaves like `/stock_barcode/get_specific_barcode_data` of each release
/// (checked against the 16, 17, 18, 19 and 20 sources): 16 to 18 take a
/// `model_name` and answer for that model alone, 19 and 20 ignore it and search
/// every model; a GS1 database matches a digits-only barcode with `ilike` on its
/// zero-stripped value; the product of a matched lot or packaging comes back
/// beside it. The second answers the plain `search_read` calls Community makes.
void main() {
  // ---------------------------------------------------------------- the rules

  /// Odoo's own default GS1 rules (`barcodes_gs1_nomenclature`), as sent by
  /// `barcode.rule`.
  BarcodeNomenclature gs1Nomenclature({
    String? separator = r'(Alt029|#|\x1D)',
  }) {
    const rules = [
      (100, 'package', r'(00)(\d{18})', 'identifier', false),
      (101, 'product', r'(01)(\d{14})', 'identifier', false),
      (102, 'product', r'(02)(\d{14})', 'identifier', false),
      (110, 'location_dest', r'(410)(\d{13})', 'identifier', false),
      (114, 'location', r'(414)(\d{13})', 'identifier', false),
      (125, 'lot', r'(10)([!"%-/0-9:-?A-Z_a-z]{0,20})', 'alpha', false),
      (126, 'lot', r'(21)([!"%-/0-9:-?A-Z_a-z]{0,20})', 'alpha', false),
      (137, 'pack_date', r'(13)(\d{6})', 'date', false),
      (138, 'use_date', r'(15)(\d{6})', 'date', false),
      (139, 'expiration_date', r'(17)(\d{6})', 'date', false),
      (300, 'quantity', r'(30)(\d{0,8})', 'measure', false),
      (305, 'quantity', r'(37)(\d{0,8})', 'measure', false),
      (310, 'quantity', r'(310[0-5])(\d{6})', 'measure', true),
      (365, 'quantity', r'(365[0-5])(\d{6})', 'measure', true),
      (
        500,
        'package_type',
        r'(91)([!"%-/0-9:-?A-Z_a-z]{0,90})',
        'alpha',
        false,
      ),
    ];
    return BarcodeNomenclature(
      id: 2,
      name: 'Default GS1 Nomenclature',
      upcEanConv: 'always',
      isGs1: true,
      gs1SeparatorFnc1: separator,
      rules: [
        for (final (sequence, type, pattern, contentType, decimal) in rules)
          BarcodeRule(
            id: sequence,
            name: type,
            sequence: sequence,
            type: type,
            encoding: 'gs1-128',
            pattern: pattern,
            alias: '0',
            gs1ContentType: contentType,
            gs1DecimalUsage: decimal,
            associatedUomId: sequence == 365 ? 7 : null,
          ),
      ],
    );
  }

  final checker = BarcodeParser();

  /// [body] with its GS1 check digit appended.
  String withCheckDigit(String body) =>
      '$body${checker.getBarcodeCheckDigit('${body}0')}';

  // ------------------------------------------------------------ the database

  const fnc1 = '\u001D';
  final gtinLot = '09501101530003'; // product 1, lot-tracked, EAN 9501101530003
  final gtinPlain = '04006381333931'; // product 2, untracked
  final gln = withCheckDigit('061414112345'); // location 4
  final sscc = withCheckDigit('00000000000000012'); // package 20

  /// What the server holds, with every many2one as a bare id.
  Map<String, List<Map<String, dynamic>>> database(int major) {
    final packaging = major >= 19 ? 'product.uom' : 'product.packaging';
    final package = major >= 19 ? 'stock.package' : 'stock.quant.package';
    return {
      'product.product': [
        {
          'id': 1,
          'barcode': '9501101530003',
          'default_code': 'LOT-1',
          'code': 'LOT-1',
          'display_name': 'Lot Product',
          'categ_id': 1,
          'tracking': 'lot',
          'uom_id': 1,
          'is_storable': true,
          'detailed_type': 'product',
        },
        {
          // Odoo's demo "Customized Cabinet (USA)": counted in cubic feet, its
          // barcode stored as the whole GTIN-14.
          'id': 3,
          'barcode': '06016478559999',
          'default_code': 'E-COM99',
          'code': 'E-COM99',
          'display_name': 'Customized Cabinet (USA)',
          'categ_id': 1,
          'tracking': major >= 20 ? false : 'none',
          'uom_id': 7,
          'is_storable': true,
          'detailed_type': 'product',
        },
        {
          'id': 2,
          'barcode': '4006381333931',
          'default_code': 'PLAIN',
          'code': 'PLAIN',
          'display_name': 'Plain Product',
          'categ_id': 1,
          'tracking': major >= 20 ? false : 'none',
          'uom_id': 1,
          'is_storable': true,
          'detailed_type': 'product',
        },
      ],
      'stock.lot': [
        {'id': 10, 'name': 'ABC123', 'ref': false, 'product_id': 1},
        // The same name on another product.
        {'id': 11, 'name': 'ABC123', 'ref': false, 'product_id': 2},
        {'id': 12, 'name': '000123', 'ref': false, 'product_id': 1},
        // A name that merely contains 123.
        {'id': 13, 'name': '2000123', 'ref': false, 'product_id': 1},
      ],
      'stock.location': [
        {
          'id': 4,
          'barcode': gln,
          'display_name': 'WH/Stock/Bin 1',
          'name': 'Bin 1',
          'parent_path': '1/2/4/',
          'usage': 'internal',
        },
        {
          'id': 5,
          'barcode': 'WH-$gln-X',
          'display_name': 'WH/Stock/Bin 2',
          'name': 'Bin 2',
          'parent_path': '1/2/5/',
          'usage': 'internal',
        },
      ],
      package: [
        {
          'id': 20,
          // The SSCC is 18 digits with the check digit in them; the package
          // is named with the leading zeros dropped.
          'name': BigInt.parse(sscc).toString(),
          'location_id': 4,
          'package_type_id': false,
        },
      ],
      packaging: const [],
    };
  }

  // ------------------------------------------------------------------ fakes

  const barcodeField = {
    'stock.location': 'barcode',
    'product.product': 'barcode',
    'product.packaging': 'barcode',
    'product.uom': 'barcode',
    'stock.lot': 'name',
    'stock.quant.package': 'name',
    'stock.package': 'name',
    'stock.package.type': 'barcode',
  };

  const many2one = {
    'product_id',
    'uom_id',
    'location_id',
    'package_type_id',
    'categ_id',
  };

  bool leafMatches(Map<String, dynamic> row, List<dynamic> leaf) {
    final field = leaf[0] as String;
    final operator = leaf[1] as String;
    final wanted = leaf[2];
    final value = row[field];
    switch (operator) {
      case '=':
        return value == wanted;
      case 'ilike':
        return value is String &&
            value.toLowerCase().contains('$wanted'.toLowerCase());
      case 'in':
        return (wanted as List).contains(value);
    }
    throw UnsupportedError('operator $operator');
  }

  List<Map<String, dynamic>> search(
    Map<String, List<Map<String, dynamic>>> db,
    String model,
    List<dynamic> domain, {
    int? limit,
  }) {
    final found = [
      for (final row in db[model] ?? const <Map<String, dynamic>>[])
        if (domain.every((leaf) => leafMatches(row, leaf as List))) row,
    ];
    return limit == null ? found : found.take(limit).toList();
  }

  /// `/stock_barcode/get_specific_barcode_data` as release [major] answers it.
  Future<dynamic> Function(String, String, Map<String, dynamic>) controller(
    int major,
    Map<String, List<Map<String, dynamic>>> db,
  ) {
    final packaging = major >= 19 ? 'product.uom' : 'product.packaging';
    final package = major >= 19 ? 'stock.package' : 'stock.quant.package';
    final everyModel = [
      'stock.location',
      'product.product',
      packaging,
      'stock.lot',
      package,
      if (major >= 19) 'stock.package.type',
    ];

    return (path, method, args) async {
      // 16 to 18 declare `model_name` as required; 19 and 20 take **kwargs.
      if (major < 19 && !args.containsKey('model_name')) {
        throw ArgumentError('missing model_name');
      }
      final modelName = args['model_name'];
      final models = (major < 19 && modelName is String)
          ? [modelName]
          : everyModel;
      final domainsByModel =
          (args['domains_by_model'] as Map?)?.cast<String, dynamic>() ?? {};

      var barcode = args['barcode'] as String;
      var operator = '=';
      // The nomenclature is GS1 here: digits-only barcodes lose their padding.
      if (RegExp(r'^\d+$').hasMatch(barcode)) {
        barcode = BigInt.parse(barcode).toString();
        operator = 'ilike';
      }

      final result = <String, List<Map<String, dynamic>>>{};
      void add(String model, Iterable<Map<String, dynamic>> rows) {
        if (rows.isNotEmpty) {
          (result[model] ??= []).addAll(rows.map((r) => Map.of(r)));
        }
      }

      for (final model in models) {
        final extra = domainsByModel[model];
        final rows = search(db, model, [
          [barcodeField[model], operator, barcode],
          if (extra is List) ...extra,
        ]);
        add(model, rows);
        // The product of a matched lot or packaging comes along.
        if (model == 'stock.lot' || model == packaging) {
          final ids = {for (final row in rows) row['product_id']};
          add('product.product', [
            for (final p in db['product.product']!)
              if (ids.contains(p['id'])) p,
          ]);
        }
      }
      return result;
    };
  }

  /// The `search_read` calls Community makes, against the same database.
  Future<dynamic> Function(Map<String, dynamic>) searchRead(
    Map<String, List<Map<String, dynamic>>> db,
  ) {
    return (payload) async {
      final model = payload['model'] as String;
      final domain = ((payload['args'] as List).first as List).cast<dynamic>();
      final kwargs = payload['kwargs'] as Map;
      final fields = (kwargs['fields'] as List).cast<String>();
      final rows = search(db, model, domain, limit: kwargs['limit'] as int?);
      return [
        for (final row in rows)
          {
            for (final field in fields)
              if (row.containsKey(field))
                field: many2one.contains(field) && row[field] is int
                    ? [row[field], 'name']
                    : row[field],
            'id': row['id'],
          },
      ];
    };
  }

  // ------------------------------------------------------------------ tests

  tearDown(() {
    BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
    BarcodeScanResolver.callRpc = OdooSessionManager.safeCallRPC;
    BarcodeScanResolver.retryDelay = const Duration(milliseconds: 250);
  });

  for (final major in [16, 17, 18, 19, 20]) {
    for (final enterprise in [true, false]) {
      final edition = enterprise ? 'Enterprise' : 'Community';

      group('Odoo $major $edition', () {
        late OdooCompat compat;
        late BarcodeNomenclature nomenclature;

        setUp(() {
          final db = database(major);
          compat = OdooCompat(major, hasStockBarcode: enterprise);
          nomenclature = gs1Nomenclature();
          BarcodeScanResolver.retryDelay = Duration.zero;
          BarcodeScanResolver.callRpc = controller(major, db);
          BarcodeScanResolver.callKw = searchRead(db);
        });

        Future<ResolvedScan> scan(String label) => BarcodeScanResolver.resolve(
          label,
          compat: compat,
          nomenclature: nomenclature,
        );

        test('a GTIN alone finds the product', () async {
          final result = await scan('01$gtinPlain');

          expect(result.product!['id'], 2);
          expect(result.hasMatch, isTrue);
        });

        test('a GTIN-14 finds a product stored as EAN-13', () async {
          final result = await scan('01$gtinLot');

          expect(result.product!['id'], 1);
        });

        test('a GTIN with a new lot names the lot to create', () async {
          final result = await scan('01${gtinLot}10NEWLOT');

          expect(result.product!['id'], 1);
          expect(result.lot, isNull);
          expect(result.lotName, 'NEWLOT');
          expect(result.isComposite, isTrue);
        });

        test('a lot is the one of the label\'s own product', () async {
          // Lot ABC123 exists for product 1 and for product 2.
          final result = await scan('01${gtinLot}10ABC123');

          expect(result.product!['id'], 1);
          expect(result.lot!['id'], 10);
        });

        test(
          'the same lot name is the other product\'s lot on its label',
          () async {
            final result = await scan('01${gtinPlain}10ABC123');

            expect(result.product!['id'], 2);
            // 2 is untracked on 16 to 19, tracked by quantity (false) on 20, so
            // the lot is noise — and is dropped, as Odoo's client does.
            expect(result.lot, isNull);
            expect(result.lotName, isNull);
          },
        );

        test('a lot, an expiry and a separator are all read', () async {
          final result = await scan('01${gtinLot}10ABC123${fnc1}17301231');

          expect(result.product!['id'], 1);
          expect(result.lot!['id'], 10);
          expect(result.expirationDate, DateTime(2030, 12, 31));
        });

        test('the separator may be # or a plain GS', () async {
          final hash = await scan('01${gtinLot}10ABC123#17301231');

          expect(hash.lot!['id'], 10);
          expect(hash.expirationDate, DateTime(2030, 12, 31));
        });

        test('a count of items gives the quantity', () async {
          final result = await scan('01${gtinLot}3712');

          expect(result.product!['id'], 1);
          expect(result.quantity, 12);
        });

        test(
          'a label that states a volume: the GTIN and 10 cubic feet',
          () async {
            // "(01)06016478559999(3650)000010" — the label Odoo prints for its
            // demo cabinet.
            final result = await scan('01060164785599993650000010');

            expect(result.product!['id'], 3);
            expect(result.quantity, 10);
            expect(result.quantityUomId, 7);
            expect(result.isComposite, isTrue);
          },
        );

        test(
          'a lot of digits only is the exact one, not one containing them',
          () async {
            final result = await scan('01${gtinLot}10000123');

            expect(result.lot!['id'], 12);
            expect(result.lot!['name'], '000123');
          },
        );

        test('a location label finds the location, not a look-alike', () async {
          final result = await scan('414$gln');

          expect(result.location!['id'], 4);
          expect(result.location!['parent_path'], '1/2/4/');
        });

        test('a plain EAN-13 still scans in a GS1 database', () async {
          final result = await scan('4006381333931');

          expect(result.product!['id'], 2);
        });

        test('a package label finds the package', () async {
          final result = await scan('00$sscc');

          expect(result.package!['id'], 20);
        });

        test('a label with an unknown GTIN matches nothing', () async {
          final unknown = withCheckDigit('0000000000000').padLeft(14, '0');
          final result = await scan('01$unknown');

          expect(result.product, isNull);
        });

        test('a scanner\'s symbology prefix is ignored', () async {
          final result = await scan(']C101${gtinLot}10ABC123');

          expect(result.product!['id'], 1);
          expect(result.lot!['id'], 10);
        });

        test('a label printed with its AIs in brackets is read', () async {
          final result = await scan('(01)$gtinLot(10)ABC123');

          expect(result.product!['id'], 1);
          expect(result.lot!['id'], 10);
        });

        test(
          'a label whose GTIN has a wrong check digit is not decoded',
          () async {
            // Odoo's own client refuses it too; the literal lookup then finds
            // nothing, which is what the operator should be told.
            final bad = '0950110153000${(int.parse(gtinLot[13]) + 1) % 10}';
            final result = await scan('01$bad');

            expect(result.product, isNull);
          },
        );
      });
    }
  }
}
