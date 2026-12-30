import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/core/utils/base64_utils.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/operations/models/manufacturing_item.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/profile/providers/profile_provider.dart';

/// Odoo 20 sends binary fields as `{content, size, filename?}` instead of a
/// base64 string, and `hr` no longer declares its employee-backed user fields
/// `related`. Both verified in the Odoo 19 and 20 sources.
void main() {
  // Long enough to pass the "this is image data, not a size label" test.
  final base64Image = 'iVBORw0KGgo' * 20;

  group('binaryFieldBase64', () {
    test('passes a base64 string through, as Odoo 16 to 19 send it', () {
      expect(binaryFieldBase64(base64Image), base64Image);
    });

    test('takes the content out of the map Odoo 20 sends', () {
      expect(
        binaryFieldBase64({
          'content': base64Image,
          'size': 1234,
          'filename': 'avatar.png',
        }),
        base64Image,
      );
    });

    test('has nothing for a map with no content, as web_read answers', () {
      expect(binaryFieldBase64({'size': 1234, 'checksum': 'abc'}), isNull);
    });

    test('has nothing for an unset field, however Odoo says so', () {
      expect(binaryFieldBase64(false), isNull);
      expect(binaryFieldBase64(null), isNull);
      expect(binaryFieldBase64(''), isNull);
      expect(binaryFieldBase64('false'), isNull);
      expect(binaryFieldBase64({'content': false}), isNull);
    });
  });

  group('item images', () {
    Map<String, dynamic> quant(Object? image) => {
          'id': 9,
          'product_id': [11, 'Office Lamp'],
          'location_id': [8, 'WH/Stock'],
          'inventory_quantity': 2,
          'quantity': 4,
          'image_1920': image,
        };

    Map<String, dynamic> line(Object? image) => {
          'id': 3,
          'product_id': [11, 'Office Lamp'],
          'quantity': 5,
          'picked': true,
          'location_dest_id': [8, 'WH/Stock'],
          'image_1920': image,
        };

    test('a quant keeps an Odoo 19 base64 image', () {
      expect(InventoryItem.fromOdoo(quant(base64Image)).image, base64Image);
    });

    test('a quant gets its image out of the Odoo 20 map', () {
      expect(
        InventoryItem.fromOdoo(quant({'content': base64Image, 'size': 9})).image,
        base64Image,
      );
    });

    test('a move line gets its image out of the Odoo 20 map', () {
      expect(
        InventoryItem.fromMoveLine(line({'content': base64Image, 'size': 9}))
            .image,
        base64Image,
      );
    });

    test('a size label or a content-less map is not an image', () {
      expect(InventoryItem.fromOdoo(quant('12.3 Kb')).image, isNull);
      expect(
        InventoryItem.fromOdoo(quant({'size': 9, 'checksum': 'abc'})).image,
        isNull,
      );
      expect(InventoryItem.fromOdoo(quant(false)).image, isNull);
    });

    test('a listed quant gets its image out of the Odoo 20 map', () {
      final quantRow = {
        'id': 1,
        'product_id': [11, 'Office Lamp'],
        'location_id': [8, 'WH/Stock'],
        'quantity': 3,
        'lot_id': false,
        'package_id': false,
        'image_1920': {'content': base64Image, 'size': 9},
      };

      expect(StockQuant.fromJson(quantRow).image, base64Image);
    });
  });

  group('employee-backed user fields', () {
    final provider = ProfileProvider();

    test('Odoo 19 declares them related through employee_id', () {
      expect(
        provider.isEmployeeBacked({
          'type': 'char',
          'related': 'employee_id.work_phone',
        }),
        isTrue,
      );
    });

    test('some releases send the related path as a list of segments', () {
      expect(
        provider.isEmployeeBacked({
          'type': 'char',
          'related': ['employee_id', 'work_phone'],
        }),
        isTrue,
      );
    });

    test('Odoo 20 declares them computed, depending on employee_id', () {
      expect(
        provider.isEmployeeBacked({
          'type': 'char',
          'depends': ['employee_id.work_phone'],
        }),
        isTrue,
      );
    });

    test('a field partner-delegated or plain is not employee-backed', () {
      expect(
        provider.isEmployeeBacked({
          'type': 'char',
          'related': 'partner_id.phone',
        }),
        isFalse,
      );
      expect(
        provider.isEmployeeBacked({
          'type': 'char',
          'depends': ['partner_id.phone'],
        }),
        isFalse,
      );
      expect(provider.isEmployeeBacked({'type': 'char'}), isFalse);
      expect(provider.isEmployeeBacked(null), isFalse);
    });
  });

  group('fields a user may write on their own record', () {
    test('Odoo 19 keeps action_id; Odoo 20 dropped it', () {
      expect(const OdooCompat(19).userSelfWritableFields, contains('action_id'));
      expect(
        const OdooCompat(20).userSelfWritableFields,
        isNot(contains('action_id')),
      );
    });

    test('Odoo 20 can write phone, as 19 can', () {
      expect(const OdooCompat(20).userSelfWritableFields, contains('phone'));
      expect(const OdooCompat(18).userSelfWritableFields, isNot(contains('phone')));
    });
  });

  group('tracking, which Odoo 20 sends as false for an untracked product', () {
    test('false, empty and missing all mean no tracking', () {
      expect(OdooCompat.normalizeTracking(false), 'none');
      expect(OdooCompat.normalizeTracking(null), 'none');
      expect(OdooCompat.normalizeTracking(''), 'none');
    });

    test('lot and serial pass through, and so does the old none', () {
      expect(OdooCompat.normalizeTracking('lot'), 'lot');
      expect(OdooCompat.normalizeTracking('serial'), 'serial');
      expect(OdooCompat.normalizeTracking('none'), 'none');
    });

    // The Count Inventory screen failed to load with "type 'bool' is not a
    // subtype of type 'String?' in type cast" on exactly this row.
    test('a quant of an untracked product, as Odoo 20 sends it, loads', () {
      final item = InventoryItem.fromOdoo({
        'id': 9,
        'product_id': [11, '[FURN_8888] Office Lamp'],
        'location_id': [8, 'WH/Stock'],
        'inventory_quantity': 2,
        'quantity': 4,
        'tracking': false,
        'lot_id': false,
        'product_reference_code': false,
        'image_1920': false,
      });

      expect(item.tracking, 'none');
      expect(item.barcode, isNull);
      expect(item.lotId, isNull);
    });

    test('a tracked quant keeps its tracking', () {
      final item = InventoryItem.fromOdoo({
        'id': 9,
        'product_id': [11, 'Office Lamp'],
        'location_id': [8, 'WH/Stock'],
        'tracking': 'serial',
      });

      expect(item.tracking, 'serial');
    });

    test('a row that did not read the field says nothing about it', () {
      final item = InventoryItem.fromOdoo({
        'id': 9,
        'product_id': [11, 'Office Lamp'],
        'location_id': [8, 'WH/Stock'],
      });

      expect(item.tracking, isNull);
    });

    test('a reference code Odoo has is kept', () {
      final item = InventoryItem.fromOdoo({
        'id': 9,
        'product_id': [11, 'Office Lamp'],
        'location_id': [8, 'WH/Stock'],
        'product_reference_code': 'FURN_8888',
      });

      expect(item.barcode, 'FURN_8888');
    });

    test('a move line of an untracked product loads, with no code or barcode',
        () {
      final item = InventoryItem.fromMoveLine({
        'id': 3,
        'product_id': [11, 'Office Lamp'],
        'quantity': 5,
        'picked': true,
        'location_dest_id': [8, 'WH/Stock'],
        'tracking': false,
        'product_reference_code': false,
      });

      expect(item.tracking, 'none');
      expect(item.barcode, isNull);
    });

    test('a demand row of an untracked product loads', () {
      final item = InventoryItem.fromMove({
        'id': 7,
        'product_id': [11, 'Office Lamp'],
        'product_uom_qty': 50,
        'has_tracking': false,
        'location_dest_id': [8, 'WH/Stock'],
      });

      expect(item.tracking, 'none');
    });

    test('a component of an untracked product loads', () {
      final item = ManufacturingItem.fromJson({
        'id': 1,
        'product_id': [11, 'Office Lamp'],
        'product_uom_qty': 2,
        'quantity': 0,
        'has_tracking': false,
        'bom_line_id': false,
      });

      expect(item.tracking, 'none');
    });
  });
}
