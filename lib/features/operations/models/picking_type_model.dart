/// Represents a `stock.picking.type` record from Odoo (e.g. Receipts, Delivery
/// Orders, Internal Transfers), including its default source and destination
/// locations and the count of pending pickings.
class PickingType {
  /// The Odoo database ID of this operation type.
  final int id;

  /// The display name of the operation type.
  final String name;

  /// The operation code ('incoming', 'outgoing', or 'internal').
  final String code;

  /// The display order sequence for the operation type.
  final int sequence;

  /// The ID of the warehouse this operation type belongs to, if any.
  final int? warehouseId;

  /// The display name of the warehouse, if any.
  final String? warehouseName;

  /// The number of pending (ready/waiting) pickings of this type.
  final int count;

  /// An optional colour index used for UI differentiation.
  final int? color;

  /// The ID of the default source location for new pickings of this type.
  final int? defaultLocationSrcId;

  /// The display name of the default source location.
  final String? defaultLocationSrcName;

  /// The ID of the default destination location for new pickings of this type.
  final int? defaultLocationDestId;

  /// The display name of the default destination location.
  final String? defaultLocationDestName;

  const PickingType({
    required this.id,
    required this.name,
    required this.code,
    required this.sequence,
    this.warehouseId,
    this.warehouseName,
    this.count = 0,
    this.color,
    this.defaultLocationSrcId,
    this.defaultLocationSrcName,
    this.defaultLocationDestId,
    this.defaultLocationDestName,
  });

  /// Deserialises an Odoo `search_read` result map into a [PickingType].
  factory PickingType.fromJson(Map<String, dynamic> json) {
    int? warehouseId;
    String? warehouseName;

    final warehouseData = json['warehouse_id'];
    if (warehouseData is int) {
      warehouseId = warehouseData;
    } else if (warehouseData is List && warehouseData.isNotEmpty) {
      warehouseId = warehouseData[0] as int?;
      warehouseName = warehouseData.length > 1
          ? warehouseData[1] as String?
          : null;
    }

    return PickingType(
      id: json['id'] as int,
      name: json['name'] as String? ?? json['display_name'] as String? ?? '',
      code: json['code'] as String? ?? '',
      sequence: json['sequence'] as int? ?? 0,
      warehouseId: warehouseId,
      warehouseName: warehouseName,
      count: json['count'] as int? ?? 0,
      color: json['color'] as int?,
      defaultLocationSrcId: json['default_location_src_id'] is List
          ? json['default_location_src_id'][0] as int?
          : null,
      defaultLocationSrcName: json['default_location_src_id'] is List
          ? json['default_location_src_id'][1] as String?
          : null,
      defaultLocationDestId: json['default_location_dest_id'] is List
          ? json['default_location_dest_id'][0] as int?
          : null,
      defaultLocationDestName: json['default_location_dest_id'] is List
          ? json['default_location_dest_id'][1] as String?
          : null,
    );
  }

  /// Serialises the picking type to a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'code': code,
      'sequence': sequence,
      'warehouse_id': warehouseId,
      'warehouse_name': warehouseName,
      'count': count,
      'color': color,
    };
  }

  /// Returns a copy of this [PickingType] with the specified fields replaced.
  PickingType copyWith({
    int? id,
    String? name,
    String? code,
    int? sequence,
    int? warehouseId,
    String? warehouseName,
    int? count,
    int? color,
  }) {
    return PickingType(
      id: id ?? this.id,
      name: name ?? this.name,
      code: code ?? this.code,
      sequence: sequence ?? this.sequence,
      warehouseId: warehouseId ?? this.warehouseId,
      warehouseName: warehouseName ?? this.warehouseName,
      count: count ?? this.count,
      color: color ?? this.color,
    );
  }
}
