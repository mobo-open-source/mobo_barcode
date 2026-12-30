import 'package:mobo_barcode/core/odoo/barcode_parser.dart';

/// What a database with Odoo's default GS1 nomenclature answers when the app
/// reads it: the company's nomenclature id, the field lists and the rules.
Object? gs1NomenclatureServer(Map<String, dynamic> payload) {
  const rules = [
    (100, 'package', r'(00)(\d{18})', 'identifier', false),
    (101, 'product', r'(01)(\d{14})', 'identifier', false),
    (102, 'product', r'(02)(\d{14})', 'identifier', false),
    (110, 'location_dest', r'(410)(\d{13})', 'identifier', false),
    (114, 'location', r'(414)(\d{13})', 'identifier', false),
    (125, 'lot', r'(10)([!"%-/0-9:-?A-Z_a-z]{0,20})', 'alpha', false),
    (126, 'lot', r'(21)([!"%-/0-9:-?A-Z_a-z]{0,20})', 'alpha', false),
    (137, 'pack_date', r'(13)(\d{6})', 'date', false),
    (138, 'use_date', r'(15)(\d{6})', 'date', false),
    (139, 'expiration_date', r'(17)(\d{6})', 'date', false),
    (300, 'quantity', r'(30)(\d{0,8})', 'measure', false),
    (305, 'quantity', r'(37)(\d{0,8})', 'measure', false),
    (310, 'quantity', r'(310[0-5])(\d{6})', 'measure', true),
    // Net volume, cubic feet — Odoo ships it with its unit of measure.
    (365, 'quantity', r'(365[0-5])(\d{6})', 'measure', true),
    (500, 'package_type', r'(91)([!"%-/0-9:-?A-Z_a-z]{0,90})', 'alpha', false),
  ];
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
        for (final (sequence, type, pattern, content, decimal) in rules)
          {
            'id': sequence,
            'name': type,
            'sequence': sequence,
            'type': type,
            'encoding': 'gs1-128',
            'pattern': pattern,
            'alias': '0',
            'gs1_content_type': content,
            'gs1_decimal_usage': decimal,
            'associated_uom_id': sequence == 365 ? [7, 'ft³'] : false,
          },
      ];
  }
  return null;
}

/// [body] with its GS1 check digit appended.
String withCheckDigit(String body) =>
    '$body${BarcodeParser().getBarcodeCheckDigit('${body}0')}';
