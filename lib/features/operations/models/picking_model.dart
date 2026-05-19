/// A lightweight representation of an Odoo `stock.picking` record used by
/// the operations list and picking-detail screens.
class Picking {
  /// The Odoo database ID of the picking.
  final int id;

  /// The ID of the operation type (stock.picking.type) this picking belongs to.
  final int? picking_type_id;

  /// The reference name of the picking (e.g. WH/OUT/00001).
  final String name;

  /// The source document reference that created this picking.
  final String? origin;

  /// The display name of the partner (customer/vendor) linked to this picking.
  final String? partnerName;

  /// The current state of the picking (e.g. 'draft', 'done', 'cancel').
  final String state;

  /// The scheduled date for the picking operation.
  final DateTime? scheduledDate;

  /// The display name of the source location.
  final String? fromLocationName;

  /// The display name of the destination location.
  final String? toLocationName;

  const Picking({
    required this.id,
    required this.name,
    required this.state,
    this.origin,
    this.partnerName,
    this.scheduledDate,
    this.fromLocationName,
    this.toLocationName,
    this.picking_type_id,
  });

  /// Deserialises an Odoo `search_read` result map into a [Picking].
  ///
  /// Handles many2one fields that may be returned as an integer, a
  /// `[id, name]` list, or a string representation of the ID.
  factory Picking.fromOdoo(Map<String, dynamic> json) {
    int? parseMany2OneId(dynamic value) {
      if (value is int) return value;
      if (value is List && value.isNotEmpty) {
        final first = value.first;
        if (first is int) return first;
        if (first is String) {
          final parsed = int.tryParse(first);
          if (parsed != null) return parsed;
        }
      }
      return null;
    }

    return Picking(
      id: json['id'] is int ? json['id'] as int : int.tryParse('${json['id']}') ?? 0,
      picking_type_id: parseMany2OneId(json['picking_type_id']),
      name: (json['name'] is String) ? (json['name'] as String).trim() : '',
      origin: (json['origin'] is String)
          ? (json['origin'] as String).trim()
          : null,
      partnerName:
          json['partner_id'] is List && (json['partner_id'] as List).isNotEmpty
          ? (((json['partner_id'] as List)[1])?.toString())
          : null,
      state: (json['state'] is String) ? json['state'] as String : 'draft',
      scheduledDate: (json['scheduled_date'] is String)
          ? DateTime.tryParse(json['scheduled_date'] as String)
          : null,
      fromLocationName:
          (json['location_id'] is List &&
              (json['location_id'] as List).isNotEmpty)
          ? (((json['location_id'] as List)[1])?.toString())
          : null,
      toLocationName:
          (json['location_dest_id'] is List &&
              (json['location_dest_id'] as List).isNotEmpty)
          ? (((json['location_dest_id'] as List)[1])?.toString())
          : null,
    );
  }

  /// Returns a formatted route string such as 'WH/Stock → Customers', or an
  /// empty string when both location names are absent.
  String routeDisplay() {
    final from = (fromLocationName ?? '').trim();
    final to = (toLocationName ?? '').trim();
    if (from.isEmpty && to.isEmpty) return '';
    if (from.isEmpty) return '→ $to';
    if (to.isEmpty) return '$from →';
    return '$from → $to';
  }
}
