/// Readers for the shapes Odoo sends a field in, shared by the detail screens.
class OdooValue {
  OdooValue._();

  /// [value] when it is a non-empty string — Odoo sends `false` for an unset
  /// text field — otherwise null.
  static String? text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  /// The id half of a many2one read as `[id, name]`; null when unset (`false`).
  static int? many2oneId(Object? value) =>
      value is List && value.isNotEmpty && value.first is int
          ? value.first as int
          : null;

  /// The name half of a many2one read as `[id, name]`; null when unset.
  static String? many2oneName(Object? value) =>
      value is List && value.length > 1 ? text(value[1]) : null;

  /// An Odoo datetime (`2026-10-14 08:30:00`, UTC) as a local [DateTime], or a
  /// plain date (`2026-10-14`) as that day. Null for an unset field or text that
  /// is not a date.
  static DateTime? date(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final isDateTime = value.contains(' ');
    final parsed = DateTime.tryParse(
      isDateTime ? '${value.replaceFirst(' ', 'T')}Z' : value,
    );
    return isDateTime ? parsed?.toLocal() : parsed;
  }

  /// The text of an HTML field such as a `note`: tags removed, block ends kept
  /// as line breaks, the common entities decoded. Null when nothing is left.
  static String? plainText(Object? value) {
    if (value is! String) return null;
    final text = value
        .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return text.isEmpty ? null : text;
  }
}

/// A transfer listed on a detail screen — the deliveries a lot left in, the
/// transfers a package took part in.
class DetailTransfer {
  const DetailTransfer({
    required this.id,
    required this.name,
    this.partnerName,
    this.date,
    this.status,
  });

  final int id;
  final String name;
  final String? partnerName;

  /// When it was done, or else when it is scheduled.
  final DateTime? date;

  /// "Done", "Ready"… — null when the caller did not ask for the state.
  final String? status;

  /// Builds a transfer from a `stock.picking` row. Reads `state` and the two
  /// dates only if the row has them.
  factory DetailTransfer.fromPicking(Map<dynamic, dynamic> row) => DetailTransfer(
        id: row['id'] as int,
        name: OdooValue.text(row['name']) ?? '#${row['id']}',
        partnerName: OdooValue.many2oneName(row['partner_id']),
        date: OdooValue.date(row['date_done']) ??
            OdooValue.date(row['scheduled_date']),
        status: _stateLabels[row['state']],
      );

  /// Odoo's own labels for a transfer's states (`waiting` and `confirmed` both
  /// read "Waiting" there).
  static const _stateLabels = {
    'draft': 'Draft',
    'waiting': 'Waiting',
    'confirmed': 'Waiting',
    'assigned': 'Ready',
    'done': 'Done',
    'cancel': 'Cancelled',
  };
}
