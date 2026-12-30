import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';

/// A transfer's lines know the move they belong to. They did not — only an order's
/// loader added it — so nothing that needs the move of a line (assigning serial
/// numbers to it) could work on a transfer, however its tests built their items.
void main() {
  Map<String, dynamic> line(Object? move, {bool withKey = true}) => {
    'id': 41,
    'product_id': [11, '[CH] Chair'],
    'location_id': [4, 'WH/Stock'],
    'location_dest_id': [8, 'WH/Output'],
    'quantity': 2.0,
    'picked': true,
    'lot_id': false,
    'lot_name': false,
    if (withKey) 'move_id': move,
  };

  test('is read from [id, name], as read() sends it', () {
    expect(InventoryItem.fromMoveLine(line([300, 'WH/IN/00001: Chair'])).moveId, 300);
  });

  test('from a bare id, as read(load=False) sends it', () {
    expect(InventoryItem.fromMoveLine(line(300)).moveId, 300);
  });

  test('from a map', () {
    expect(InventoryItem.fromMoveLine(line({'id': 300, 'display_name': 'x'})).moveId, 300);
  });

  test('is null for a line with no move, which Odoo sends as false', () {
    expect(InventoryItem.fromMoveLine(line(false)).moveId, isNull);
  });

  test('and for a read that did not ask for it', () {
    expect(InventoryItem.fromMoveLine(line(null, withKey: false)).moveId, isNull);
  });

  test('a line is not a demand row because it has a move', () {
    final item = InventoryItem.fromMoveLine(line([300, 'x']));

    expect(item.moveLineId, 41);
    expect(item.isDemandOnly, isFalse);
  });

  test('a move with no line yet still is one', () {
    final demand = InventoryItem.fromMove({
      'id': 300,
      'product_id': [11, '[CH] Chair'],
      'location_dest_id': [8, 'WH/Output'],
      'product_uom_qty': 4.0,
    });

    expect(demand.moveId, 300);
    expect(demand.isDemandOnly, isTrue);
  });

  test('copyWith still sets it, as the order loader does', () {
    final item = InventoryItem.fromMoveLine(line(false)).copyWith(moveId: 7);

    expect(item.moveId, 7);
  });
}
