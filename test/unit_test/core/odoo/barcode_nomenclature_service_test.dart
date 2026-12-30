import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/barcode_nomenclature.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';

/// Loading the company's nomenclature must survive a bad moment. It decides
/// whether a scan is read as GS1 at all, so a read that failed once and was
/// remembered as "no nomenclature" turned every GS1 label into a literal string
/// that matched nothing — "invalid barcode" until the app was restarted.
void main() {
  late List<Map<String, dynamic>> calls;
  late Object? Function(Map<String, dynamic> payload) respond;

  /// What a GS1 database answers, field by field.
  Object? gs1Server(Map<String, dynamic> payload) {
    switch ('${payload['model']}.${payload['method']}') {
      case 'res.company.read':
        return [
          {
            'id': 1,
            'nomenclature_id': [2, 'Default GS1 Nomenclature'],
          },
        ];
      case 'barcode.nomenclature.fields_get':
        return {
          'name': {'type': 'char'},
          'upc_ean_conv': {'type': 'selection'},
          'is_gs1_nomenclature': {'type': 'boolean'},
          'gs1_separator_fnc1': {'type': 'char'},
        };
      case 'barcode.rule.fields_get':
        return {
          'name': {'type': 'char'},
          'gs1_content_type': {'type': 'selection'},
          'gs1_decimal_usage': {'type': 'boolean'},
          'associated_uom_id': {'type': 'many2one'},
        };
      case 'barcode.nomenclature.read':
        return [
          {
            'id': 2,
            'name': 'Default GS1 Nomenclature',
            'upc_ean_conv': 'always',
            'is_gs1_nomenclature': true,
            'gs1_separator_fnc1': r'(Alt029|#|\x1D)',
          },
        ];
      case 'barcode.rule.search_read':
        return [
          {
            'id': 101,
            'name': 'GTIN',
            'sequence': 101,
            'type': 'product',
            'encoding': 'gs1-128',
            'pattern': r'(01)(\d{14})',
            'alias': '0',
            'gs1_content_type': 'identifier',
            'gs1_decimal_usage': false,
            'associated_uom_id': false,
          },
        ];
    }
    return null;
  }

  setUp(() {
    BarcodeNomenclatureService.invalidate();
    calls = [];
    respond = gs1Server;
    BarcodeNomenclatureService.activeCompanyId = () async => 1;
    BarcodeNomenclatureService.callKw = (payload) async {
      calls.add(payload);
      final answer = respond(payload);
      if (answer is Exception) throw answer;
      return answer;
    };
  });

  tearDown(() {
    BarcodeNomenclatureService.invalidate();
    BarcodeNomenclatureService.callKw = OdooSessionManager.callKwWithCompany;
  });

  test('reads the company\'s GS1 nomenclature and its rules', () async {
    final nomenclature = await BarcodeNomenclatureService.current();

    expect(nomenclature, isNotNull);
    expect(nomenclature!.isGs1, isTrue);
    expect(nomenclature.gs1SeparatorFnc1, r'(Alt029|#|\x1D)');
    expect(nomenclature.rules.single.gs1ContentType, 'identifier');
  });

  test('asks for the GS1 fields only because the server has them', () async {
    await BarcodeNomenclatureService.current();

    final read = calls.firstWhere(
      (call) =>
          call['model'] == 'barcode.nomenclature' && call['method'] == 'read',
    );
    expect((read['args'] as List).last, contains('is_gs1_nomenclature'));
    final rules = calls.firstWhere(
      (call) =>
          call['model'] == 'barcode.rule' && call['method'] == 'search_read',
    );
    expect(rules['kwargs']['fields'], contains('gs1_content_type'));
  });

  test('a successful read is kept and not repeated', () async {
    await BarcodeNomenclatureService.current();
    final callsAfterFirst = calls.length;

    await BarcodeNomenclatureService.current();
    await BarcodeNomenclatureService.current();

    expect(calls.length, callsAfterFirst);
  });

  test(
    'a read that fails once is not remembered as "no nomenclature"',
    () async {
      var failing = true;
      respond = (payload) =>
          failing ? Exception('connection reset') : gs1Server(payload);

      expect(await BarcodeNomenclatureService.current(), isNull);

      failing = false;
      final retry = await BarcodeNomenclatureService.current();

      expect(retry, isNotNull);
      expect(retry!.isGs1, isTrue);
    },
  );

  test(
    'a failure partway through does not leave a half-configured one',
    () async {
      // The nomenclature reads fine; the rules' fields cannot be listed.
      respond = (payload) {
        if (payload['model'] == 'barcode.rule' &&
            payload['method'] == 'fields_get') {
          return Exception('timeout');
        }
        return gs1Server(payload);
      };

      expect(await BarcodeNomenclatureService.current(), isNull);

      respond = gs1Server;
      final retry = await BarcodeNomenclatureService.current();

      expect(retry!.rules.single.gs1ContentType, 'identifier');
    },
  );

  test(
    'a field list that cannot be read is a failure, not "base fields only"',
    () async {
      respond = (payload) {
        if (payload['method'] == 'fields_get') return Exception('offline');
        return gs1Server(payload);
      };

      expect(await BarcodeNomenclatureService.current(), isNull);
      // Nothing was read without the GS1 fields.
      expect(
        calls.where(
          (call) =>
              call['method'] == 'read' &&
              call['model'] == 'barcode.nomenclature',
        ),
        isEmpty,
      );
    },
  );

  test('a company with no nomenclature is remembered, briefly', () async {
    respond = (payload) => payload['model'] == 'res.company'
        ? [
            {'id': 1, 'nomenclature_id': false},
          ]
        : gs1Server(payload);

    expect(await BarcodeNomenclatureService.current(), isNull);
    final callsAfterFirst = calls.length;
    expect(await BarcodeNomenclatureService.current(), isNull);

    expect(calls.length, callsAfterFirst);
  });

  test('invalidate forgets a nomenclature, so a change is picked up', () async {
    await BarcodeNomenclatureService.current();
    final callsAfterFirst = calls.length;

    BarcodeNomenclatureService.invalidate();
    await BarcodeNomenclatureService.current();

    expect(calls.length, greaterThan(callsAfterFirst));
  });

  test('scans that arrive together share one read', () async {
    final results = await Future.wait([
      BarcodeNomenclatureService.current(),
      BarcodeNomenclatureService.current(),
      BarcodeNomenclatureService.current(),
    ]);

    expect(results.every((value) => value != null), isTrue);
    expect(calls.where((call) => call['model'] == 'res.company'), hasLength(1));
  });
}
