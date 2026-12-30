import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';

import '../../../helpers/fake_odoo.dart';

/// Producing a manufacturing order (`button_mark_done`) against an in-memory
/// Odoo, the way each release answers it.
///
/// * 17 to 20 fill in the quantity themselves when none was declared
///   (`pre_button_mark_done`), so a bare "Produce" produces everything.
/// * 16 asks instead, with the `mrp.immediate.production` wizard — "you have not
///   recorded any quantity; produce everything?" — which the app has to answer
///   or the order stays open while the screen reports success.
void main() {
  for (final version in [16, 17, 18, 19, 20]) {
    group('Odoo $version', () => _validate(version));
  }
}

void _validate(int version) {
  late FakeOdoo odoo;

  Map<String, dynamic> order() =>
      odoo.tables['mrp.production']!.firstWhere((r) => r['id'] == 5);

  bool called(String model, String method) => odoo.calls.any(
    (c) => c['model'] == model && c['method'] == method,
  );

  void use({required double producing}) {
    odoo = FakeOdoo(
      tables: {
        'mrp.production': [
          {
            'id': 5,
            'state': 'confirmed',
            'product_qty': 4.0,
            'qty_producing': producing,
          },
        ],
      },
      methods: {
        'mrp.production.button_mark_done': (args, kwargs) {
          final mo = order();
          final context = (kwargs['context'] as Map?) ?? const {};
          if (version == 16 &&
              (mo['qty_producing'] as num) == 0 &&
              context['skip_immediate'] != true) {
            return {
              'type': 'ir.actions.act_window',
              'res_model': 'mrp.immediate.production',
              'context': {
                'button_mark_done_production_ids': [5],
              },
            };
          }
          // 17 to 20: `pre_button_mark_done` fills the quantity in.
          if ((mo['qty_producing'] as num) == 0) {
            mo['qty_producing'] = mo['product_qty'];
          }
          mo['state'] = 'done';
          return true;
        },
        if (version == 16) ...{
          'mrp.immediate.production.create': (args, kwargs) => 70,
          'mrp.immediate.production.process': (args, kwargs) {
            order()
              ..['qty_producing'] = order()['product_qty']
              ..['state'] = 'done';
            return true;
          },
        },
      },
    );
    OdooCompat.debugCurrent = OdooCompat(version);
    OperationsService.callKw = odoo.call;
  }

  tearDown(() {
    OdooCompat.debugCurrent = null;
    OperationsService.callKw = OdooSessionManager.callKwWithCompany;
  });

  test('producing with nothing declared produces the whole order', () async {
    use(producing: 0);

    await OperationsService().validateProduction(moId: 5);

    expect(order()['state'], 'done');
    expect(order()['qty_producing'], 4);
    // Only 16 asks the question; the others answer it themselves.
    expect(
      called('mrp.immediate.production', 'process'),
      version == 16,
    );
  });

  test('producing a declared quantity needs no wizard of that kind', () async {
    use(producing: 4);

    await OperationsService().validateProduction(moId: 5);

    expect(order()['state'], 'done');
    expect(called('mrp.immediate.production', 'create'), isFalse);
  });

  group('is it a shortfall?', () {
    test('nothing declared yet is not — validating produces it all', () async {
      use(producing: 0);

      expect(await OperationsService().isProductionUnderProduced(5), isFalse);
    });

    test('part of the order is', () async {
      use(producing: 1);

      expect(await OperationsService().isProductionUnderProduced(5), isTrue);
    });

    test('all of it is not', () async {
      use(producing: 4);

      expect(await OperationsService().isProductionUnderProduced(5), isFalse);
    });
  });
}
