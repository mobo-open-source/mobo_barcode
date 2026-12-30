import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/count/services/put_in_pack.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// Put in Pack on Odoo 16 to 20, against scripted answers of the server.
///
/// Each answer below is what the server source returns on that release:
/// `action_put_in_pack` hands back the package (as ids), an action — a wizard
/// to answer, or the label to print — or, on 20, nothing at all when there is
/// nothing to pack.
void main() {
  late List<Map<String, dynamic>> calls;
  late Object? Function(Map<String, dynamic> payload) respond;

  OdooCompat compat(int major) => OdooCompat(major);

  Future<PutInPackResult> run({
    int major = 20,
    bool isBatch = false,
    int id = 5,
    String? packageName,
  }) => PutInPack.run(
    id: id,
    isBatch: isBatch,
    compat: compat(major),
    packageName: packageName,
  );

  setUp(() {
    calls = [];
    respond = (_) => null;
    PutInPack.callKw = (payload) async {
      calls.add(payload);
      final answer = respond(payload);
      if (answer is Exception) throw answer;
      return answer;
    };
  });

  tearDown(() {
    PutInPack.callKw = OdooSessionManager.callKwWithCompany;
  });

  Map<String, dynamic> call(int index) => calls[index];
  Map<String, dynamic> contextOf(Map<String, dynamic> call) =>
      (call['kwargs'] as Map)['context'] as Map<String, dynamic>;

  group('the call', () {
    test('asks the transfer, with the barcode view in the context', () async {
      respond = (_) => [3];

      await run(major: 17);

      expect(call(0)['model'], 'stock.picking');
      expect(call(0)['method'], 'action_put_in_pack');
      expect(call(0)['args'], [
        [5],
      ]);
      expect(contextOf(call(0)), {'barcode_view': true});
    });

    test('a batch is asked on the batch', () async {
      respond = (_) => [3];

      await run(isBatch: true, id: 1);

      expect(call(0)['model'], 'stock.picking.batch');
      expect(call(0)['args'], [
        [1],
      ]);
    });

    test('19 and 20 also say the putaway rules are to be left alone', () async {
      respond = (_) => [3];

      for (final major in [19, 20]) {
        calls.clear();
        await run(major: major);
        expect(contextOf(call(0)), {
          'barcode_view': true,
          'avoid_putaway_rules': true,
        }, reason: 'Odoo $major');
      }
    });

    test('16 to 18 do not', () async {
      respond = (_) => [3];

      for (final major in [16, 17, 18]) {
        calls.clear();
        await run(major: major);
        expect(
          contextOf(call(0)).containsKey('avoid_putaway_rules'),
          isFalse,
          reason: 'Odoo $major',
        );
      }
    });
  });

  group('a named package', () {
    test('19 and 20 pass the name as an argument', () async {
      respond = (_) => [3];

      for (final major in [19, 20]) {
        calls.clear();
        await run(major: major, packageName: 'PACK-X');

        final kwargs = call(0)['kwargs'] as Map;
        expect(kwargs['package_name'], 'PACK-X', reason: 'Odoo $major');
        expect(contextOf(call(0)).containsKey('default_name'), isFalse);
      }
    });

    test('16 to 18 pass it as the default name of the package', () async {
      respond = (_) => [3];

      for (final major in [16, 17, 18]) {
        calls.clear();
        await run(major: major, packageName: 'PACK-X');

        final kwargs = call(0)['kwargs'] as Map;
        expect(
          kwargs.containsKey('package_name'),
          isFalse,
          reason: 'Odoo $major has no such argument',
        );
        expect(contextOf(call(0))['default_name'], 'PACK-X');
      }
    });

    test('with no name nothing extra is sent', () async {
      respond = (_) => [3];

      await run(major: 19);

      expect((call(0)['kwargs'] as Map).keys, ['context']);
      expect(contextOf(call(0)).containsKey('default_name'), isFalse);
    });

    test('an empty name is no name', () async {
      respond = (_) => [3];

      await run(major: 19, packageName: '');

      expect((call(0)['kwargs'] as Map).containsKey('package_name'), isFalse);
    });
  });

  group('what comes back', () {
    test(
      'the package ids mean the lines are packed, and the package is named',
      () async {
        respond = (payload) => payload['method'] == 'read'
            ? [
                {'id': 3, 'name': 'PACK0000003'},
              ]
            : [3];

        final result = await run();

        expect(result.packed, isTrue);
        expect(result.message, 'Put in pack PACK0000003');
      },
    );

    test('the package is read from the model of the release', () async {
      respond = (payload) => payload['method'] == 'read'
          ? [
              {'id': 3, 'name': 'P'},
            ]
          : [3];

      await run(major: 18);
      expect(calls.last['model'], 'stock.quant.package');

      calls.clear();
      await run(major: 19);
      expect(calls.last['model'], 'stock.package');
    });

    test('a package that cannot be named is still a success', () async {
      respond = (payload) =>
          payload['method'] == 'read' ? Exception('no access') : [3];

      final result = await run();

      expect(result.packed, isTrue);
      expect(result.message, 'Put in pack');
    });

    test('a bare package id is read the same way', () async {
      respond = (payload) => payload['method'] == 'read'
          ? [
              {'id': 3, 'name': 'PACK3'},
            ]
          : 3;

      expect((await run()).message, 'Put in pack PACK3');
    });

    test(
      'nothing back on the first call means there was nothing to pack',
      () async {
        // Odoo 20's `action_put_in_pack` returns None then; 16 to 19 raise.
        respond = (_) => null;

        final result = await run();

        expect(result.packed, isFalse);
        expect(result.message, contains('Nothing to put in a pack'));
      },
    );

    test('false means the same', () async {
      respond = (_) => false;

      expect((await run()).packed, isFalse);
    });

    test('a package label to print means the pack was made', () async {
      respond = (_) => {
        'type': 'ir.actions.report',
        'report_name': 'stock.report_package_barcode',
      };

      final result = await run();

      expect(result.packed, isTrue);
    });

    test('the server\'s refusal is shown as it said it', () async {
      respond = (_) => OdooException({
        'code': 200,
        'message': 'Odoo Server Error',
        'data': {
          'name': 'odoo.exceptions.UserError',
          'message':
              'There is nothing eligible to put in a pack. Either there '
              'are no quantities to put in a pack or all products are '
              'already in a pack.',
        },
      });

      final result = await run(major: 18);

      expect(result.packed, isFalse);
      expect(
        result.message,
        'There is nothing eligible to put in a pack. Either there are no '
        'quantities to put in a pack or all products are already in a pack.',
      );
    });

    test('a failure with no server message still reads as one', () async {
      respond = (_) => Exception('connection reset');

      final result = await run();

      expect(result.packed, isFalse);
      expect(result.message, contains('connection reset'));
    });
  });

  group('wizards', () {
    test('the destination chooser is confirmed and the pack follows', () async {
      // 16 to 20: lines going to different locations. The wizard record
      // already exists; `action_done` re-runs the put in pack.
      respond = (payload) {
        switch ('${payload['model']}.${payload['method']}') {
          case 'stock.picking.action_put_in_pack':
            return {
              'type': 'ir.actions.act_window',
              'res_model': 'stock.package.destination',
              'res_id': 44,
              'target': 'new',
              'context': {'lang': 'en_US'},
            };
          case 'stock.package.destination.action_done':
            return [8];
          case 'stock.quant.package.read':
            return [
              {'id': 8, 'name': 'PACK8'},
            ];
        }
        return null;
      };

      final result = await run(major: 17);

      expect(result.packed, isTrue);
      expect(result.message, 'Put in pack PACK8');
      final answer = calls.firstWhere(
        (c) => c['model'] == 'stock.package.destination',
      );
      expect(answer['method'], 'action_done');
      expect(answer['args'], [
        [44],
      ]);
      // It is not created again: the server made it.
      expect(calls.where((c) => c['method'] == 'create'), isEmpty);
    });

    test('the delivery package chooser (16 to 18) is made from the action and '
        'confirmed', () async {
      respond = (payload) {
        switch ('${payload['model']}.${payload['method']}') {
          case 'stock.picking.action_put_in_pack':
            return {
              'type': 'ir.actions.act_window',
              'res_model': 'choose.delivery.package',
              'name': 'Choose delivery package',
              'context': {
                'default_picking_id': 5,
                'batch_pack': false,
                'current_package_carrier_type': 'fixed',
              },
            };
          case 'choose.delivery.package.create':
            return 61;
          case 'choose.delivery.package.action_put_in_pack':
            return [9];
        }
        return null;
      };

      final result = await run(major: 18);

      expect(result.packed, isTrue);
      final create = calls.firstWhere((c) => c['method'] == 'create');
      // The fields start from the action's own defaults.
      expect(contextOf(create)['default_picking_id'], 5);
      final confirm = calls.firstWhere(
        (c) =>
            c['model'] == 'choose.delivery.package' &&
            c['method'] == 'action_put_in_pack',
      );
      expect(confirm['args'], [
        [61],
      ]);
      expect(contextOf(confirm)['batch_pack'], false);
    });

    test('the Put in Pack dialog (19 and 20) is made and confirmed', () async {
      respond = (payload) {
        switch ('${payload['model']}.${payload['method']}') {
          case 'stock.picking.action_put_in_pack':
            return {
              'type': 'ir.actions.act_window',
              'res_model': 'stock.put.in.pack',
              'context': {
                'all_move_line_ids': [3, 4],
                'default_move_line_ids': [3, 4],
                'default_location_dest_id': 9,
                'picking_ids': [5],
              },
            };
          case 'stock.put.in.pack.create':
            return [70];
          case 'stock.put.in.pack.action_put_in_pack':
            return [12];
        }
        return null;
      };

      final result = await run(major: 20);

      expect(result.packed, isTrue);
      final create = calls.firstWhere((c) => c['method'] == 'create');
      expect(contextOf(create)['default_move_line_ids'], [3, 4]);
      final confirm = calls.firstWhere(
        (c) =>
            c['model'] == 'stock.put.in.pack' &&
            c['method'] == 'action_put_in_pack',
      );
      // A `create` answered with [id] is read as the id.
      expect(confirm['args'], [
        [70],
      ]);
      // The wizard needs the lines it was opened for.
      expect(contextOf(confirm)['all_move_line_ids'], [3, 4]);
    });

    test('a wizard that answers with nothing has done its work', () async {
      respond = (payload) {
        if (payload['method'] == 'action_put_in_pack' &&
            payload['model'] == 'stock.picking') {
          return {
            'type': 'ir.actions.act_window',
            'res_model': 'stock.put.in.pack',
            'context': {},
          };
        }
        if (payload['method'] == 'create') return 70;
        return null;
      };

      final result = await run();

      expect(result.packed, isTrue);
    });

    test('one wizard can raise the next', () async {
      var destination = true;
      respond = (payload) {
        switch ('${payload['model']}.${payload['method']}') {
          case 'stock.picking.action_put_in_pack':
            return {
              'type': 'ir.actions.act_window',
              'res_model': 'stock.package.destination',
              'res_id': 44,
            };
          case 'stock.package.destination.action_done':
            destination = false;
            return {
              'type': 'ir.actions.act_window',
              'res_model': 'stock.put.in.pack',
              'context': {
                'default_move_line_ids': [3],
              },
            };
          case 'stock.put.in.pack.create':
            return 70;
          case 'stock.put.in.pack.action_put_in_pack':
            return [12];
        }
        return null;
      };

      final result = await run();

      expect(destination, isFalse);
      expect(result.packed, isTrue);
    });

    test(
      'a wizard this app has no answer for is reported, not claimed done',
      () async {
        respond = (_) => {
          'type': 'ir.actions.act_window',
          'res_model': 'some.other.wizard',
          'name': 'Pick something',
        };

        final result = await run();

        expect(result.packed, isFalse);
        expect(result.message, contains('Pick something'));
        expect(result.message, contains('Odoo'));
      },
    );

    test('a chain of wizards that never ends is stopped', () async {
      respond = (payload) {
        if (payload['method'] == 'create') return 70;
        return {
          'type': 'ir.actions.act_window',
          'res_model': 'stock.put.in.pack',
          'context': {},
        };
      };

      final result = await run();

      expect(result.packed, isFalse);
      expect(result.message, contains('could not be completed'));
      expect(calls.length, lessThan(20));
    });
  });
}
