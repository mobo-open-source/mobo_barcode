import '../../../core/utils/base64_utils.dart';
import '../../../shared/detail/detail_models.dart';

/// A lot or serial number of the product, as listed on its details.
class ProductLot {
  const ProductLot({required this.id, required this.name, this.quantity});

  final int id;
  final String name;

  /// On hand, in the product's unit; null when the server did not say.
  final double? quantity;

  factory ProductLot.fromJson(Map<dynamic, dynamic> row) {
    final quantity = row['product_qty'];
    return ProductLot(
      id: row['id'] as int,
      name: OdooValue.text(row['name']) ?? '#${row['id']}',
      quantity: quantity is num ? quantity.toDouble() : null,
    );
  }
}

/// What Odoo's product form shows for one product, as far as a warehouse
/// operator needs it: what it is, how it is tracked, how much is on hand and
/// coming, what it costs, and its lots.
///
/// Which fields a server has depends on its release (`detailed_type` is 16 and
/// 17, `is_storable` is 18 and later) and on the user's groups (the prices),
/// so every field here may be null.
class ProductDetail {
  const ProductDetail({
    required this.id,
    required this.name,
    this.code,
    this.barcode,
    this.image,
    this.categoryName,
    this.uomName,
    this.typeLabel,
    this.trackingLabel,
    this.tracking,
    this.isStorable = false,
    this.archived = false,
    this.onHand,
    this.free,
    this.incoming,
    this.outgoing,
    this.forecast,
    this.salesPrice,
    this.cost,
    this.currencyName,
    this.weight,
    this.volume,
    this.companyName,
    this.responsibleName,
    this.note,
    this.lots,
    this.lotCount = 0,
  });

  final int id;

  /// The product's name, without its `[code]`.
  final String name;

  /// Internal reference (`default_code`).
  final String? code;
  final String? barcode;

  /// The product's picture, as base64 text; null when it has none.
  final String? image;
  final String? categoryName;
  final String? uomName;

  /// "Goods", "Storable Product"… — Odoo's own label for the product type, from
  /// the server so it matches the release and the language.
  final String? typeLabel;

  /// "By Lots", "By Unique Serial Number"… — likewise from the server.
  final String? trackingLabel;

  /// `none`, `lot` or `serial`; null when the server has no tracking field.
  final String? tracking;

  /// Whether stock of the product is kept at all. Odoo 18 and later say so with
  /// `is_storable`; 16 and 17 with a product type of `product`.
  final bool isStorable;
  final bool archived;

  final double? onHand;
  final double? free;
  final double? incoming;
  final double? outgoing;
  final double? forecast;

  /// Prices, when the user may see them.
  final double? salesPrice;
  final double? cost;
  final String? currencyName;

  /// Already worded with their unit — "0.5 kg", "0.002 m³".
  final String? weight;
  final String? volume;
  final String? companyName;
  final String? responsibleName;

  /// The product's internal notes, as plain text.
  final String? note;

  /// The first lots of a tracked product; null when the product is not tracked
  /// by lot or serial, or its lots could not be read. Empty means it has none.
  final List<ProductLot>? lots;

  /// How many lots the product has in all, which can be more than [lots] holds.
  final int lotCount;

  /// Whether the product is tracked by lot or by serial number.
  bool get isTracked => tracking == 'lot' || tracking == 'serial';

  /// Builds a product from a `product.product` `read` row.
  ///
  /// [typeField] is the row's product-type key (`detailed_type` on 16 and 17,
  /// `type` after); [selectionLabels] maps a selection field's name to
  /// `{value: label}` as the server's `fields_get` gave it. Every key is read
  /// only if the row has it.
  factory ProductDetail.fromJson(
    Map<dynamic, dynamic> json, {
    required String typeField,
    Map<String, Map<String, String>> selectionLabels = const {},
    List<ProductLot>? lots,
    int lotCount = 0,
  }) {
    double? number(String key) {
      final value = json[key];
      return value is num ? value.toDouble() : null;
    }

    /// "0.5 kg": the number with its unit label, or null when it is unset or 0.
    String? measured(String valueKey, String unitKey) {
      final value = number(valueKey);
      if (value == null || value == 0) return null;
      final text = value == value.roundToDouble()
          ? value.toInt().toString()
          : value.toString();
      return [text, OdooValue.text(json[unitKey])].whereType<String>().join(' ');
    }

    String? label(String field) {
      final value = json[field];
      if (value is! String) return null;
      return selectionLabels[field]?[value];
    }

    final tracking = json['tracking'];
    final type = json[typeField];
    final isStorable = json.containsKey('is_storable')
        ? json['is_storable'] == true
        : type == 'product';

    // Odoo names a product "[CODE] Name"; the code has a line of its own.
    final displayName = OdooValue.text(json['display_name']);
    final name = OdooValue.text(json['name']) ??
        displayName?.replaceAll(RegExp(r'^\[.*?\]\s*'), '') ??
        '#${json['id']}';

    return ProductDetail(
      id: json['id'] as int,
      name: name,
      code: OdooValue.text(json['default_code']),
      barcode: OdooValue.text(json['barcode']),
      image: binaryFieldBase64(json['image_256']),
      categoryName: OdooValue.many2oneName(json['categ_id']),
      uomName: OdooValue.many2oneName(json['uom_id']),
      typeLabel: label(typeField),
      trackingLabel: label('tracking'),
      tracking: tracking is String ? tracking : null,
      isStorable: isStorable,
      archived: json['active'] == false,
      onHand: number('qty_available'),
      free: number('free_qty'),
      incoming: number('incoming_qty'),
      outgoing: number('outgoing_qty'),
      forecast: number('virtual_available'),
      salesPrice: number('list_price'),
      cost: number('standard_price'),
      currencyName: OdooValue.many2oneName(json['currency_id']),
      weight: measured('weight', 'weight_uom_name'),
      volume: measured('volume', 'volume_uom_name'),
      companyName: OdooValue.many2oneName(json['company_id']),
      responsibleName: OdooValue.many2oneName(json['responsible_id']),
      note: OdooValue.plainText(json['description']),
      lots: lots,
      lotCount: lotCount,
    );
  }
}
