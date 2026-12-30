import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/barcode_nomenclature.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/fake_controller.dart';
import '../../../helpers/fake_odoo.dart';
import '../services/mock_count_services.dart';

/// Which line of a transfer a scan ends up on, against an in-memory Odoo 20.
///
/// Every case here used to write to the wrong line, or to refuse a scan that is
/// right, without the operator being able to see it.
void main() {
  late FakeOdoo odoo;
  late CountProvider provider;
  late MockCountServices service;

  const sofa = 11;
  const table = 12;
  const phone = 13;

  Map<String, dynamic> product(int id, String barcode, Object tracking) => {
    'id': id,
    'display_name': 'Product $id',
    'barcode': barcode,
    'default_code': false,
    'code': false,
    'categ_id': 1,
    'tracking': tracking,
    'uom_id': 1,
    'is_storable': true,
  };

  Map<String, dynamic> move(int id, int product, double demand) => {
    'id': id,
    'picking_id': 5,
    'product_id': product,
    'product_uom_qty': demand,
    'state': 'assigned',
    'location_id': 4,
    'location_dest_id': 9,
    'company_id': 1,
  };

  Map<String, dynamic> line(
    int id, {
    required int move,
    required int product,
    required double quantity,
    bool picked = false,
    Object lot = false,
    Object lotName = false,
    Object package = false,
    int location = 4,
  }) => {
    'id': id,
    'picking_id': 5,
    'move_id': move,
    'product_id': product,
    'quantity': quantity,
    'picked': picked,
    'lot_id': lot,
    'lot_name': lotName,
    'package_id': package,
    'result_package_id': false,
    'location_id': location,
    'location_dest_id': 9,
  };

  /// Opens transfer 5 with [moves] and [lines].
  Future<void> open({
    required List<Map<String, dynamic>> moves,
    required List<Map<String, dynamic>> lines,
    List<Map<String, dynamic>> lots = const [],
  }) async {
    odoo = FakeOdoo(
      relations: const {
        'stock.move.line.picking_id': 'stock.picking',
        'stock.move.line.move_id': 'stock.move',
        'stock.move.line.product_id': 'product.product',
        'stock.move.line.lot_id': 'stock.lot',
        'stock.move.line.location_id': 'stock.location',
        'stock.move.picking_id': 'stock.picking',
        'stock.move.product_id': 'product.product',
        'stock.move.location_id': 'stock.location',
        'stock.move.location_dest_id': 'stock.location',
        'stock.move.company_id': 'res.company',
        'stock.lot.product_id': 'product.product',
        'product.product.uom_id': 'uom.uom',
      },
      tables: {
        'stock.picking': [
          {
            'id': 5,
            'name': 'WH/OUT/00005',
            'use_create_lots': true,
            'use_existing_lots': true,
          },
        ],
        'res.company': [
          {'id': 1, 'name': 'YourCompany'},
        ],
        'uom.uom': [
          {'id': 1, 'name': 'Units', 'factor': 1.0},
          {'id': 2, 'name': 'Pack of 12', 'factor': 12.0},
        ],
        'stock.location': [
          {'id': 4, 'display_name': 'WH/Stock', 'barcode': 'WH-STOCK'},
          {'id': 9, 'display_name': 'Customers', 'barcode': false},
        ],
        'product.product': [
          product(sofa, '1111', false),
          product(table, '2222', 'lot'),
          product(phone, '3333', 'serial'),
        ],
        'product.uom': [
          {'id': 70, 'barcode': 'BOX-12', 'product_id': sofa, 'uom_id': 2},
        ],
        'stock.lot': [...lots],
        'stock.package': [
          {
            'id': 60,
            'name': 'PACK-1',
            'location_id': 4,
            'package_type_id': false,
          },
        ],
        'stock.quant': [
          {
            'id': 80,
            'product_id': sofa,
            'package_id': 60,
            'lot_id': false,
            'quantity': 10.0,
            'location_id': 4,
          },
        ],
        'stock.move': moves,
        'stock.move.line': lines,
      },
    );
    CountProvider.callKw = odoo.call;
    BarcodeScanResolver.callKw = odoo.call;
    BarcodeScanResolver.callRpc = fakeBarcodeController(odoo);
    when(
      () => service.fetchPickingMoveLines(pickingId: 5, isBatch: false),
    ).thenAnswer((_) => _rows(odoo));
    await provider.fetchPickingItems(pickingId: 5, newVisit: true);
  }

  setUp(() {
    service = MockCountServices();
    provider = CountProvider(service);
    OdooCompat.debugCurrent = const OdooCompat(20, hasStockBarcode: true);
    BarcodeScanResolver.retryDelay = Duration.zero;
    BarcodeNomenclatureService.invalidate();
    BarcodeNomenclatureService.activeCompanyId = () async => null;
    when(() => service.isPackingEnabled()).thenAnswer((_) async => true);
    when(() => service.fetchPickingDetails(pickingId: 5)).thenAnswer(
      (_) async => {
        'state': 'assigned',
        'location_id': [4, 'WH/Stock'],
        'location_dest_id': [9, 'Customers'],
      },
    );
    when(
      () => service.fetchMovesWithoutLines(pickingId: 5, isBatch: false),
    ).thenAnswer((_) async => []);
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    CountProvider.callKw = OdooSessionManager.callKwWithCompany;
    BarcodeScanResolver.callKw = OdooSessionManager.callKwWithCompany;
    BarcodeScanResolver.callRpc = OdooSessionManager.safeCallRPC;
    BarcodeScanResolver.retryDelay = const Duration(milliseconds: 250);
    BarcodeNomenclatureService.invalidate();
  });

  /// A scan as the screen does it: applied, then the transfer read again.
  Future<Map<String, dynamic>> scan(String barcode) async {
    final result = await provider.scanBarcode(
      barcode: barcode,
      pickingId: 5,
      companyId: 1,
    );
    await provider.fetchPickingItems(pickingId: 5, silent: true);
    return result;
  }

  Map<String, dynamic> row(int id) =>
      odoo.tables['stock.move.line']!.firstWhere((r) => r['id'] == id);

  test('a full line makes way for the next one of the same product', () async {
    await open(
      moves: [move(1, sofa, 3)],
      lines: [
        line(1, move: 1, product: sofa, quantity: 1),
        line(2, move: 1, product: sofa, quantity: 2, location: 9),
      ],
    );

    for (var i = 0; i < 3; i++) {
      expect((await scan('1111'))['success'], isTrue);
    }

    expect(row(1)['quantity'], 1);
    expect(row(2)['quantity'], 2);
    expect(row(2)['picked'], isTrue);
  });

  test('a second demand for the product is filled after the first', () async {
    await open(
      moves: [move(1, sofa, 1), move(2, sofa, 1)],
      lines: [
        line(1, move: 1, product: sofa, quantity: 1),
        line(2, move: 2, product: sofa, quantity: 1),
      ],
    );

    await scan('1111');
    await scan('1111');

    expect([row(1)['quantity'], row(2)['quantity']], [1, 1]);
    expect(provider.allItemsFulfilled, isTrue);
  });

  test('a lot typed in ahead is not overwritten by another lot', () async {
    await open(
      moves: [move(1, table, 4)],
      lines: [
        line(1, move: 1, product: table, quantity: 2, lotName: 'LOT-TYPED'),
      ],
      lots: [
        {'id': 30, 'name': 'LOT-A', 'product_id': table},
      ],
    );

    final result = await scan('LOT-A');

    expect(result['success'], isTrue, reason: '$result');
    expect(row(1)['lot_name'], 'LOT-TYPED');
    expect(row(1)['lot_id'], false);
    final added = odoo.tables['stock.move.line']!.last;
    expect(added['lot_id'], 30);
    expect(added['move_id'], 1);
  });

  test('scanning a lot typed in ahead counts on its own line', () async {
    await open(
      moves: [move(1, table, 2)],
      lines: [
        line(1, move: 1, product: table, quantity: 2, lotName: 'LOT-A'),
      ],
      lots: [
        {'id': 30, 'name': 'LOT-A', 'product_id': table},
      ],
    );

    await scan('LOT-A');

    expect(odoo.tables['stock.move.line'], hasLength(1));
    expect(row(1)['quantity'], 1);
    expect(row(1)['lot_id'], 30);
  });

  test('a quantity typed before the lot is scanned is kept', () async {
    await open(
      moves: [move(1, table, 10)],
      lines: [
        line(1, move: 1, product: table, quantity: 10, picked: true),
      ],
      lots: [
        {'id': 30, 'name': 'LOT-A', 'product_id': table},
      ],
    );

    await scan('LOT-A');

    expect(row(1)['quantity'], 10);
    expect(row(1)['lot_id'], 30);
  });

  test('a serial reserved for the delivery is accepted, once', () async {
    await open(
      moves: [move(1, phone, 2)],
      lines: [
        line(1, move: 1, product: phone, quantity: 1, lot: 40),
        line(2, move: 1, product: phone, quantity: 1, lot: 41),
      ],
      lots: [
        {'id': 40, 'name': 'SN-1', 'product_id': phone},
        {'id': 41, 'name': 'SN-2', 'product_id': phone},
      ],
    );

    final first = await scan('SN-2');
    final again = await scan('SN-2');

    expect(first['success'], isTrue, reason: '$first');
    expect(row(2)['picked'], isTrue);
    expect(row(1)['picked'], isFalse);
    expect(again['success'], isFalse);
    expect(again['message'], 'Serial already scanned');
    expect(odoo.tables['stock.move.line'], hasLength(2));
  });

  test('the barcode of a box counts what the box holds', () async {
    await open(
      moves: [move(1, sofa, 24)],
      lines: [line(1, move: 1, product: sofa, quantity: 24)],
    );

    final result = await scan('BOX-12');

    expect(result['success'], isTrue, reason: '$result');
    expect(row(1)['quantity'], 12);
    await scan('BOX-12');
    expect(row(1)['quantity'], 24);
  });

  test('a package reserved for the transfer is accepted, once', () async {
    await open(
      moves: [move(1, sofa, 10)],
      lines: [line(1, move: 1, product: sofa, quantity: 10, package: 60)],
    );

    final first = await scan('PACK-1');
    final again = await scan('PACK-1');

    expect(first['success'], isTrue, reason: '$first');
    expect(row(1)['picked'], isTrue);
    expect(row(1)['quantity'], 10);
    expect(again['success'], isFalse);
    expect(again['reason'], 'package_already_scanned');
  });

  test('a barcode that could not be looked up is not made a lot', () async {
    await open(
      moves: [move(1, table, 2)],
      lines: [line(1, move: 1, product: table, quantity: 2)],
    );
    BarcodeScanResolver.callRpc = (_, _, _) async =>
        throw const SocketException('connection reset');

    final result = await scan('LOT-A');

    expect(result['success'], isFalse);
    expect(result['reason'], 'lookup_failed');
    expect(odoo.tables['stock.lot'], isEmpty);
    expect(row(1)['lot_id'], false);
  });

  test('a barcode nothing answers to becomes a new lot', () async {
    await open(
      moves: [move(1, table, 2)],
      lines: [line(1, move: 1, product: table, quantity: 2)],
    );

    final result = await scan('NEW-LOT');

    expect(result['success'], isTrue, reason: '$result');
    expect(odoo.tables['stock.lot']!.single['name'], 'NEW-LOT');
  });
}

/// The transfer's lines as the service reads them: every relation as
/// `[id, name]`.
Future<List<Map<String, dynamic>>> _rows(FakeOdoo odoo) async => [
  for (final line in odoo.tables['stock.move.line']!)
    {
      ...line,
      'move_id': [line['move_id'], 'Move'],
      'picking_id': [5, 'WH/OUT/00005'],
      'product_id': [line['product_id'], 'Product'],
      'location_id': [line['location_id'], 'WH/Stock'],
      'lot_id': line['lot_id'] is int ? [line['lot_id'], 'Lot'] : false,
      'tracking': odoo.tables['product.product']!.firstWhere(
        (p) => p['id'] == line['product_id'],
      )['tracking'],
    },
];
