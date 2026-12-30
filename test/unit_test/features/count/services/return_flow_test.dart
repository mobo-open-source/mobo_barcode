import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/count/services/return_errors.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// What `odoo_rpc` throws for a server-side `UserError`: the whole error map as
/// the exception's text, traceback and all.
OdooException odooRefusal(String sentence) => OdooException(
      '{code: 200, message: Odoo Server Error, data: {name: '
      'odoo.exceptions.UserError, debug: Traceback (most recent call last):\n'
      '  File "/odoo/http.py", line 1, in _call\n'
      'odoo.exceptions.UserError: $sentence\n, message: $sentence, '
      'arguments: [$sentence, 0], context: {}}}',
    );

void main() {
  group('returnErrorMessage', () {
    test('words each of Odoo\'s refusals the same way on every version', () {
      // Not Done — 16 to 19's wizard.
      expect(returnErrorMessage(odooRefusal('You may only return Done pickings.')),
          ReturnMessages.notDone);

      // Nothing left — 17's wizard, then 18 and later.
      expect(
        returnErrorMessage(odooRefusal(
          'No products to return (only lines in Done state and not fully '
          'returned yet can be returned).',
        )),
        ReturnMessages.nothingLeft,
      );
      expect(
        returnErrorMessage(
            odooRefusal('Please specify at least one non-zero quantity.')),
        ReturnMessages.nothingLeft,
      );
      expect(
        returnErrorMessage(odooRefusal('All products have been returned already')),
        ReturnMessages.nothingLeft,
      );

      expect(
        returnErrorMessage(
            odooRefusal('You may only return one picking at a time.')),
        ReturnMessages.oneAtATime,
      );
    });

    test('says plainly when the user may not create returns', () {
      expect(
        returnErrorMessage(odooRefusal(
          "You are not allowed to create 'Return Picking' "
          '(stock.return.picking) records. No group currently allows this '
          'operation.',
        )),
        ReturnMessages.noPermission,
      );
      expect(returnErrorMessage(OdooException('Odoo Server Error: AccessError')),
          ReturnMessages.noPermission);
    });

    test('keeps Odoo\'s own sentence when it is one a person can read', () {
      // Commas inside it must survive — `cleanedError` cut at the first one.
      expect(
        returnErrorMessage(
          odooRefusal('The lot is blocked, contact the warehouse manager.'),
        ),
        'The lot is blocked, contact the warehouse manager.',
      );
    });

    test('never shows a traceback or a raw error map', () {
      expect(
        returnErrorMessage(OdooException(
          'Traceback (most recent call last):\n  File "x.py", line 1',
        )),
        ReturnMessages.generic,
      );
      expect(
        returnErrorMessage(Exception("type 'Null' is not a subtype of 'int'")),
        ReturnMessages.generic,
      );
      expect(returnErrorMessage(Exception('')), ReturnMessages.generic);
    });

    test('reads connection problems as a connection problem', () {
      expect(returnErrorMessage(const SocketException('lost')),
          ReturnMessages.offline);
      expect(returnErrorMessage(TimeoutException('slow')),
          ReturnMessages.offline);
      expect(returnErrorMessage(NoInternetException('offline')),
          ReturnMessages.offline);
      expect(returnErrorMessage(ServerUnreachableException('down')),
          ReturnMessages.offline);
    });

    test('a session that ran out asks for a new sign-in', () {
      expect(returnErrorMessage(OdooSessionExpiredException('expired')),
          ReturnMessages.sessionExpired);
    });

    test('the flow\'s own refusals are passed through', () {
      expect(returnErrorMessage(const ReturnException(ReturnMessages.notFound)),
          ReturnMessages.notFound);
    });

    test('a transfer returned past what it delivered is "returned already"',
        () {
      // 18 and 19's own barcode Return, pressed twice, leaves nothing to reserve.
      expect(
        returnErrorMessage(
            odooRefusal('Nothing to check the availability for.')),
        ReturnMessages.nothingLeft,
      );
      expect(
        returnErrorMessage(odooRefusal('There is nothing to reserve.')),
        ReturnMessages.nothingLeft,
      );
    });

    test('a transfer deleted while open says it could not be found', () {
      expect(
        returnErrorMessage(odooRefusal(
          'Record does not exist or has been deleted.\n'
          '(Record: stock.picking(5,), User: 2)',
        )),
        ReturnMessages.notFound,
      );
    });

    test('two people on the same transfer are told to try again', () {
      expect(
        returnErrorMessage(odooRefusal(
          'could not serialize access due to concurrent update',
        )),
        ReturnMessages.busy,
      );
    });

    test('Odoo\'s bare "Odoo Server Error" is not shown as if it were a reason',
        () {
      expect(returnErrorMessage(OdooException('Odoo Server Error')),
          ReturnMessages.generic);
    });

    test('a sentence of Odoo\'s own is shown on one line, without row ids', () {
      expect(
        returnErrorMessage(odooRefusal(
          'The lot is blocked.\n\nAsk the warehouse manager.\n'
          '(Record: stock.lot(4,), User: 2)',
        )),
        'The lot is blocked. Ask the warehouse manager.',
      );
    });
  });

  group('returnOperation', () {
    late List<Map<String, dynamic>> calls;
    late Object? Function(Map<String, dynamic> payload) respond;

    setUp(() {
      calls = [];
      respond = (_) => true;
      CountInventoryService.callKw = (payload) async {
        calls.add(payload);
        final answer = respond(payload);
        if (answer is Exception) throw answer;
        return answer;
      };
    });

    tearDown(() {
      CountInventoryService.callKw = OdooSessionManager.callKwWithCompany;
      OdooCompat.debugCurrent = null;
    });

    List<String> methods() =>
        calls.map((call) => '${call['model']}.${call['method']}').toList();

    /// A done transfer, a wizard that creates, and a new return with [newId].
    Object? doneTransfer(Map<String, dynamic> payload, {int newId = 77}) {
      switch ('${payload['model']}.${payload['method']}') {
        case 'stock.picking.read':
          return [
            {'id': 5, 'state': 'done'},
          ];
        case 'stock.return.picking.create':
          return [9];
        case 'stock.return.picking.create_returns':
        case 'stock.return.picking.action_create_returns_all':
          return {'res_model': 'stock.picking', 'res_id': newId};
        case 'stock.picking.action_return':
          return {'res_model': 'stock.picking', 'res_id': newId};
        case 'stock.move.search_read':
          return [
            {'id': 1, 'product_uom_qty': 4},
          ];
      }
      return true;
    }

    for (final hasBarcode in [true, false]) {
      final edition = hasBarcode ? 'Enterprise' : 'Community';

      test('Odoo 17 $edition: wizard, quantities left, no stock_barcode call',
          () async {
        OdooCompat.debugCurrent = OdooCompat(17, hasStockBarcode: hasBarcode);
        respond = doneTransfer;

        final id = await CountInventoryService().returnOperation(5);

        expect(id, 77);
        expect(methods(), [
          'stock.picking.read',
          'stock.return.picking.create',
          'stock.return.picking.create_returns',
        ]);
        expect(calls[0]['args'], [
          [5],
          ['state'],
        ]);
        expect(calls[1]['kwargs']['context']['active_id'], 5);
        expect(calls.any((c) => '${c['model']}'.startsWith('stock_barcode')),
            isFalse);
        expect(calls.any((c) => c['method'] == 'action_create_return_picking'),
            isFalse);
      });

      test('Odoo 18/19 $edition: the wizard\'s Return All', () async {
        for (final major in [18, 19]) {
          calls.clear();
          OdooCompat.debugCurrent =
              OdooCompat(major, hasStockBarcode: hasBarcode);
          respond = doneTransfer;

          expect(await CountInventoryService().returnOperation(5), 77);
          expect(methods(), [
            'stock.picking.read',
            'stock.return.picking.create',
            'stock.return.picking.action_create_returns_all',
          ]);
        }
      });

      test('Odoo 20 $edition: the picking returns itself', () async {
        OdooCompat.debugCurrent = OdooCompat(20, hasStockBarcode: hasBarcode);
        respond = doneTransfer;

        expect(await CountInventoryService().returnOperation(5), 77);
        expect(methods(), [
          'stock.picking.read',
          'stock.picking.action_return',
          'stock.picking.action_return_all',
          'stock.move.search_read',
          'stock.picking.action_confirm',
          'stock.picking.action_assign',
        ]);
      });
    }

    test('Odoo 20: a scanned return reason goes to the return, as text',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      respond = doneTransfer;

      expect(await CountInventoryService().returnOperation(5, reason: '3'), 77);

      final returned = calls.firstWhere((c) => c['method'] == 'action_return');
      // Text, not 3: Odoo's `_create_return` calls `.isdigit()` on it.
      expect(returned['kwargs']['context'], {'return_reason_id': '3'});
    });

    test('Odoo 20: with no return reason no context is sent', () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      respond = doneTransfer;

      await CountInventoryService().returnOperation(5);

      final returned = calls.firstWhere((c) => c['method'] == 'action_return');
      expect(returned['kwargs'], isEmpty);
    });

    test('Odoo 17-19 have no return reasons: it is ignored', () async {
      for (final major in [17, 18, 19]) {
        calls.clear();
        OdooCompat.debugCurrent = OdooCompat(major);
        respond = doneTransfer;

        expect(
            await CountInventoryService().returnOperation(5, reason: '3'), 77);
        expect(
          calls.any((c) => '${c['kwargs']?['context']}'.contains('return_reason')),
          isFalse,
        );
      }
    });

    test('Odoo 16 has no barcode Return: nothing is asked of the server',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(16);
      respond = doneTransfer;

      expect(await CountInventoryService().returnOperation(5), isNull);
      expect(calls, isEmpty);
    });

    for (final major in [17, 18, 20]) {
      test('Odoo $major: a transfer that is not done is refused before '
          'anything is created', () async {
        OdooCompat.debugCurrent = OdooCompat(major);
        respond = (payload) => payload['method'] == 'read'
            ? [
                {'id': 5, 'state': 'assigned'},
              ]
            : doneTransfer(payload);

        await expectLater(
          CountInventoryService().returnOperation(5),
          throwsA(
            isA<ReturnException>()
                .having((e) => e.message, 'message', ReturnMessages.notDone),
          ),
        );
        expect(methods(), ['stock.picking.read']);
      });
    }

    test('a transfer that no longer exists is reported as such', () async {
      OdooCompat.debugCurrent = const OdooCompat(18);
      respond = (payload) =>
          payload['method'] == 'read' ? <dynamic>[] : doneTransfer(payload);

      await expectLater(
        CountInventoryService().returnOperation(5),
        throwsA(
          isA<ReturnException>()
              .having((e) => e.message, 'message', ReturnMessages.notFound),
        ),
      );
    });

    test('Odoo 17: the wizard\'s own refusal reaches the operator in words',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(17);
      respond = (payload) {
        if (payload['method'] == 'create_returns') {
          return odooRefusal('Please specify at least one non-zero quantity.');
        }
        return doneTransfer(payload);
      };

      Object? caught;
      try {
        await CountInventoryService().returnOperation(5);
      } catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(returnErrorMessage(caught!), ReturnMessages.nothingLeft);
    });

    test('Odoo 20: a failure after the draft exists takes the draft down',
        () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      respond = (payload) {
        if (payload['method'] == 'action_return_all') {
          return odooRefusal('Something went wrong.');
        }
        return doneTransfer(payload);
      };

      await expectLater(
        CountInventoryService().returnOperation(5),
        throwsA(isA<OdooException>()),
      );

      final unlink = calls.firstWhere((c) => c['method'] == 'unlink');
      expect(unlink['args'], [
        [77],
      ]);
      expect(methods(), isNot(contains('stock.picking.action_confirm')));
    });

    test('Odoo 20: nothing left to return says so in words', () async {
      OdooCompat.debugCurrent = const OdooCompat(20);
      respond = (payload) => payload['method'] == 'search_read'
          ? [
              {'id': 1, 'product_uom_qty': 0},
            ]
          : doneTransfer(payload);

      Object? caught;
      try {
        await CountInventoryService().returnOperation(5);
      } catch (e) {
        caught = e;
      }
      expect(returnErrorMessage(caught!), ReturnMessages.nothingLeft);
      expect(methods(), contains('stock.picking.unlink'));
    });
  });
}
