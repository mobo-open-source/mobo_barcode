import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/barcode_nomenclature.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';

import '../../../helpers/fake_controller.dart';
import '../../../helpers/fake_odoo.dart';
import '../../../helpers/gs1_server.dart';
import '../services/mock_count_services.dart';

/// Scans inside a batch transfer, run through the real scan code against an
/// in-memory Odoo 20.
void main() {
  for (final enterprise in [false, true]) {
    group(
      enterprise ? 'Enterprise' : 'Community',
      () => _scans(enterprise: enterprise),
    );
  }
}

void _scans({required bool enterprise}) {
  late FakeOdoo odoo;
  late CountProvider provider;

  FakeOdoo database() => FakeOdoo(
    relations: const {
      'stock.move.line.picking_id': 'stock.picking',
      'stock.move.line.move_id': 'stock.move',
      'stock.move.line.product_id': 'product.product',
      'stock.move.line.lot_id': 'stock.lot',
      'stock.move.line.location_id': 'stock.location',
      'stock.move.line.location_dest_id': 'stock.location',
      'stock.move.picking_id': 'stock.picking',
      'stock.move.product_id': 'product.product',
      'stock.move.location_id': 'stock.location',
      'stock.move.location_dest_id': 'stock.location',
      'stock.move.company_id': 'res.company',
      'stock.picking.batch_id': 'stock.picking.batch',
      'stock.lot.product_id': 'product.product',
      'product.product.uom_id': 'uom.uom',
    },
    tables: {
      'stock.picking.batch': [
        {'id': 1, 'name': 'BATCH/WH/OUT/00001', 'state': 'in_progress'},
      ],
      'stock.picking': [
        {'id': 5, 'name': 'WH/OUT/00005', 'batch_id': 1},
        {'id': 6, 'name': 'WH/OUT/00006', 'batch_id': 1},
      ],
      'stock.location': [
        {
          'id': 4,
          'name': 'Stock',
          'display_name': 'WH/Stock',
          'barcode': 'WH-STOCK',
          'parent_path': '1/4/',
          'usage': 'internal',
        },
        {
          'id': 9,
          'name': 'Customers',
          'display_name': 'Partners/Customers',
          'barcode': false,
          'parent_path': '2/9/',
          'usage': 'customer',
        },
      ],
      'res.company': [
        {'id': 1, 'name': 'YourCompany'},
      ],
      'uom.uom': [
        {'id': 1, 'name': 'Units'},
        {'id': 7, 'name': 'ft³'},
      ],
      'product.product': [
        {
          'id': 11,
          'display_name': '[FURN_0001] Two-Seat Sofa',
          'barcode': '1111',
          'default_code': 'FURN_0001',
          'code': 'FURN_0001',
          'categ_id': 1,
          'tracking': false,
          'uom_id': 1,
          'is_storable': true,
        },
        {
          // Odoo's demo "Customized Cabinet (USA)": sold by the cubic foot,
          // and its barcode is stored as the full GTIN-14.
          'id': 13,
          'display_name': '[E-COM99] Customized Cabinet (USA)',
          'barcode': '06016478559999',
          'default_code': 'E-COM99',
          'code': 'E-COM99',
          'categ_id': 1,
          'tracking': false,
          'uom_id': 7,
          'is_storable': true,
        },
        {
          'id': 12,
          'display_name': '[FURN_6741] Large Meeting Table',
          'barcode': '2222',
          'default_code': 'FURN_6741',
          'code': 'FURN_6741',
          'categ_id': 1,
          'tracking': 'lot',
          'uom_id': 1,
          'is_storable': true,
        },
      ],
      'stock.lot': [
        {'id': 30, 'name': 'LOT-A', 'ref': false, 'product_id': 12},
      ],
      'stock.move': [
        {
          'id': 9,
          'picking_id': 5,
          'product_id': 13,
          'product_uom_qty': 10,
          'location_id': 4,
          'location_dest_id': 9,
          'company_id': 1,
        },
        {
          'id': 7,
          'picking_id': 5,
          'product_id': 11,
          'product_uom_qty': 9,
          'location_id': 4,
          'location_dest_id': 9,
          'company_id': 1,
        },
        {
          'id': 8,
          'picking_id': 6,
          'product_id': 12,
          'product_uom_qty': 1,
          'location_id': 4,
          'location_dest_id': 9,
          'company_id': 1,
        },
      ],
      'stock.move.line': [
        {
          'id': 5,
          'picking_id': 5,
          'move_id': 9,
          'product_id': 13,
          'quantity': 10,
          'picked': false,
          'lot_id': false,
          'location_id': 4,
          'location_dest_id': 9,
        },
        {
          'id': 3,
          'picking_id': 5,
          'move_id': 7,
          'product_id': 11,
          'quantity': 9,
          'picked': false,
          'lot_id': false,
          'location_id': 4,
          'location_dest_id': 9,
        },
        {
          'id': 4,
          'picking_id': 6,
          'move_id': 8,
          'product_id': 12,
          'quantity': 1,
          'picked': false,
          'lot_id': false,
          'location_id': 4,
          'location_dest_id': 9,
        },
      ],
    },
  );

  setUp(() {
    odoo = database();
    provider = CountProvider(MockCountServices());
    OdooCompat.debugCurrent = OdooCompat(20, hasStockBarcode: enterprise);
    BarcodeScanResolver.callRpc = fakeBarcodeController(odoo);
    CountProvider.callKw = odoo.call;
    BarcodeScanResolver.callKw = odoo.call;
    BarcodeScanResolver.retryDelay = Duration.zero;
    BarcodeNomenclatureService.invalidate();
    BarcodeNomenclatureService.activeCompanyId = () async => null;
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    CountProvider.callKw = OdooSessionManager.callKwWithCompany;
    BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
    BarcodeScanResolver.callRpc = OdooSessionManager.safeCallRPC;
    BarcodeScanResolver.retryDelay = const Duration(milliseconds: 250);
    BarcodeNomenclatureService.invalidate();
  });

  Future<Map<String, dynamic>> scan(String barcode) => provider.scanBarcode(
    barcode: barcode,
    pickingId: 1,
    companyId: 1,
    isBatch: true,
  );

  Map<String, dynamic> product(int id) =>
      odoo.tables['product.product']!.firstWhere((row) => row['id'] == id);

  Map<String, dynamic> line(int id) =>
      odoo.tables['stock.move.line']!.firstWhere((row) => row['id'] == id);

  test('a product barcode counts one more on its line', () async {
    final result = await scan('1111');

    expect(
      result['message'],
      isNot(contains('Scan failed')),
      reason: '$result',
    );
    expect(result['success'], isTrue, reason: '$result');
    expect(line(3)['quantity'], 1);
    expect(line(3)['picked'], true);
  });

  test('a second scan counts another', () async {
    await scan('1111');
    final result = await scan('1111');

    expect(result['success'], isTrue, reason: '$result');
    expect(line(3)['quantity'], 2);
  });

  test('a lot-tracked product barcode waits for its lot', () async {
    final result = await scan('2222');

    expect(
      result['message'],
      isNot(contains('Scan failed')),
      reason: '$result',
    );
    expect(result['success'], isTrue, reason: '$result');
  });

  test('an existing lot barcode is applied to its product', () async {
    final result = await scan('LOT-A');

    expect(
      result['message'],
      isNot(contains('Scan failed')),
      reason: '$result',
    );
    expect(result['success'], isTrue, reason: '$result');
    expect(line(4)['lot_id'], 30);
  });

  test('an unknown barcode is reported, not crashed on', () async {
    final result = await scan('NOPE');

    expect(
      result['message'],
      isNot(contains('Scan failed')),
      reason: '$result',
    );
    expect(result['success'], isFalse);
  });

  test('a location barcode is accepted as the source on a delivery', () async {
    odoo.tables['stock.picking.batch']![0]['picking_type_id'] = 1;
    final result = await scan('WH-STOCK');

    expect(
      result['message'],
      isNot(contains('Scan failed')),
      reason: '$result',
    );
  });

  group('GS1 labels', () {
    final gtinSofa = '04006381333931'; // product 11, EAN 4006381333931
    final gtinTable = '09501101530003'; // product 12, EAN 9501101530003
    final gln = withCheckDigit('061414112345');

    setUp(() {
      product(11)['barcode'] = '4006381333931';
      product(12)['barcode'] = '9501101530003';
      odoo.tables['stock.location']![0]['barcode'] = gln;
      BarcodeNomenclatureService.activeCompanyId = () async => 1;
      BarcodeNomenclatureService.callKw = (payload) async =>
          gs1NomenclatureServer(payload);
      BarcodeScanResolver.callRpc = fakeBarcodeController(odoo, gs1: true);
    });

    tearDown(() {
      BarcodeNomenclatureService.callKw = OdooSessionManager.callKwWithCompany;
    });

    test('a GTIN alone counts the product', () async {
      final result = await scan('01$gtinSofa');

      expect(
        result['message'],
        isNot(contains('Scan failed')),
        reason: '$result',
      );
      expect(result['success'], isTrue, reason: '$result');
      expect(line(3)['quantity'], 1);
    });

    test('a GTIN with an expiry counts the product', () async {
      final result = await scan('01${gtinSofa}17301231');

      expect(
        result['message'],
        isNot(contains('Scan failed')),
        reason: '$result',
      );
      expect(result['success'], isTrue, reason: '$result');
    });

    test('a GTIN with a count adds that many', () async {
      final result = await scan('01${gtinSofa}376');

      expect(
        result['message'],
        isNot(contains('Scan failed')),
        reason: '$result',
      );
      expect(result['success'], isTrue, reason: '$result');
      expect(line(3)['quantity'], 6);
    });

    test('a GTIN with an existing lot attaches it', () async {
      final result = await scan('01${gtinTable}10LOT-A');

      expect(
        result['message'],
        isNot(contains('Scan failed')),
        reason: '$result',
      );
      expect(result['success'], isTrue, reason: '$result');
      expect(line(4)['lot_id'], 30);
    });

    test('a GTIN with a new lot creates it', () async {
      final result = await scan('01${gtinTable}10NEWLOT');

      expect(
        result['message'],
        isNot(contains('Scan failed')),
        reason: '$result',
      );
      expect(result['success'], isTrue, reason: '$result');
    });

    test('the cabinet label: its GTIN and 10 cubic feet', () async {
      // "(01)06016478559999(3650)000010", as the camera reports it.
      final result = await scan('01060164785599993650000010');

      expect(
        result['message'],
        isNot(contains('Scan failed')),
        reason: '$result',
      );
      expect(result['success'], isTrue, reason: '$result');
      expect(line(5)['quantity'], 10);
      expect(line(5)['picked'], true);
    });

    test('the same label printed with its AIs in brackets', () async {
      final result = await scan('(01)06016478559999(3650)000010');

      expect(result['success'], isTrue, reason: '$result');
      expect(line(5)['quantity'], 10);
    });

    test('a location label is accepted', () async {
      final result = await scan('414$gln');

      expect(
        result['message'],
        isNot(contains('Scan failed')),
        reason: '$result',
      );
    });
  });
}
