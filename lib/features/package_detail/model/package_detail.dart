import '../../../shared/detail/detail_models.dart';

/// One quant inside a package — a row of the "Content" list on Odoo's package
/// form.
class PackageContent {
  const PackageContent({
    required this.id,
    required this.productName,
    required this.quantity,
    this.productId,
    this.lotName,
    this.uomName,
    this.nestedPackageName,
  });

  final int id;
  final String productName;
  final double quantity;
  final int? productId;
  final String? lotName;
  final String? uomName;

  /// The package this quant is actually in, when that is a package *inside*
  /// the one shown (Odoo 19 lists the contents of the packages within it too).
  final String? nestedPackageName;

  /// Builds a row from a `stock.quant` `read` row. [uomField] is the row's
  /// unit-of-measure key (`uom_id` on Odoo 20, `product_uom_id` before);
  /// [packageId] is the package being shown.
  factory PackageContent.fromQuant(
    Map<dynamic, dynamic> row, {
    required String uomField,
    required int packageId,
  }) {
    final quantity = row['quantity'];
    final inPackage = OdooValue.many2oneId(row['package_id']);
    return PackageContent(
      id: row['id'] as int,
      productName: OdooValue.many2oneName(row['product_id']) ?? '#${row['id']}',
      productId: OdooValue.many2oneId(row['product_id']),
      quantity: quantity is num ? quantity.toDouble() : 0,
      lotName: OdooValue.many2oneName(row['lot_id']),
      uomName: OdooValue.many2oneName(row[uomField]),
      nestedPackageName: inPackage != null && inPackage != packageId
          ? OdooValue.many2oneName(row['package_id'])
          : null,
    );
  }
}

/// What Odoo's package form (`stock.view_quant_package_form`, `stock.
/// stock_package_view_form` from Odoo 19) shows for one package: its reference
/// and type, where it is, who owns it, what it holds, and the transfers it took
/// part in.
class PackageDetail {
  const PackageDetail({
    required this.id,
    required this.name,
    this.packageTypeName,
    this.locationName,
    this.ownerName,
    this.companyName,
    this.containerName,
    this.packDate,
    this.contents = const [],
    this.contentCount = 0,
    this.transferCount = 0,
    this.transfers = const [],
  });

  final int id;
  final String name;
  final String? packageTypeName;
  final String? locationName;
  final String? ownerName;
  final String? companyName;

  /// The package this one sits in (Odoo 19 and later).
  final String? containerName;
  final DateTime? packDate;

  /// The first quants of the package, which can be fewer than [contentCount].
  final List<PackageContent> contents;

  /// How many quants the package holds in all.
  final int contentCount;

  /// How many transfers the package is in, which can be more than [transfers]
  /// holds.
  final int transferCount;
  final List<DetailTransfer> transfers;

  /// Builds a package from a `stock.quant.package` / `stock.package` `read`
  /// row. [contentCount] is how many quants the row names; [contents] are the
  /// ones read.
  factory PackageDetail.fromJson(
    Map<dynamic, dynamic> json, {
    List<PackageContent> contents = const [],
    int? contentCount,
    int transferCount = 0,
    List<DetailTransfer> transfers = const [],
  }) {
    return PackageDetail(
      id: json['id'] as int,
      name: OdooValue.text(json['name']) ?? '',
      packageTypeName: OdooValue.many2oneName(json['package_type_id']),
      locationName: OdooValue.many2oneName(json['location_id']),
      ownerName: OdooValue.many2oneName(json['owner_id']),
      companyName: OdooValue.many2oneName(json['company_id']),
      containerName: OdooValue.many2oneName(json['parent_package_id']),
      packDate: OdooValue.date(json['pack_date']),
      contents: contents,
      contentCount: contentCount ?? contents.length,
      transferCount: transferCount,
      transfers: transfers,
    );
  }
}
