import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/barcode_nomenclature.dart';
import 'package:mobo_barcode/core/odoo/barcode_parser.dart';

/// Rules copied verbatim from `barcodes_gs1_nomenclature/data/barcodes_gs1_rules.xml`.
///
/// The file is byte-identical on Odoo 16, 17 and 18, and differs on 19 only in
/// two `associated_uom_id` external ids — no pattern, type or content type
/// changed — so one fixture covers all four releases.
BarcodeNomenclature _gs1Nomenclature({String? separator}) {
  const rules = [
    (100, 'package', r'(00)(\d{18})', 'identifier', false),
    (101, 'product', r'(01)(\d{14})', 'identifier', false),
    (102, 'product', r'(02)(\d{14})', 'identifier', false),
    (110, 'location_dest', r'(410)(\d{13})', 'identifier', false),
    (113, 'location_dest', r'(413)(\d{13})', 'identifier', false),
    (114, 'location', r'(414)(\d{13})', 'identifier', false),
    (125, 'lot', r'(10)([!"%-/0-9:-?A-Z_a-z]{0,20})', 'alpha', false),
    (126, 'lot', r'(21)([!"%-/0-9:-?A-Z_a-z]{0,20})', 'alpha', false),
    (137, 'pack_date', r'(13)(\d{6})', 'date', false),
    (138, 'use_date', r'(15)(\d{6})', 'date', false),
    (139, 'expiration_date', r'(17)(\d{6})', 'date', false),
    (300, 'quantity', r'(30)(\d{0,8})', 'measure', false),
    (305, 'quantity', r'(37)(\d{0,8})', 'measure', false),
    (310, 'quantity', r'(310[0-5])(\d{6})', 'measure', true),
    (311, 'quantity', r'(311[0-5])(\d{6})', 'measure', true),
    (500, 'package_type', r'(91)([!"%-/0-9:-?A-Z_a-z]{0,90})', 'alpha', false),
  ];

  return BarcodeNomenclature(
    id: 2,
    name: 'GS1',
    upcEanConv: 'always',
    isGs1: true,
    gs1SeparatorFnc1: separator,
    rules: [
      for (final (sequence, type, pattern, contentType, decimal) in rules)
        BarcodeRule(
          id: sequence,
          name: type,
          sequence: sequence,
          type: type,
          encoding: 'gs1-128',
          pattern: pattern,
          alias: '0',
          gs1ContentType: contentType,
          gs1DecimalUsage: decimal,
        ),
    ],
  );
}

/// The default nomenclature Odoo ships for non-GS1 databases, trimmed to the
/// rules the tests exercise.
BarcodeNomenclature _classicNomenclature() {
  return const BarcodeNomenclature(
    id: 1,
    name: 'Default Nomenclature',
    upcEanConv: 'always',
    isGs1: false,
    gs1SeparatorFnc1: null,
    rules: [
      BarcodeRule(
        id: 1,
        name: 'Priced Weighted Barcodes 3 Decimals',
        sequence: 100,
        type: 'weight',
        encoding: 'ean13',
        pattern: '21.....{NNDDD}',
        alias: '0',
      ),
      BarcodeRule(
        id: 2,
        name: 'Product Barcodes',
        sequence: 999,
        type: 'product',
        encoding: 'any',
        pattern: '.*',
        alias: '0',
      ),
    ],
  );
}

