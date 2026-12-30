import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/shared/widgets/forms/quantity_field.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_access.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/operations/pages/scrap_page.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:mobo_barcode/features/operations/widgets/scrap/scrap_form_parts.dart';
import 'package:mobo_barcode/shared/widgets/forms/form_parts.dart';
import 'package:mobo_barcode/shared/widgets/forms/app_search_field.dart';
import 'package:mobo_barcode/shared/widgets/navigation/app_back_button.dart';
import 'package:shimmer/shimmer.dart';

/// The Scrap screen on Odoo 16 to 20, against a small fake server that answers the
/// way each release's `stock.scrap` / `stock.move` does (read out of their
/// sources). Everything the operator sees and sends is checked per release.
class _Server {
  _Server(this.version);

  final int version;

  // What the server holds.
  String orderState = 'progress';
  int pendingRaw = 1;
  bool multiLocations = true;
  bool lotAccess = true;
  bool uomAccess = true;

  /// Set to make validation answer with Odoo's Insufficient Quantity wizard.
  bool insufficient = false;

  /// Set to make the server refuse the scrap.
  String? refuse;

  /// Holds every answer while set.
  Completer<void>? gate;

  final calls = <Map<String, dynamic>>[];

  final products = <Map<String, dynamic>>[
    {'id': 3, 'name': 'Bolt', 'display_name': '[BOLT] Bolt', 'tracking': 'none', 'uom_id': [1, 'Units'], 'default_code': 'BOLT', 'barcode': '111'},
    {'id': 4, 'name': 'Paint', 'display_name': '[PNT] Paint', 'tracking': 'lot', 'uom_id': [2, 'kg'], 'default_code': 'PNT', 'barcode': '222'},
    {'id': 5, 'name': 'Gear', 'display_name': '[GEAR] Gear', 'tracking': 'serial', 'uom_id': [1, 'Units'], 'default_code': 'GEAR', 'barcode': '333'},
    {'id': 9, 'name': 'Other', 'display_name': '[OTH] Other', 'tracking': 'none', 'uom_id': [1, 'Units'], 'default_code': 'OTH', 'barcode': '999'},
  ];

  final lots = <Map<String, dynamic>>[
    {'id': 41, 'name': 'LOT-A', 'product_id': [4, 'Paint']},
    {'id': 51, 'name': 'SN-1', 'product_id': [5, 'Gear']},
    {'id': 52, 'name': 'SN-2', 'product_id': [5, 'Gear']},
    {'id': 53, 'name': 'SN-3', 'product_id': [5, 'Gear']},
  ];

  String method(Map<String, dynamic> c) => '${c['model']}.${c['method']}';

  Iterable<Map<String, dynamic>> callsTo(String name) =>
      calls.where((c) => method(c) == name);

  Map<String, dynamic> get lastScrapValues {
    final c = calls.lastWhere(
      (c) => method(c) == (version >= 20 ? 'stock.move.create' : 'stock.scrap.create'),
    );
    return Map<String, dynamic>.from(((c['args'] as List).first) as Map);
  }

  Future<Object?> handle(Map<String, dynamic> c) async {
    calls.add(c);
    final held = gate;
    if (held != null) await held.future;
    final args = (c['args'] as List?) ?? const [];
    switch (method(c)) {
      case 'mrp.production.read':
        return [
          {
            'id': 5,
            'location_src_id': [8, 'WH/Stock'],
            'location_dest_id': [9, 'WH/Finished'],
            'company_id': [1, 'My Company'],
            'state': orderState,
          },
        ];
      case 'stock.move.search_count':
        return pendingRaw;
      case 'stock.location.search_read':
        final domain = args.first as List;
        final text = domain.toString();
        var query = '';
        for (final leaf in domain) {
          if (leaf is List && leaf.length == 3 && leaf[0] == 'complete_name') {
            query = '${leaf[2]}'.toLowerCase();
          }
        }
        final rows = text.contains('scrap_location') || text.contains('inventory')
            ? [
                {'id': 14, 'name': 'Scrap', 'complete_name': 'Virtual/Scrap'},
                {'id': 15, 'name': 'Damaged', 'complete_name': 'Virtual/Damaged'},
              ]
            : [
                {'id': 8, 'name': 'Stock', 'complete_name': 'WH/Stock'},
                {'id': 9, 'name': 'Finished', 'complete_name': 'WH/Finished'},
              ];
        return rows
            .where((r) => '${r['complete_name']}'.toLowerCase().contains(query))
            .toList();
      case 'res.company.read':
        return [
          {'id': 1, 'scrap_location_id': [14, 'Virtual/Scrap']},
        ];
      case 'stock.location.read':
        return [
          {'id': 14, 'name': 'Scrap', 'complete_name': 'Virtual/Scrap'},
        ];
      case 'product.product.search_read':
        final domain = args.first as List;
        final ids = (domain.first as List)[2] as List;
        var query = '';
        for (final leaf in domain) {
          if (leaf is List && leaf.length == 3 && leaf[0] == 'name') {
            query = '${leaf[2]}'.toLowerCase();
          }
        }
        return products
            .where((p) => ids.contains(p['id']))
            .where((p) => '${p['name']}'.toLowerCase().contains(query))
            .toList();
      case 'stock.lot.search_read':
        final domain = args.first as List;
        final productId = (domain.first as List)[2];
        return lots.where((l) => (l['product_id'] as List).first == productId).toList();
      case 'stock.scrap.create':
      case 'stock.move.create':
        if (refuse != null) throw Exception(refuse);
        return 31;
      case 'stock.scrap.action_validate':
      case 'stock.move.action_scrap':
        if (insufficient) {
          return {
            'res_model': 'stock.warn.insufficient.qty.scrap',
            'type': 'ir.actions.act_window',
            'context': {
              version >= 20 ? 'default_scrap_move_id' : 'default_scrap_id': 31,
              'default_quantity': 3.0,
            },
          };
        }
        return true;
      case 'stock.warn.insufficient.qty.scrap.create':
        return 77;
      case 'stock.warn.insufficient.qty.scrap.action_done':
      case 'stock.warn.insufficient.qty.scrap.action_cancel':
        return true;
    }
    return null;
  }

