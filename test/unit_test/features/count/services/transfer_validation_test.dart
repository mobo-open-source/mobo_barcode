import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/model/validation_choice.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';

/// What validating a transfer reports when Odoo answers with a question instead
/// of doing it.
void main() {
  late List<String> calls;
  late Map<String, Object?> answers;
  final service = CountInventoryService();

  Map<String, dynamic> wizard(String model) => {
    'type': 'ir.actions.act_window',
    'res_model': model,
    'context': {
      'button_validate_picking_ids': [7],
    },
  };

  setUp(() {
    calls = [];
    answers = {};
    OdooCompat.debugCurrent = const OdooCompat(18);
    CountInventoryService.callKw = (payload) async {
      final call = '${payload['model']}.${payload['method']}';
      calls.add(call);
      return answers.containsKey(call) ? answers[call] : true;
    };
  });

  tearDown(() {
    OdooCompat.debugCurrent = null;
    CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
  });

  test('missing quantities nobody was asked about stop the validation', () async {
    answers['stock.picking.button_validate'] = wizard(
      'stock.backorder.confirmation',
    );

    await expectLater(
      service.validatePicking(pickingId: 7, companyId: 1),
      throwsA(isA<BackorderChoiceNeeded>()),
    );
    expect(calls, ['stock.picking.button_validate']);
  });

  test('the operator\'s answer is passed on', () async {
    answers['stock.picking.button_validate'] = wizard(
      'stock.backorder.confirmation',
    );
    answers['stock.backorder.confirmation.create'] = 3;

    await service.validatePicking(
      pickingId: 7,
      companyId: 1,
      skipBackorder: false,
    );

    expect(calls.last, 'stock.backorder.confirmation.process');
  });

  test('a question the app cannot answer is not a success', () async {
    answers['stock.picking.button_validate'] = wizard(
      'expiry.picking.confirmation',
    );
    answers['stock.picking.read'] = [
      {'id': 7, 'state': 'assigned'},
    ];

    await expectLater(
      service.validatePicking(pickingId: 7, companyId: 1),
      throwsA(
        predicate((e) => e.toString().contains('nothing was validated')),
      ),
    );
  });

  test('a report opened after validating is one', () async {
    answers['stock.picking.button_validate'] = wizard('report.stock.reception');
    answers['stock.picking.read'] = [
      {'id': 7, 'state': 'done'},
    ];

    await service.validatePicking(pickingId: 7, companyId: 1);
  });

  test('a batch is checked on the batch', () async {
    answers['stock.picking.batch.action_done'] = wizard(
      'expiry.picking.confirmation',
    );
    answers['stock.picking.batch.read'] = [
      {'id': 4, 'state': 'in_progress'},
    ];

    await expectLater(
      service.validateBatch(batchId: 4, companyId: 1),
      throwsA(anything),
    );
  });

  test('an order that was created is kept when confirming it fails', () async {
    CountInventoryService.callKw = (payload) async {
      return switch (payload['method']) {
        'read' => [
          {
            'id': 3,
            'company_id': [1, 'YourCompany'],
          },
        ],
        'create' => 55,
        _ => throw Exception('no BoM'),
      };
    };

    expect(
      await service.addProduct(moveId: 3, productId: 9, quantity: 1),
      55,
    );
  });
}
