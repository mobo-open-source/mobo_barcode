import '../../../shared/detail/detail_models.dart';

/// What Odoo's lot form (`stock.view_production_lot_form`) shows for one lot:
/// the lot and its product, its quantity on hand and where it is, its expiry
/// dates when `product_expiry` is installed, its note, and the deliveries it has
/// left in.
class LotDetail {
  const LotDetail({
    required this.id,
    required this.name,
    this.productId,
    this.productName,
    this.productImage,
    this.reference,
    this.companyName,
    this.quantity,
    this.uomName,
    this.locationName,
    this.note,
    this.expirationDate,
    this.useDate,
    this.removalDate,
    this.alertDate,
    this.transferCount = 0,
    this.transfers = const [],
  });

  final int id;
  final String name;
  final int? productId;
  final String? productName;

  /// The product's picture, as base64 text; null when it has none.
  final String? productImage;

  /// The lot's own internal reference (`ref`), for when it differs from the
  /// manufacturer's lot number.
  final String? reference;
  final String? companyName;

  /// On-hand quantity across the internal locations Odoo counts, in [uomName].
  final double? quantity;
  final String? uomName;

  /// Where the lot is, when all of it is in one place (Odoo 17 and later; the
  /// server leaves it empty when it is spread over several locations).
  final String? locationName;

  /// The lot's description, as plain text.
  final String? note;

  /// `product_expiry` fields — null when the module is not installed or the
  /// date is not set.
  final DateTime? expirationDate;
  final DateTime? useDate;
  final DateTime? removalDate;
  final DateTime? alertDate;

  /// How many deliveries the lot has left in, which can be more than
  /// [transfers] holds.
  final int transferCount;
  final List<DetailTransfer> transfers;

  /// Builds a lot from a `stock.lot` `read` row.
  ///
  /// [uomField] names the row's unit-of-measure key, which is `uom_id` on
  /// Odoo 20 and `product_uom_id` before it. Every other key is read only if
  /// the row has it, because which of them exist depends on the Odoo version
  /// and the installed modules.
  factory LotDetail.fromJson(
    Map<dynamic, dynamic> json, {
    required String uomField,
    String? productImage,
    List<DetailTransfer> transfers = const [],
  }) {
    final quantity = json['product_qty'];
    final count = json['delivery_count'];
    return LotDetail(
      id: json['id'] as int,
      name: OdooValue.text(json['name']) ?? '',
      productId: OdooValue.many2oneId(json['product_id']),
      productName: OdooValue.many2oneName(json['product_id']),
      productImage: productImage,
      reference: OdooValue.text(json['ref']),
      companyName: OdooValue.many2oneName(json['company_id']),
      quantity: quantity is num ? quantity.toDouble() : null,
      uomName: OdooValue.many2oneName(json[uomField]),
      locationName: OdooValue.many2oneName(json['location_id']),
      note: OdooValue.plainText(json['note']),
      expirationDate: OdooValue.date(json['expiration_date']),
      useDate: OdooValue.date(json['use_date']),
      removalDate: OdooValue.date(json['removal_date']),
      alertDate: OdooValue.date(json['alert_date']),
      transferCount: count is int ? count : transfers.length,
      transfers: transfers,
    );
  }
}
