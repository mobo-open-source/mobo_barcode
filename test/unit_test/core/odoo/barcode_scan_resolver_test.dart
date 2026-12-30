import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/count/services/barcode_scan_resolver.dart';

void main() {
  group('BarcodeScanResolver.resolveProductSearchTerm', () {
    // These run without a live Odoo session (no plugins registered in a bare
    // unit test), so `resolve()` cannot reach a server. What matters here is
    // that a lookup failure degrades to the raw scanned text rather than
    // throwing or returning something empty — the "scan to add a product"
    // bottom sheets fall back to their existing plain-text search on exactly
    // this return value, and a thrown exception there would crash the sheet
    // instead of just not finding a match.
    test('falls back to the raw scan when nothing can be resolved', () async {
      final term = await BarcodeScanResolver.resolveProductSearchTerm('12345');
      expect(term, '12345');
    });

    test('falls back to the raw scan for a GS1-looking string too', () async {
      const gs1Like = '01940190976854573102000150';
      final term = await BarcodeScanResolver.resolveProductSearchTerm(gs1Like);
      expect(term, gs1Like);
    });

    test('never throws for an empty scan', () async {
      final term = await BarcodeScanResolver.resolveProductSearchTerm('');
      expect(term, '');
    });
  });
}
