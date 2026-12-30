import 'scrap_form_parts.dart';
import '../../../../shared/widgets/forms/quantity_field.dart';

/// What the Scrap form holds that a scan can change: the product, its lots and the
/// quantity.
class ScrapEntry {
  final Map<String, dynamic>? product;
  final List<ScrapChip> lots;
  final double quantity;

  const ScrapEntry({this.product, this.lots = const [], this.quantity = 1});

  ScrapEntry copyWith({
    Map<String, dynamic>? product,
    List<ScrapChip>? lots,
    double? quantity,
  }) => ScrapEntry(
    product: product ?? this.product,
    lots: lots ?? this.lots,
    quantity: quantity ?? this.quantity,
  );
}

/// Reads a scanned code into the form the way `stock.scrap.on_barcode_scanned`
/// does (`stock_barcode/models/stock_scrap.py`, the same on 16 to 19):
///
/// * the product already chosen, scanned again, is one more of it;
/// * another product starts at one, with none of the last one's lots;
/// * a lot or serial number names its product: the lot already chosen, scanned
///   again, is one more; a different one starts at one — and, where several can be
///   chosen (Odoo 20's serial numbers), is added to those already chosen.
abstract final class ScrapScan {
  /// The form after scanning [result] — what
  /// [OperationsService.resolveScrapScan] answered — or null when the code was
  /// neither a product nor a lot of this order, so there is nothing to change.
  ///
  /// [serial] says the product is scrapped one unit per serial number, which a
  /// repeated scan does not add to.
  static ScrapEntry? apply(
    ScrapEntry entry,
    Map<String, dynamic> result, {
    required bool severalLots,
  }) {
    final kind = result['kind'];
    if (kind != 'product' && kind != 'lot') return null;

    final product = Map<String, dynamic>.from(result['product'] as Map);
    final sameProduct = entry.product?['id'] == product['id'];
    final serial = OdooTracking.isSerial(product['tracking']);
    double more() => serial ? entry.quantity : QuantityMath.step(entry.quantity, 1);

    if (kind == 'product') {
      return sameProduct
          ? entry.copyWith(quantity: more())
          : ScrapEntry(product: product);
    }

    final lot = Map<String, dynamic>.from(result['lot'] as Map);
    final chip = ScrapChip(lot['id'] as int, '${lot['name']}');
    if (!sameProduct) return ScrapEntry(product: product, lots: [chip]);

    final chosen = entry.lots.any((l) => l.id == chip.id);
    if (severalLots) {
      return chosen ? entry : entry.copyWith(lots: [...entry.lots, chip]);
    }
    return chosen
        ? entry.copyWith(quantity: more())
        : entry.copyWith(lots: [chip], quantity: 1);
  }
}

/// Tracking, as a product row spells it.
abstract final class OdooTracking {
  static bool isSerial(Object? tracking) => tracking == 'serial';
}