void main() {
  group('check digit', () {
    final parser = BarcodeParser(nomenclature: _gs1Nomenclature());

    test('matches the digit printed on real GTINs', () {
      // 18-digit form the GS1 identifier rule validates against.
      expect(parser.getBarcodeCheckDigit('000094019097685457'), 7);
      expect(parser.getBarcodeCheckDigit('000000000000000000'), 0);
    });

    test('validates EAN-13, EAN-8 and UPC-A encodings', () {
      expect(parser.checkEncoding('5449000096241', 'ean13'), isTrue);
      expect(parser.checkEncoding('5449000096242', 'ean13'), isFalse);
      expect(parser.checkEncoding('96385074', 'ean8'), isTrue);
      expect(parser.checkEncoding('012345678905', 'upca'), isTrue);
      expect(parser.checkEncoding('anything', 'any'), isTrue);
    });

    test('does not throw on an empty barcode', () {
      expect(parser.getBarcodeCheckDigit(''), 0);
      expect(parser.checkEncoding('', 'ean13'), isFalse);
    });
  });

  group('gs1DateToDate', () {
    final parser = BarcodeParser(nomenclature: _gs1Nomenclature());

    test('reads a YYMMDD date', () {
      final date = parser.gs1DateToDate('151020');
      expect(date.year, 2015);
      expect(date.month, 10);
      expect(date.day, 20);
    });

    test('treats a zero day as the last day of the month', () {
      final march = parser.gs1DateToDate('520300');
      expect(march.year, 2052);
      expect(march.month, 3);
      expect(march.day, 31);

      final leapFebruary = parser.gs1DateToDate('200200');
      expect(leapFebruary.year, 2020);
      expect(leapFebruary.month, 2);
      expect(leapFebruary.day, 29);
    });
  });

  group('gs1DecomposeExtended', () {
    final parser = BarcodeParser(nomenclature: _gs1Nomenclature());

    test('splits a GTIN, lot, weight and best-before label', () {
      // (01)94019097685457(10)33650100138(3102)002004(15)131018
      const code128 =
          '01940190976854571033650100138${kFnc1Char}310200200415131018';
      final result = parser.gs1DecomposeExtended(code128);

      expect(result.length, 4);

      expect(result[0].ai, '01');
      expect(result[0].type, 'product');
      expect(result[0].stringValue, '94019097685457');

      expect(result[1].ai, '10');
      expect(result[1].type, 'lot');
      expect(result[1].stringValue, '33650100138');

      expect(result[2].ai, '3102');
      expect(result[2].type, 'quantity');
      expect(result[2].numericValue, closeTo(20.04, 1e-9));

      expect(result[3].ai, '15');
      expect(result[3].type, 'use_date');
      final bestBefore = result[3].value as DateTime;
      expect(bestBefore.year, 2013);
      expect(bestBefore.month, 10);
      expect(bestBefore.day, 18);
    });

    test('gives the same result however the separators are placed', () {
      // (01)94019097685457(30)17(13)170119
      final variants = [
        '0194019097685457300000001713170119',
        '${kFnc1Char}0194019097685457300000001713170119',
        '01940190976854573017${kFnc1Char}13170119',
      ];

      for (final barcode in variants) {
        final result = parser.gs1DecomposeExtended(barcode);
        expect(result.length, 3, reason: barcode);

        expect(result[0].ai, '01');
        expect(result[1].ai, '30');
        expect(result[1].numericValue, 17);
        expect(result[2].ai, '13');

        final packDate = result[2].value as DateTime;
        expect(packDate.year, 2017);
        expect(packDate.month, 1);
        expect(packDate.day, 19);
      }
    });

    test('rejects an identifier whose check digit is wrong', () {
      // Last digit of the GTIN changed from 7 to 8.
      expect(
        () => parser.gs1DecomposeExtended('0194019097685458'),
        throwsA(isA<Gs1BarcodeError>()),
      );
    });

    test('rejects a barcode no rule can consume', () {
      expect(
        () => parser.gs1DecomposeExtended('99XXXX'),
        throwsA(isA<Gs1BarcodeError>()),
      );
    });
  });

  group('alternative FNC1 separator', () {
    test('a "#" separator is only honoured when the nomenclature declares it',
        () {
      // (21)12345(15)090101(17)100101
      const code128 = '2112345#1509010117100101';

      final withoutSeparator = BarcodeParser(nomenclature: _gs1Nomenclature());
      expect(
        () => withoutSeparator.gs1DecomposeExtended(code128),
        throwsA(isA<Gs1BarcodeError>()),
      );

      final withSeparator =
          BarcodeParser(nomenclature: _gs1Nomenclature(separator: '#'));
      final result = withSeparator.gs1DecomposeExtended(code128);
      expect(result.length, 3);
      expect(result[0].ai, '21');
      expect(result[0].stringValue, '12345');
      expect(result[1].ai, '15');
      expect(result[2].ai, '17');
    });

    test('the shipped default separator regex is applied', () {
      final parser = BarcodeParser(
        nomenclature: _gs1Nomenclature(separator: r'(Alt029|#|\x1D)'),
      );
      final result =
          parser.gs1DecomposeExtended('01940190976854571033650100138#15131018');
      expect(result.length, 3);
      expect(result[1].stringValue, '33650100138');
      expect(result[2].ai, '15');
    });
  });

  group('parse', () {
    test('never throws on an undecodable GS1 barcode', () {
      final parser = BarcodeParser(nomenclature: _gs1Nomenclature());
      final result = parser.parse('SOMETHING-ELSE');
      expect(result.single.type, 'error');
      expect(result.single.code, 'SOMETHING-ELSE');
    });

    test('a plain barcode with no nomenclature comes back unmatched', () {
      final result = BarcodeParser().parse('12345');
      expect(result.single.type, 'error');
      expect(result.single.code, '12345');
    });

    test('an empty barcode yields nothing', () {
      expect(BarcodeParser(nomenclature: _gs1Nomenclature()).parse(''), isEmpty);
    });
  });

  group('classic nomenclature', () {
    final parser = BarcodeParser(nomenclature: _classicNomenclature());

    test('decodes a weighted-product barcode into a base code and a value', () {
      // 21 prefix, product 00001, 02.100 kg, EAN-13 check digit 9.
      final element = parser.parseBarcodeNomenclature('2100001021009');
      expect(element.type, 'weight');
      expect(element.numericValue, closeTo(2.1, 1e-9));
      // The payload is zeroed so the base code is what the product carries.
      expect(element.baseCode.substring(0, 7), '2100001');
    });

    test('falls back to the catch-all product rule', () {
      final element = parser.parseBarcodeNomenclature('SOMEPRODUCT');
      expect(element.type, 'product');
      expect(element.code, 'SOMEPRODUCT');
    });
  });
}
