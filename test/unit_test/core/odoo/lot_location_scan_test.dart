import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';

/// Lots (batches) and locations are the two kinds of record a barcode names
/// without being a product, and the two ways a scan of them went wrong:
///
///  * a digits-only GS1 scan is searched with `ilike`, so it also returned
///    records whose barcode merely *contained* the digits;
///  * the product rows the controller sends back next to a matched lot were
///    mistaken for a product scan, which threw the lot away when two products
///    shared a lot name.
///
/// Odoo 20's client avoids both by keying its barcode cache on each record's
/// exact barcode (`lazy_barcode_cache.js`).
void main() {
  const odoo20 = OdooCompat(20);
  const odoo18 = OdooCompat(18);

  Map<String, dynamic> row(
    Object id,
    String field,
    Object? value, [
    Map<String, dynamic> more = const {},
  ]) => {'id': id, field: value, ...more};

  group('BarcodeScanResolver.narrowToScannedBarcode', () {
    test('drops a location whose barcode only contains the scanned digits', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'stock.location': [
            row(1, 'barcode', 'WH-12-A'),
            row(2, 'barcode', '12'),
            row(3, 'barcode', '120'),
          ],
        },
        // A GS1 GLN is 13 digits; the stored barcode is the short form.
        barcode: '0000000000012',
        compat: odoo20,
      );

      expect(narrowed['stock.location']!.map((r) => r['id']), [2]);
    });

    test('keeps a product stored as EAN-13 for a GTIN-14 scan', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'product.product': [
            row(1, 'barcode', '4006381333931'),
            row(2, 'barcode', '14006381333931'),
          ],
        },
        barcode: '04006381333931',
        compat: odoo20,
      );

      expect(narrowed['product.product']!.map((r) => r['id']), [1]);
    });

    test('matches a lot by its exact name only', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'stock.lot': [
            row(1, 'name', '2024000123', {'product_id': 7}),
            row(2, 'name', '000123', {'product_id': 7}),
            // Lots have no zero-padded form, so 123 is a different lot.
            row(3, 'name', '123', {'product_id': 7}),
          ],
        },
        barcode: '000123',
        compat: odoo20,
      );

      expect(narrowed['stock.lot']!.map((r) => r['id']), [2]);
    });

    test('a barcode with letters was matched exactly and passes through', () {
      final records = {
        'stock.lot': [
          row(1, 'name', 'LOT-A1', {'product_id': 7}),
        ],
      };

      expect(
        identical(
          BarcodeScanResolver.narrowToScannedBarcode(
            records,
            barcode: 'LOT-A1',
            compat: odoo20,
          ),
          records,
        ),
        isTrue,
      );
    });

    test('keeps the product a matched lot points to, and no other', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'stock.lot': [
            row(1, 'name', '123456', {'product_id': 7}),
          ],
          'product.product': [
            row(7, 'barcode', '5449000000996'),
            row(8, 'barcode', '9999123456999'),
          ],
        },
        barcode: '123456',
        compat: odoo20,
      );

      expect(narrowed['product.product']!.map((r) => r['id']), [7]);
    });

    test('puts a product that is itself named first', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'stock.lot': [
            row(1, 'name', '4006381333931', {'product_id': 7}),
          ],
          'product.product': [
            row(7, 'barcode', '5449000000996'),
            row(8, 'barcode', '4006381333931'),
          ],
        },
        barcode: '4006381333931',
        compat: odoo20,
      );

      expect(narrowed['product.product']!.map((r) => r['id']), [8, 7]);
    });

    test('a record with no barcode field cannot be judged and is kept', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'stock.location': [
            {'id': 1},
          ],
        },
        barcode: '0000000000012',
        compat: odoo20,
      );

      expect(narrowed['stock.location'], hasLength(1));
    });

    test('a record with an empty barcode (false) is not a match', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'stock.location': [row(1, 'barcode', false)],
        },
        barcode: '0000000000012',
        compat: odoo20,
      );

      expect(narrowed.containsKey('stock.location'), isFalse);
    });

    test('models that are not looked up by barcode are left alone', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'uom.uom': [
            {'id': 1, 'name': 'Units'},
          ],
          'stock.location': [row(2, 'barcode', 'X')],
        },
        barcode: '0000000000012',
        compat: odoo20,
      );

      expect(narrowed['uom.uom'], hasLength(1));
      expect(narrowed.containsKey('stock.location'), isFalse);
    });

    test('Odoo 19 and later pad packagings (product.uom) to 14 digits', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'product.uom': [
            row(1, 'barcode', '12345678905', {'product_id': 7}),
            row(2, 'barcode', '112345678905', {'product_id': 7}),
          ],
        },
        barcode: '00012345678905',
        compat: odoo20,
      );

      expect(narrowed['product.uom']!.map((r) => r['id']), [1]);
    });

    test('Odoo 18 names that model product.packaging', () {
      final narrowed = BarcodeScanResolver.narrowToScannedBarcode(
        {
          'product.packaging': [
            row(1, 'barcode', '12345678905', {'product_id': 7}),
          ],
          'product.product': [row(7, 'barcode', '4006381333931')],
        },
        barcode: '00012345678905',
        compat: odoo18,
      );

      expect(narrowed['product.packaging'], hasLength(1));
      // The packaging's product comes along.
      expect(narrowed['product.product']!.map((r) => r['id']), [7]);
    });
  });

  group('BarcodeScanResolver.resolveClassic', () {
    late List<Map<String, dynamic>> calls;
    late Object? Function(Map<String, dynamic> payload) respond;

    setUp(() {
      calls = [];
      respond = (_) => <dynamic>[];
      BarcodeScanResolver.retryDelay = Duration.zero;
      BarcodeScanResolver.callKw = (payload) async {
        calls.add(payload);
        final answer = respond(payload);
        if (answer is Exception) throw answer;
        return answer;
      };
    });

    tearDown(() {
      BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
      BarcodeScanResolver.callRpc = OdooSessionManager.safeCallRPC;
      BarcodeScanResolver.retryDelay = const Duration(milliseconds: 250);
    });

    test(
      'two products sharing a lot name leave the lot a lot, not a product',
      () async {
        // Odoo 20 Enterprise: the controller answers with both lots and with
        // both lots' products, none of which carries the scanned barcode.
        BarcodeScanResolver.callRpc = (_, _, _) async => {
          'stock.lot': [
            {'id': 1, 'name': 'LOT-1', 'ref': false, 'product_id': 10},
            {'id': 2, 'name': 'LOT-1', 'ref': false, 'product_id': 20},
          ],
          'product.product': [
            {'id': 10, 'barcode': '111', 'tracking': 'lot', 'uom_id': 1},
            {'id': 20, 'barcode': '222', 'tracking': 'lot', 'uom_id': 1},
          ],
        };

        final scan = await BarcodeScanResolver.resolveClassic(
          'LOT-1',
          compat: odoo20,
        );

        expect(
          scan.product,
          isNull,
          reason: 'neither product is named by the scanned barcode',
        );
        expect(scan.lot!['id'], 1);
        // Every candidate stays available for the caller to choose from.
        expect(scan.records['stock.lot']!.map((r) => r['id']), [1, 2]);
      },
    );

    test('a lot-only scan on Community also has no product', () async {
      respond = (payload) => payload['model'] == 'stock.lot'
          ? [
              {
                'id': 1,
                'name': 'LOT-1',
                'product_id': [10, 'A'],
              },
              {
                'id': 2,
                'name': 'LOT-1',
                'product_id': [20, 'B'],
              },
            ]
          : <dynamic>[];

      final scan = await BarcodeScanResolver.resolveClassic(
        'LOT-1',
        compat: const OdooCompat(20, hasStockBarcode: false),
      );

      expect(scan.product, isNull);
      expect(scan.records['stock.lot'], hasLength(2));
    });

    test(
      'a barcode that is a product keeps that product, and only its lot',
      () async {
        BarcodeScanResolver.callRpc = (_, _, _) async => {
          'product.product': [
            {'id': 10, 'barcode': 'SHARED', 'tracking': 'none', 'uom_id': 1},
          ],
          'stock.lot': [
            // Same text, but a lot of some other product.
            {'id': 5, 'name': 'SHARED', 'product_id': 99},
          ],
        };

        final scan = await BarcodeScanResolver.resolveClassic(
          'SHARED',
          compat: odoo20,
        );

        expect(scan.product!['id'], 10);
        expect(scan.lot, isNull);
      },
    );

    test('a lot of the scanned product is kept alongside it', () async {
      BarcodeScanResolver.callRpc = (_, _, _) async => {
        'product.product': [
          {'id': 10, 'barcode': 'SHARED', 'tracking': 'lot', 'uom_id': 1},
        ],
        'stock.lot': [
          {'id': 5, 'name': 'SHARED', 'product_id': 99},
          {'id': 6, 'name': 'SHARED', 'product_id': 10},
        ],
      };

      final scan = await BarcodeScanResolver.resolveClassic(
        'SHARED',
        compat: odoo20,
      );

      expect(scan.product!['id'], 10);
      expect(scan.lot!['id'], 6);
    });

    test('a location scan resolves to the location alone', () async {
      BarcodeScanResolver.callRpc = (_, _, _) async => {
        'stock.location': [
          {
            'id': 4,
            'barcode': 'WH-BIN-1',
            'display_name': 'WH/Stock/Bin 1',
            'name': 'Bin 1',
            'parent_path': '1/2/4/',
            'usage': 'internal',
          },
        ],
      };

      final scan = await BarcodeScanResolver.resolveClassic(
        'WH-BIN-1',
        compat: odoo20,
      );

      expect(scan.location!['id'], 4);
      expect(scan.location!['parent_path'], '1/2/4/');
      expect(scan.product, isNull);
      expect(scan.lot, isNull);
    });

    test(
      'a digits-only GS1 location scan ignores the ones that only contain it',
      () async {
        BarcodeScanResolver.callRpc = (_, _, _) async => {
          'stock.location': [
            {'id': 1, 'barcode': 'WH-12-A'},
            {'id': 2, 'barcode': '12'},
          ],
        };

        final scan = await BarcodeScanResolver.resolveClassic(
          '0000000000012',
          compat: odoo20,
          isGs1: true,
        );

        expect(scan.location!['id'], 2);
      },
    );
  });

  group('lookup retry', () {
    late int attempts;

    setUp(() {
      attempts = 0;
      BarcodeScanResolver.retryDelay = Duration.zero;
    });

    tearDown(() {
      BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
      BarcodeScanResolver.callRpc = OdooSessionManager.safeCallRPC;
      BarcodeScanResolver.retryDelay = const Duration(milliseconds: 250);
    });

    Future<Map<String, List<Map<String, dynamic>>>> communityLookup() =>
        BarcodeScanResolver.fetchFromModels(
          'WH-BIN-1',
          modelName: 'stock.location',
          compat: const OdooCompat(20, hasStockBarcode: false),
          isGs1: false,
        );

    test(
      'a dropped connection is retried once and the scan still resolves',
      () async {
        BarcodeScanResolver.callKw = (payload) async {
          attempts++;
          if (attempts == 1) throw NoInternetException('offline');
          return [
            {'id': 4, 'barcode': 'WH-BIN-1'},
          ];
        };

        final records = await communityLookup();

        expect(attempts, 2);
        expect(records['stock.location']!.single['id'], 4);
      },
    );

    test('an unreachable server is retried too', () async {
      BarcodeScanResolver.callKw = (payload) async {
        attempts++;
        if (attempts == 1) throw ServerUnreachableException('timeout');
        return [
          {'id': 4, 'barcode': 'WH-BIN-1'},
        ];
      };

      expect((await communityLookup())['stock.location'], hasLength(1));
      expect(attempts, 2);
    });

    test('only one retry is made, and then it is no answer, not "no match"',
        () async {
      BarcodeScanResolver.callKw = (payload) async {
        attempts++;
        throw NoInternetException('offline');
      };

      await expectLater(communityLookup(), throwsException);
      expect(attempts, 2);
    });

    test('an answer from the server is final and not asked twice', () async {
      BarcodeScanResolver.callKw = (payload) async {
        attempts++;
        throw Exception('AccessError');
      };

      final records = await communityLookup();

      expect(attempts, 1);
      expect(records, isEmpty);
    });

    test('the Enterprise controller call is retried the same way', () async {
      BarcodeScanResolver.callRpc = (path, method, args) async {
        attempts++;
        if (attempts == 1) throw NoInternetException('offline');
        return {
          'stock.location': [
            {'id': 4, 'barcode': 'WH-BIN-1'},
          ],
        };
      };

      final scan = await BarcodeScanResolver.resolveClassic(
        'WH-BIN-1',
        compat: odoo20,
      );

      expect(attempts, 2);
      expect(scan.location!['id'], 4);
    });
  });
}