  Future<Object?> access(Map<String, dynamic> c) async {
    final group = (c['args'] as List).last as String;
    switch (group) {
      case 'stock.group_stock_multi_locations':
        return multiLocations;
      case 'stock.group_production_lot':
        return lotAccess;
      case 'uom.group_uom':
        return uomAccess;
    }
    return false;
  }
}

void main() {
  late _Server server;
  bool? popped;

  void install(int version) {
    server = _Server(version);
    OdooCompat.debugCurrent = OdooCompat(version);
    OperationsService.callKw = server.handle;
    OperationsService.sessionUserId = () async => 2;
    OdooAccess.callKw = server.access;
  }

  // Every test starts with a fresh server, as an Odoo 18 one unless it installs
  // another.
  setUp(() => install(18));

  tearDown(() {
    OdooCompat.debugCurrent = null;
    OperationsService.callKw = OdooSessionManager.callKwWithCompany;
    OperationsService.sessionUserId = () async {
      final session = await OdooSessionManager.getCurrentSession();
      return session?.userId;
    };
    OdooAccess.callKw = OdooSessionManager.callKwWithCompany;
  });

  Future<void> settle(WidgetTester tester, [int ms = 700]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  Future<void> open(
    WidgetTester tester, {
    int version = 18,
    Size size = const Size(400, 1000),
    bool wait = true,
  }) async {
    if (version != server.version) install(version);
    // A second screen opened in the same test starts from a clean tree, not over
    // the first one's route.
    await tester.pumpWidget(const SizedBox());
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    popped = null;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  popped = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => const ScrapPage(
                        id: 5,
                        productid: [3, 4, 5],
                        moName: 'WH/MO/00012',
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    if (wait) await settle(tester);
  }

  /// Picks [text] from the field's list.
  Future<void> choose(WidgetTester tester, String key, String text) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester, 200);
    await tester.tap(find.text(text).last);
    await settle(tester, 300);
  }

  final product = const Key('scrap-product');
  final submit = find.byKey(const Key('scrap-submit'));
  final discard = find.byKey(const Key('scrap-discard'));

  ElevatedButton submitButton(WidgetTester tester) =>
      tester.widget<ElevatedButton>(submit);

  Future<void> scrap(WidgetTester tester) async {
    await tester.tap(submit);
    await settle(tester, 1000);
  }

  /// Types a quantity into the field.
  Future<void> setQty(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('scrap-qty')), text);
    await settle(tester, 100);
  }

  double qty(WidgetTester tester) => double.parse(
    tester.widget<TextField>(find.byKey(const Key('scrap-qty'))).controller!.text,
  );

  group('loading', () {
    testWidgets('a skeleton of the form first, then the form', (tester) async {
      install(18);
      server.gate = Completer<void>();
      await open(tester, wait: false);
      await settle(tester, 200);

      expect(find.byType(Shimmer), findsOneWidget);
      expect(find.byKey(product), findsNothing);
      expect(submitButton(tester).onPressed, isNull, reason: 'nothing to scrap yet');
      expect(find.byType(AppBackButton), findsOneWidget);

      server.gate!.complete();
      await settle(tester);

      expect(find.byType(Shimmer), findsNothing);
      expect(find.byKey(product), findsOneWidget);
    });

    testWidgets('says which order the scrap is from', (tester) async {
      await open(tester);

      expect(find.byType(ScrapOrderBanner), findsOneWidget);
      expect(
        find.textContaining('WH/MO/00012', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('defaults that cannot be read leave the fields to be filled',
        (tester) async {
      install(18);
      final inner = server.handle;
      OperationsService.callKw = (c) async {
        if (server.method(c) == 'mrp.production.read') throw Exception('offline');
        return inner(c);
      };

      await open(tester, version: 18);

      expect(find.byKey(product), findsOneWidget, reason: 'still a usable form');
      expect(find.text('WH/Stock'), findsNothing);
    });
  });

  group('the blocks of the form, per release', () {
    Finder editable(String key) => find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(TextField),
    );

    testWidgets('Odoo 16: both locations, editable; no Replenish', (tester) async {
      await open(tester, version: 16);

      expect(editable('scrap-source'), findsOneWidget);
      expect(editable('scrap-destination'), findsOneWidget);
      expect(find.byKey(const Key('scrap-replenish')), findsNothing);
      expect(find.text('Scrap'), findsOneWidget, reason: 'the button');
    });

    testWidgets('Odoo 17: both locations, read-only; Confirm; no Replenish',
        (tester) async {
      await open(tester, version: 17);

      expect(find.byType(ReadOnlyField), findsNWidgets(2));
      expect(editable('scrap-source'), findsNothing);
      expect(find.byKey(const Key('scrap-replenish')), findsNothing);
      expect(find.text('Confirm'), findsOneWidget);
      expect(find.text('WH/Stock'), findsOneWidget, reason: 'the default is shown');
      expect(find.text('Virtual/Scrap'), findsOneWidget);
    });

    testWidgets('Odoo 18: only the scrap location, editable; Replenish', (tester) async {
      await open(tester, version: 18);

      expect(find.byKey(const Key('scrap-source')), findsNothing);
      expect(editable('scrap-destination'), findsOneWidget);
      expect(find.byKey(const Key('scrap-replenish')), findsOneWidget);
    });

    for (final version in [19, 20]) {
      testWidgets('Odoo $version: both locations, editable; Replenish', (tester) async {
        await open(tester, version: version);

        expect(editable('scrap-source'), findsOneWidget);
        expect(editable('scrap-destination'), findsOneWidget);
        expect(find.byKey(const Key('scrap-replenish')), findsOneWidget);
      });
    }

    testWidgets('without Storage Locations there are no location fields at all',
        (tester) async {
      install(19);
      server.multiLocations = false;

      await open(tester, version: 19);

      expect(find.byKey(const Key('scrap-source')), findsNothing);
      expect(find.byKey(const Key('scrap-destination')), findsNothing);
    });

    testWidgets('the unit is there with Units of Measure, and not without',
        (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      expect(find.byKey(const Key('scrap-qty-unit')), findsOneWidget);
      expect(find.text('Units'), findsOneWidget);

      install(18);
      server.uomAccess = false;
      await open(tester, version: 18);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      expect(find.byKey(const Key('scrap-qty-unit')), findsNothing);
    });

    testWidgets('the locations start where the release starts them', (tester) async {
      // 16 and 17 by the order's moves; 18 and later by its state — a to-close order
      // with nothing left to consume.
      install(17);
      server.orderState = 'to_close';
      server.pendingRaw = 0;
      await open(tester, version: 17);
      expect(find.text('WH/Finished'), findsOneWidget, reason: '17: nothing to consume');

      install(19);
      server.orderState = 'to_close';
      server.pendingRaw = 0;
      await open(tester, version: 19);
      expect(find.text('WH/Stock'), findsOneWidget, reason: '19: not done yet');
    });
  });

  group('choosing the product', () {
    testWidgets('only the order\'s products are offered', (tester) async {
      await open(tester);

      await tester.tap(find.byKey(product));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester, 200);

      expect(find.text('[BOLT] Bolt'), findsOneWidget);
      expect(find.text('[PNT] Paint'), findsOneWidget);
      expect(find.text('[GEAR] Gear'), findsOneWidget);
      expect(find.text('[OTH] Other'), findsNothing, reason: 'not part of this order');
    });

    testWidgets('an untracked product has no lot field', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');

      expect(find.byKey(const Key('scrap-lot')), findsNothing);
    });

    testWidgets('a lot-tracked product asks for a lot number', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[PNT] Paint');

      expect(find.byKey(const Key('scrap-lot')), findsOneWidget);
      expect(find.textContaining('Lot Number', findRichText: true), findsWidgets);
    });

    testWidgets('a serial-numbered product asks for a serial number, and is one at a time',
        (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[GEAR] Gear');

      expect(find.byKey(const Key('scrap-lot')), findsOneWidget);
      expect(find.textContaining('Serial Number', findRichText: true), findsWidgets);
      expect(
        tester.widget<TextField>(find.byKey(const Key('scrap-qty'))).readOnly,
        isTrue,
      );
    });

    testWidgets('without Lots & Serial Numbers the lot field is not shown',
        (tester) async {
      install(18);
      server.lotAccess = false;
      await open(tester, version: 18);

      await choose(tester, 'scrap-product', '[PNT] Paint');

      expect(find.byKey(const Key('scrap-lot')), findsNothing);
    });

    testWidgets('a new product starts again from one', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      await setQty(tester, '3');
      expect(qty(tester), 3);

      await tester.tap(
        find.descendant(
          of: find.byKey(product),
          matching: find.byKey(const Key('scrap-field-clear')),
        ),
      );
      await settle(tester, 200);
      await choose(tester, 'scrap-product', '[PNT] Paint');

      expect(qty(tester), 1);
    });
  });

  group('the quantity', () {
    Future<void> withBolt(WidgetTester tester, {int version = 18}) async {
      await open(tester, version: version);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
    }

    testWidgets('starts at one', (tester) async {
      await open(tester);

      expect(qty(tester), 1);
    });

    testWidgets('is typed, and can be zero', (tester) async {
      await withBolt(tester);

      await setQty(tester, '2');
      expect(qty(tester), 2);

      await setQty(tester, '0');
      expect(qty(tester), 0);
    });

    testWidgets('has no buttons to step it: it is a field to type in', (tester) async {
      await withBolt(tester);

      for (final part in ['erase', 'minus', 'plus', 'fulfil']) {
        expect(find.byKey(Key('scrap-qty-$part')), findsNothing, reason: part);
      }
      expect(find.text('+1'), findsNothing);
      expect(find.text('−1'), findsNothing);
    });

    testWidgets('its number starts at the left of the field, the unit at the end', (tester) async {
      await withBolt(tester);

      final field = tester.widget<TextField>(find.byKey(const Key('scrap-qty')));
      expect(field.textAlign, TextAlign.start);
    });

    testWidgets('it can be typed, with decimals', (tester) async {
      await withBolt(tester);

      await setQty(tester, '3.5');

      expect(qty(tester), 3.5);
    });

    testWidgets('a comma is a decimal point, and a minus sign is not accepted',
        (tester) async {
      await withBolt(tester);

      await setQty(tester, '2,5');
      expect(
        QuantityMath.parse(
          tester.widget<TextField>(find.byKey(const Key('scrap-qty'))).controller!.text,
        ),
        2.5,
      );

      await tester.enterText(find.byKey(const Key('scrap-qty')), '-3');
      await settle(tester, 100);
      expect(
        tester.widget<TextField>(find.byKey(const Key('scrap-qty'))).controller!.text,
        isNot(contains('-')),
      );
    });
  });

  group('what is sent', () {
    testWidgets('Odoo 18: a stock.scrap with what the form holds, then validated',
        (tester) async {
      await open(tester, version: 18);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      await setQty(tester, '2');

      await scrap(tester);

      final values = server.lastScrapValues;
      expect(values['product_id'], 3);
      expect(values['scrap_qty'], 2);
      expect(values['production_id'], 5);
      expect(values['company_id'], 1);
      expect(values['location_id'], 8);
      expect(values['scrap_location_id'], 14);
      expect(values['should_replenish'], isFalse);
      expect(server.callsTo('stock.scrap.action_validate'), hasLength(1));
      expect(popped, isTrue, reason: 'the order can reload');
    });

    testWidgets('Replenish Quantities is sent when it is on', (tester) async {
      await open(tester, version: 19);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      await tester.tap(find.byKey(const Key('scrap-replenish')));
      await settle(tester, 300);

      await scrap(tester);

      expect(server.lastScrapValues['should_replenish'], isTrue);
    });

    testWidgets('Odoo 16 sends no should_replenish', (tester) async {
      await open(tester, version: 16);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');

      await scrap(tester);

      expect(server.lastScrapValues.containsKey('should_replenish'), isFalse);
      expect(popped, isTrue);
    });

    testWidgets('Odoo 17 sends what it shows, read-only, and no replenish', (tester) async {
      await open(tester, version: 17);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');

      await scrap(tester);

      final values = server.lastScrapValues;
      expect(values['location_id'], 8);
      expect(values['scrap_location_id'], 14);
      expect(popped, isTrue);
    });

    testWidgets('a lot goes as lot_id up to 19', (tester) async {
      await open(tester, version: 19);
      await choose(tester, 'scrap-product', '[PNT] Paint');
      await choose(tester, 'scrap-lot', 'LOT-A');

      await scrap(tester);

      expect(server.lastScrapValues['lot_id'], 41);
      expect(popped, isTrue);
    });

    testWidgets('Odoo 20: a scrap move, the lots in its many2many', (tester) async {
      await open(tester, version: 20);
      await choose(tester, 'scrap-product', '[PNT] Paint');
      await choose(tester, 'scrap-lot', 'LOT-A');

      await scrap(tester);

      expect(server.callsTo('stock.scrap.create'), isEmpty, reason: '20 has no stock.scrap');
      final values = server.lastScrapValues;
      expect(values['is_scrap'], isTrue);
      expect(values['lot_ids'], [
        [6, 0, [41]],
      ]);
      expect(server.callsTo('stock.move.action_scrap'), hasLength(1));
      expect(popped, isTrue);
    });

    testWidgets('a decimal quantity is sent as it is, not rounded to a whole unit',
        (tester) async {
      await open(tester, version: 18);
      await choose(tester, 'scrap-product', '[PNT] Paint');
      await choose(tester, 'scrap-lot', 'LOT-A');
      await tester.enterText(find.byKey(const Key('scrap-qty')), '2.5');
      await settle(tester, 100);

      await scrap(tester);

      expect(server.lastScrapValues['scrap_qty'], 2.5);
    });

    testWidgets('a chosen scrap location is the one sent', (tester) async {
      await open(tester, version: 19);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      await tester.tap(find.byKey(const Key('scrap-destination')));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester, 200);
      await tester.tap(find.text('Virtual/Damaged').last);
      await settle(tester, 300);

      await scrap(tester);

      expect(server.lastScrapValues['scrap_location_id'], 15);
    });
  });

  group('serial numbers', () {
    testWidgets('up to 19: one serial number, one unit', (tester) async {
      await open(tester, version: 19);
      await choose(tester, 'scrap-product', '[GEAR] Gear');
      await choose(tester, 'scrap-lot', 'SN-1');

      await scrap(tester);

      expect(server.lastScrapValues['scrap_qty'], 1);
      expect(server.lastScrapValues['lot_id'], 51);
    });

    testWidgets('Odoo 20: several serial numbers, as many units', (tester) async {
      await open(tester, version: 20);
      await choose(tester, 'scrap-product', '[GEAR] Gear');
      await choose(tester, 'scrap-lot', 'SN-1');
      await choose(tester, 'scrap-lot', 'SN-2');
      await choose(tester, 'scrap-lot', 'SN-3');

      expect(find.byKey(const Key('scrap-lot-51')), findsOneWidget);
      expect(find.byKey(const Key('scrap-lot-53')), findsOneWidget);
      expect(qty(tester), 3, reason: 'one unit per serial number');

      await tester.tap(find.byKey(const Key('scrap-lot-remove-52')));
      await settle(tester, 200);
      expect(find.byKey(const Key('scrap-lot-52')), findsNothing);
      expect(qty(tester), 2);

      await scrap(tester);

      final values = server.lastScrapValues;
      expect(values['quantity'], 2);
      expect(values['lot_ids'], [
        [6, 0, [51, 53]],
      ]);
    });

    testWidgets('a serial number chosen twice is one', (tester) async {
      await open(tester, version: 20);
      await choose(tester, 'scrap-product', '[GEAR] Gear');
      await choose(tester, 'scrap-lot', 'SN-1');
      await choose(tester, 'scrap-lot', 'SN-1');

      expect(find.byKey(const Key('scrap-lot-51')), findsOneWidget);
      expect(qty(tester), 1);
    });
  });

  group('what stops a scrap, before Odoo is asked', () {
    testWidgets('no product', (tester) async {
      await open(tester);

      await tester.tap(submit);
      await settle(tester, 300);

      expect(find.text('Please select a product'), findsOneWidget);
      expect(server.callsTo('stock.scrap.create'), isEmpty);
    });

    testWidgets('nothing to scrap', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      await setQty(tester, '0');

      await tester.tap(submit);
      await settle(tester, 300);

      expect(find.text('You can only enter positive quantities'), findsOneWidget);
      expect(server.callsTo('stock.scrap.create'), isEmpty);
    });

    testWidgets('a tracked product with no lot', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[PNT] Paint');

      await tester.tap(submit);
      await settle(tester, 300);

      expect(find.text('Please select a lot number'), findsOneWidget);
      expect(server.callsTo('stock.scrap.create'), isEmpty);
    });

    testWidgets('a serial-numbered product with no serial number', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[GEAR] Gear');

      await tester.tap(submit);
      await settle(tester, 300);

      expect(find.text('Please select a serial number'), findsOneWidget);
    });

    testWidgets('a lot is not asked for where the form does not show it', (tester) async {
      install(18);
      server.lotAccess = false;
      await open(tester, version: 18);
      await choose(tester, 'scrap-product', '[PNT] Paint');

      await scrap(tester);

      expect(server.callsTo('stock.scrap.create'), hasLength(1));
    });

    testWidgets('a cleared location where the form requires one', (tester) async {
      await open(tester, version: 19);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      await tester.tap(find.descendant(
        of: find.byKey(const Key('scrap-source')),
        matching: find.byKey(const Key('scrap-field-clear')),
      ));
      await settle(tester, 200);

      await tester.tap(submit);
      await settle(tester, 300);

      expect(find.text('Please select the source location'), findsOneWidget);
    });
  });

  group('while it is working', () {
    testWidgets('Scrap spins, and nothing can be pressed twice', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');

      server.gate = Completer<void>();
      await tester.tap(submit);
      await settle(tester, 200);

      expect(find.text('Scrapping...'), findsOneWidget);
      expect(submitButton(tester).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(discard).onPressed, isNull);

      server.gate!.complete();
      await settle(tester, 1000);
      expect(server.callsTo('stock.scrap.create'), hasLength(1));
    });

    testWidgets('the screen cannot be left while the scrap is half made', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      server.gate = Completer<void>();
      await tester.tap(submit);
      await settle(tester, 200);

      await tester.tap(find.byType(AppBackButton));
      await settle(tester, 400);

      expect(find.byType(ScrapPage), findsOneWidget, reason: 'still here');
      server.gate!.complete();
      await settle(tester, 1000);
    });

    testWidgets('Scrap keeps spinning as the screen leaves', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');

      await tester.tap(submit);
      var sawButtonAgain = false;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        tester.takeException();
        if (find.byType(ScrapPage).evaluate().isNotEmpty &&
            find.text('Scrap').evaluate().isNotEmpty &&
            find.text('Scrapping...').evaluate().isEmpty &&
            popped == true) {
          sawButtonAgain = true;
        }
      }

      expect(popped, isTrue);
      expect(sawButtonAgain, isFalse);
    });

    testWidgets('a refusal from Odoo is said, and the form stays', (tester) async {
      await open(tester);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      server.refuse = 'You can only enter positive quantities.';

      await scrap(tester);

      expect(find.text('You can only enter positive quantities.'), findsOneWidget);
      expect(find.byType(ScrapPage), findsOneWidget);
      expect(popped, isNull);
      expect(submitButton(tester).onPressed, isNotNull, reason: 'try again');
    });

    testWidgets('Discard leaves without scrapping', (tester) async {
      await open(tester);

      await tester.tap(discard);
      await settle(tester, 1500);

      expect(find.byType(ScrapPage), findsNothing);
      expect(popped, isNull);
      expect(server.callsTo('stock.scrap.create'), isEmpty);
    });
  });

  group('Insufficient Quantity', () {
    for (final version in [16, 17, 18, 19, 20]) {
      testWidgets('Odoo $version: Continue scraps anyway, through the wizard',
          (tester) async {
        install(version);
        server.insufficient = true;
        await open(tester, version: version);
        await choose(tester, 'scrap-product', '[BOLT] Bolt');

        await tester.tap(submit);
        await settle(tester, 600);
        expect(find.text('Insufficient Quantity'), findsOneWidget);
        expect(popped, isNull, reason: 'waiting on the answer');

        await tester.tap(find.byKey(const Key('scrap-insufficient-continue')));
        await settle(tester, 1000);

        final wizard = server.callsTo('stock.warn.insufficient.qty.scrap.create').single;
        expect((wizard['kwargs'] as Map)['context'], containsPair(
          version >= 20 ? 'default_scrap_move_id' : 'default_scrap_id',
          31,
        ));
        expect(server.callsTo('stock.warn.insufficient.qty.scrap.action_done'), hasLength(1));
        expect(popped, isTrue);
      });

      testWidgets('Odoo $version: Cancel discards the scrap and stays', (tester) async {
        install(version);
        server.insufficient = true;
        await open(tester, version: version);
        await choose(tester, 'scrap-product', '[BOLT] Bolt');

        await tester.tap(submit);
        await settle(tester, 600);
        await tester.tap(find.byKey(const Key('scrap-insufficient-cancel')));
        await settle(tester, 800);

        expect(server.callsTo('stock.warn.insufficient.qty.scrap.action_cancel'), hasLength(1));
        expect(server.callsTo('stock.warn.insufficient.qty.scrap.action_done'), isEmpty);
        expect(popped, isNull);
        expect(find.byType(ScrapPage), findsOneWidget);
        expect(submitButton(tester).onPressed, isNotNull, reason: 'free to change it');
      });
    }

    testWidgets('the question cannot be dismissed without an answer', (tester) async {
      install(18);
      server.insufficient = true;
      await open(tester, version: 18);
      await choose(tester, 'scrap-product', '[BOLT] Bolt');
      await tester.tap(submit);
      await settle(tester, 600);

      await tester.tapAt(const Offset(5, 5));
      await settle(tester, 300);

      expect(find.text('Insufficient Quantity'), findsOneWidget);
    });
  });

  group('the wizard\'s Continue never calls an action that does not exist', () {
    testWidgets('no action_confirm on any release', (tester) async {
      for (final version in [16, 19]) {
        install(version);
        server.insufficient = true;
        await open(tester, version: version);
        await choose(tester, 'scrap-product', '[BOLT] Bolt');
        await tester.tap(submit);
        await settle(tester, 600);
        await tester.tap(find.byKey(const Key('scrap-insufficient-continue')));
        await settle(tester, 800);

        expect(server.calls.map((c) => c['method']), isNot(contains('action_confirm')));
      }
    });
  });

  group('the dropdown', () {
    /// What is on the list the field opened: its option texts.
    Finder option(String text) => find.text(text).last;

    group('with the keyboard open', () {
      Future<void> keyboard(WidgetTester tester, double height) async {
        tester.view.viewInsets = FakeViewPadding(bottom: height);
        addTearDown(tester.view.resetViewInsets);
        await settle(tester, 400);
      }

      testWidgets('a low field\'s list is in the space above the keyboard',
          (tester) async {
        await open(tester, version: 19, size: const Size(360, 640));

        // The operator taps the field; the keyboard rises.
        await tester.tap(find.byKey(const Key('scrap-destination')));
        await keyboard(tester, 300);
        await settle(tester, 800);

        for (final row in ['Virtual/Damaged', 'Virtual/Scrap']) {
          final rect = tester.getRect(option(row));
          expect(rect.bottom, lessThanOrEqualTo(640 - 300),
              reason: '$row is not behind the keyboard');
          expect(rect.top, greaterThanOrEqualTo(0), reason: '$row is on screen');
        }
      });

      testWidgets('the field comes up the screen to leave room under it',
          (tester) async {
        await open(tester, version: 19, size: const Size(360, 640));
        final before = tester.getRect(find.byKey(const Key('scrap-destination'))).top;

        await tester.tap(find.byKey(const Key('scrap-destination')));
        await keyboard(tester, 300);
        await settle(tester, 800);

        final after = tester.getRect(find.byKey(const Key('scrap-destination'))).top;
        expect(after, lessThan(before), reason: 'scrolled up');
        expect(after, lessThan(300), reason: 'in the upper part of what is left');
      });

      testWidgets('with very little room it is still in view', (tester) async {
        await open(tester, version: 19, size: const Size(360, 640));

        await tester.tap(find.byKey(const Key('scrap-source')));
        await keyboard(tester, 400);
        await settle(tester, 800);

        final rect = tester.getRect(option('WH/Finished'));
        expect(rect.bottom, lessThanOrEqualTo(640 - 400));
        expect(rect.top, greaterThanOrEqualTo(0));
      });

      testWidgets('the product list too, from the top of the form', (tester) async {
        await open(tester, version: 18, size: const Size(360, 640));

        await tester.tap(find.byKey(product));
        await keyboard(tester, 300);
        await settle(tester, 800);

        for (final row in ['[BOLT] Bolt', '[GEAR] Gear']) {
          final rect = tester.getRect(option(row));
          expect(rect.bottom, lessThanOrEqualTo(640 - 300), reason: row);
        }
      });

      testWidgets('the form can scroll further while the keyboard is up',
          (tester) async {
        await open(tester, version: 19, size: const Size(360, 640));
        double extent() => tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .maxScrollExtent;
        final closed = extent();

        await keyboard(tester, 300);

        expect(extent(), greaterThan(closed + 150),
            reason: 'room to bring a low field up under the list');
      });
    });

    group('showing what is chosen', () {
      testWidgets('tapping a chosen product lists the options, it first, marked',
          (tester) async {
        await open(tester, version: 18);
        await choose(tester, 'scrap-product', '[PNT] Paint');

        await tester.tap(find.byKey(product));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester, 300);

        // Not a search for "[PNT] Paint": every option of the order is there.
        expect(option('[BOLT] Bolt'), findsOneWidget);
        expect(option('[GEAR] Gear'), findsOneWidget);
        // The chosen one is first, and marked.
        final chosen = find.byKey(const Key('scrap-field-chosen'));
        expect(chosen, findsOneWidget);
        expect(
          find.descendant(of: chosen, matching: find.text('[PNT] Paint')),
          findsOneWidget,
        );
        final rows = ['[PNT] Paint', '[BOLT] Bolt', '[GEAR] Gear']
            .map((t) => tester.getRect(option(t)).top)
            .toList();
        expect(rows[0], lessThan(rows[1]));
        expect(rows[0], lessThan(rows[2]));
      });

      testWidgets('and its text is selected, so typing replaces it', (tester) async {
        await open(tester, version: 18);
        await choose(tester, 'scrap-product', '[PNT] Paint');

        await tester.tap(find.byKey(product));
        await settle(tester, 300);

        final controller = tester
            .widget<TextField>(find.descendant(of: find.byKey(product), matching: find.byType(TextField)))
            .controller!;
        expect(controller.selection.start, 0);
        expect(controller.selection.end, controller.text.length);
      });

      testWidgets('typing then searches, and forgets the old choice', (tester) async {
        await open(tester, version: 18);
        await choose(tester, 'scrap-product', '[PNT] Paint');

        await tester.tap(find.byKey(product));
        await settle(tester, 300);
        await tester.enterText(
          find.descendant(of: find.byKey(product), matching: find.byType(TextField)),
          'gea',
        );
        await tester.pump(const Duration(milliseconds: 500));
        await settle(tester, 300);

        expect(option('[GEAR] Gear'), findsOneWidget);
        expect(find.text('[BOLT] Bolt'), findsNothing, reason: 'only what matches');
        expect(find.byKey(const Key('scrap-lot')), findsNothing,
            reason: 'Paint is no longer the product');
      });

      testWidgets('a location opens with every location, its own first and marked',
          (tester) async {
        await open(tester, version: 19);

        await tester.tap(find.byKey(const Key('scrap-source')));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester, 300);

        // The text is "WH/Stock", which matches only itself: but the list is all.
        expect(option('WH/Finished'), findsOneWidget);
        final chosen = find.byKey(const Key('scrap-field-chosen'));
        expect(
          find.descendant(of: chosen, matching: find.text('WH/Stock')),
          findsOneWidget,
        );
      });

      testWidgets('picking another location moves the mark, and what is sent',
          (tester) async {
        await open(tester, version: 19);
        await choose(tester, 'scrap-product', '[BOLT] Bolt');
        await tester.tap(find.byKey(const Key('scrap-source')));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester, 300);
        await tester.tap(option('WH/Finished'));
        await settle(tester, 300);

        await tester.tap(find.byKey(const Key('scrap-source')));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester, 300);
        expect(
          find.descendant(
            of: find.byKey(const Key('scrap-field-chosen')),
            matching: find.text('WH/Finished'),
          ),
          findsOneWidget,
        );
        // A tap on the blank margin puts the list away.
        await tester.tapAt(const Offset(4, 300));
        await settle(tester, 300);
        await scrap(tester);

        expect(server.lastScrapValues['location_id'], 9);
      });

      testWidgets('a lot: the chosen one is marked among the others', (tester) async {
        await open(tester, version: 18);
        await choose(tester, 'scrap-product', '[PNT] Paint');
        await choose(tester, 'scrap-lot', 'LOT-A');

        await tester.tap(find.byKey(const Key('scrap-lot')));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester, 300);

        expect(
          find.descendant(
            of: find.byKey(const Key('scrap-field-chosen')),
            matching: find.text('LOT-A'),
          ),
          findsOneWidget,
        );
      });

      testWidgets('Odoo 20 serial numbers: every one chosen is marked', (tester) async {
        await open(tester, version: 20);
        await choose(tester, 'scrap-product', '[GEAR] Gear');
        await choose(tester, 'scrap-lot', 'SN-1');
        await choose(tester, 'scrap-lot', 'SN-3');

        await tester.tap(find.byKey(const Key('scrap-lot')));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester, 300);

        final marked = find.byKey(const Key('scrap-field-chosen'));
        expect(marked, findsNWidgets(2));
        expect(find.descendant(of: marked.first, matching: find.text('SN-1')), findsOneWidget);
        expect(find.descendant(of: marked.last, matching: find.text('SN-3')), findsOneWidget);
      });

      testWidgets('with nothing chosen nothing is marked', (tester) async {
        await open(tester, version: 18);

        await tester.tap(find.byKey(product));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester, 300);

        expect(find.byKey(const Key('scrap-field-chosen')), findsNothing);
      });

      testWidgets('the chosen item is shown in the field once picked', (tester) async {
        await open(tester, version: 18);

        await choose(tester, 'scrap-product', '[BOLT] Bolt');

        final controller = tester
            .widget<TextField>(find.descendant(of: find.byKey(product), matching: find.byType(TextField)))
            .controller!;
        expect(controller.text, '[BOLT] Bolt');
      });
    });
  });

  group('the look', () {
    Color primary() => AppTheme.lightTheme.primaryColor;

    testWidgets('required fields are marked', (tester) async {
      await open(tester, version: 19);

      final marks = find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().endsWith(' *'),
      );
      // Product, quantity, source and scrap location.
      expect(marks, findsNWidgets(4));
    });

    testWidgets('the chosen row of a list is tinted, in the brand colour', (tester) async {
      await open(tester, version: 18);
      await choose(tester, 'scrap-product', '[PNT] Paint');

      await tester.tap(find.byKey(product));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester, 300);

      final row = tester.widget<Container>(find.byKey(const Key('scrap-field-chosen')));
      expect(row.color, primary().withValues(alpha: 0.08));
      final text = tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('scrap-field-chosen')),
        matching: find.text('[PNT] Paint'),
      ));
      expect(text.style!.color, primary());
    });

    testWidgets('chips are tinted with the brand', (tester) async {
      await open(tester, version: 20);
      await choose(tester, 'scrap-product', '[GEAR] Gear');
      await choose(tester, 'scrap-lot', 'SN-1');

      final chip = tester.widget<Container>(find.byKey(const Key('scrap-lot-51')));
      expect((chip.decoration as BoxDecoration).color, primary().withValues(alpha: 0.10));
    });

    testWidgets('each field is a filled box of its own', (tester) async {
      await open(tester, version: 19);

      // Product, source, scrap location: three search boxes.
      expect(find.byType(AppSearchField<Map<String, dynamic>>), findsNWidgets(3));
    });
  });

  testWidgets('fits a compact phone', (tester) async {
    await open(tester, version: 20, size: const Size(320, 568));
    await choose(tester, 'scrap-product', '[GEAR] Gear');

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('scrap-submit')), findsOneWidget);
  });
}
