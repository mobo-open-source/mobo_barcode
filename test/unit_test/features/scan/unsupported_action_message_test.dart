import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/scan/services/main_menu_scan_service.dart';

/// A barcode the server understands comes back as an action, not a message. The
/// ones this app has no screen for used to read "Unknown barcode" — the
/// opposite of what happened — so the message now says what was recognised.
/// (Packages and lots have screens of their own now; see the package and lot
/// detail tests.)
void main() {
  String message(Map<String, dynamic> action, [String barcode = 'PACK0001']) =>
      MainMenuScanService.unsupportedActionMessage(action, barcode);

  test('a package answer with no package in it says it could not be opened', () {
    // A package with an id opens its details; this is the answer that names
    // none. Odoo 16 to 18 name the model stock.quant.package; 19 renamed it.
    for (final model in ['stock.quant.package', 'stock.package']) {
      final text = message({
        'name': 'Open package',
        'res_model': model,
        'type': 'ir.actions.act_window',
      });
      expect(text, 'PACK0001 is a package, but it could not be opened.');
    }
  });

  test('an Odoo 20 contact names the contact', () {
    final text = message({
      'name': 'Operations',
      'display_name': 'Azure Interior',
      'res_model': 'stock.picking',
      'type': 'ir.actions.act_window',
    }, 'CONTACT-9');

    expect(text, contains('Azure Interior has pending transfers'));
    expect(text, contains("Scan a transfer's reference instead"));
    expect(text, isNot(contains('Unknown barcode')));
  });

  test('a list of transfers without a contact still says what it is', () {
    final text = message({'res_model': 'stock.picking'}, 'X1');

    expect(text, startsWith('X1 opens a list of transfers'));
  });

  test("any other action is named from the server's own words", () {
    expect(
      message({'name': 'Stock Locations', 'res_model': 'stock.location'}, 'LOC-1'),
      'The server recognised LOC-1 as "Stock Locations", but this app cannot '
      'open it.',
    );
    // No name: the model stands in for it.
    expect(
      message({'res_model': 'res.partner'}, 'P1'),
      contains('"res.partner"'),
    );
    // Neither: still says it was recognised.
    expect(
      message({}, 'P1'),
      'The server recognised P1, but this app cannot open it.',
    );
  });

  test('a very long barcode (a GS1 label) is shortened, not dumped', () {
    final long = '01' * 40;
    final text = message({'res_model': 'stock.location'}, long);

    expect(text, contains('${long.substring(0, 40)}…'));
    expect(text, isNot(contains(long)));
  });
}
