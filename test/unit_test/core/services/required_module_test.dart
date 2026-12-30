import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/barcode_access_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// The module a server must have for this app: Barcode (`stock_barcode`) on
/// Enterprise, Inventory (`stock`) on Community — asked of a stand-in for Odoo
/// that answers as each edition really does.
void main() {
  const versions = [16, 17, 18, 19, 20];

  /// What `web_enterprise` adds to the session info of an internal user.
  const enterpriseInfo = {
    'uid': 2,
    'server_version_info': [18, 0, 0, 'final', 0, ''],
    'support_url': 'https://www.odoo.com/help',
    'warning': 'user',
    'expiration_date': null,
  };

  /// Community's own session info: `support_url` too, but no warning.
  const communityInfo = {
    'uid': 2,
    'server_version_info': [18, 0, 0, 'final', 0, ''],
    'support_url': 'https://www.odoo.com/help',
  };

  /// The error Odoo answers for a model it does not have: a `KeyError` on 16
  /// to 18, a 404 from the read-only route on 19 and 20.
  OdooException missingModel(int major, String model) => OdooException(
        major >= 19
            ? {'code': 404, 'message': '404: Not Found'}
            : {
                'code': 200,
                'message': 'Odoo Server Error',
                'data': {'name': 'builtins.KeyError', 'message': "'$model'"},
              },
      );

  void serve({
    required int major,
    required bool enterprise,
    Set<String> models = const {},
  }) {
    BarcodeAccessService.sessionInfoCall =
        () async => enterprise ? enterpriseInfo : communityInfo;
    BarcodeAccessService.moduleProbeCall = (payload) async {
      final model = payload['model'] as String;
      expect(payload['method'], 'fields_get');
      if (!models.contains(model)) throw missingModel(major, model);
      return {'id': {'string': 'ID'}};
    };
  }

  final service = BarcodeAccessService();

  group('Enterprise needs Barcode', () {
    for (final v in versions) {
      test('Odoo $v with Barcode', () async {
        serve(
          major: v,
          enterprise: true,
          models: {'stock.picking', 'stock_barcode.cancel.operation'},
        );
        expect(await service.missingRequiredModule(), isNull);
      });

      test('Odoo $v without Barcode, Inventory alone is not enough', () async {
        serve(major: v, enterprise: true, models: {'stock.picking'});
        expect(await service.missingRequiredModule(), RequiredModule.barcode);
      });
    }
  });

  group('Community needs Inventory', () {
    for (final v in versions) {
      test('Odoo $v with Inventory', () async {
        serve(major: v, enterprise: false, models: {'stock.picking'});
        expect(await service.missingRequiredModule(), isNull);
      });

      test('Odoo $v without Inventory', () async {
        serve(major: v, enterprise: false);
        expect(await service.missingRequiredModule(), RequiredModule.inventory);
      });
    }
  });

  group('no answer turns nobody away', () {
    test('the network failing on the module question', () async {
      BarcodeAccessService.sessionInfoCall = () async => enterpriseInfo;
      BarcodeAccessService.moduleProbeCall =
          (_) async => throw const SocketException('unreachable');
      expect(await service.missingRequiredModule(), isNull);
    });

    test('the module question timing out', () async {
      BarcodeAccessService.sessionInfoCall = () async => communityInfo;
      BarcodeAccessService.moduleProbeCall =
          (_) async => throw TimeoutException('slow');
      expect(await service.missingRequiredModule(), isNull);
    });

    test('an expired session', () async {
      BarcodeAccessService.sessionInfoCall = () async => enterpriseInfo;
      BarcodeAccessService.moduleProbeCall =
          (_) async => throw OdooSessionExpiredException({'code': 100});
      expect(await service.missingRequiredModule(), isNull);
    });

    test('unreadable session info is taken for Community, then Inventory asked',
        () async {
      BarcodeAccessService.sessionInfoCall =
          () async => throw const SocketException('unreachable');
      final asked = <String>[];
      BarcodeAccessService.moduleProbeCall = (payload) async {
        asked.add(payload['model'] as String);
        return {'id': {'string': 'ID'}};
      };
      expect(await service.missingRequiredModule(), isNull);
      expect(asked, ['stock.picking']);
    });
  });

  test('the message names the module', () {
    expect(RequiredModule.barcode.message, contains('"Barcode"'));
    expect(RequiredModule.inventory.message, contains('"Inventory"'));
    expect(RequiredModule.barcode.technicalName, 'stock_barcode');
    expect(RequiredModule.inventory.technicalName, 'stock');
  });
}
