/// A record the line form lets the operator choose — a location, a package, an
/// owner, a lot: its id and what to call it.
class LinePlace {
  final int id;
  final String name;

  const LinePlace(this.id, this.name);

  /// A many2one value (`[id, name]`, `{id, display_name}`, or `false`) as a place.
  static LinePlace? from(Object? value) {
    if (value is List && value.length >= 2 && value.first is int) {
      return LinePlace(value.first as int, '${value[1]}');
    }
    if (value is Map && value['id'] is int) {
      return LinePlace(
        value['id'] as int,
        '${value['display_name'] ?? value['name'] ?? value['id']}',
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is LinePlace && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);

  @override
  String toString() => 'LinePlace($id, $name)';
}

/// Where else the product is in stock — one row of Odoo's "Quantity in Stock"
/// list. Choosing one takes the line from there: its location, lot, package and
/// owner.
class StockQuant {
  final int id;
  final LinePlace? location;
  final LinePlace? lot;
  final LinePlace? package;
  final LinePlace? owner;
  final double quantity;

  const StockQuant({
    required this.id,
    this.location,
    this.lot,
    this.package,
    this.owner,
    required this.quantity,
  });

  factory StockQuant.fromOdoo(Map<String, dynamic> json) => StockQuant(
    id: json['id'] as int,
    location: LinePlace.from(json['location_id']),
    lot: LinePlace.from(json['lot_id']),
    package: LinePlace.from(json['package_id']),
    owner: LinePlace.from(json['owner_id']),
    quantity: (json['quantity'] as num?)?.toDouble() ?? 0,
  );
}

/// What an operation says about its lines: what Odoo's line form reads off the
/// picking type and the document.
class LineContext {
  /// `incoming`, `outgoing`, `internal`, or `mrp_operation`.
  final String? code;

  /// The picking type's `use_create_lots` / `use_existing_lots`.
  final bool createLots;
  final bool existingLots;

  /// The order type's `use_create_components_lots`.
  final bool createComponentsLots;

  /// The document's own source and destination locations — what a new line starts
  /// from, and what the location lists are scoped to (`parent_location_id`).
  final LinePlace? source;
  final LinePlace? destination;

  /// The document's company.
  final int? companyId;

  const LineContext({
    this.code,
    this.createLots = false,
    this.existingLots = true,
    this.createComponentsLots = false,
    this.source,
    this.destination,
    this.companyId,
  });
}

/// The fields of a line that exists, for its form to start from.
class LineValues {
  final LinePlace? source;
  final LinePlace? destination;
  final LinePlace? package;
  final LinePlace? resultPackage;
  final LinePlace? outermostPackage;
  final LinePlace? owner;
  final LinePlace? lot;
  final String? lotName;
  final LinePlace? unit;
  final double? quantity;

  const LineValues({
    this.source,
    this.destination,
    this.package,
    this.resultPackage,
    this.outermostPackage,
    this.owner,
    this.lot,
    this.lotName,
    this.unit,
    this.quantity,
  });
}


/// Whether Odoo lets serial numbers be assigned to a line's move in one go (its
/// **Assign Serial Numbers**), and how many are still wanted.
class SerialAssignment {
  /// Odoo's `display_assign_serial` for the move: a tracked product, on an
  /// operation type that creates serial numbers, that is not a return and not
  /// finished.
  final bool allowed;

  /// What the move still asks for: its demand less the units that already have a
  /// serial number, and never less than one. What the count starts as.
  final int remaining;

  const SerialAssignment({this.allowed = false, this.remaining = 1});

  /// Nothing to offer: the button is not shown.
  static const none = SerialAssignment();
}

/// The product a line is for, with what the form shows under its name.
class LineProduct {
  final int id;

  /// `[REF] Name`, as Odoo shows the product.
  final String displayName;

  /// The internal reference and the barcode, or null when it has none.
  final String? code;
  final String? barcode;

  /// `none`, `lot` or `serial`.
  final String tracking;

  /// The product's unit of measure.
  final LinePlace? unit;

  /// The product's picture as base64, or null.
  final String? image;

  const LineProduct({
    required this.id,
    required this.displayName,
    this.code,
    this.barcode,
    this.tracking = 'none',
    this.unit,
    this.image,
  });

  /// The name without its `[REF]` prefix.
  String get name => displayName.replaceFirst(RegExp(r'^\[.*?\]\s*'), '');

  bool get isTracked => tracking == 'lot' || tracking == 'serial';
  bool get isSerial => tracking == 'serial';

  /// A `product.product` row read with [LineFormService.productFields].
  factory LineProduct.fromOdoo(Map<String, dynamic> row, String Function(Object?) tracking) {
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    final image = row['image_128'];
    return LineProduct(
      id: row['id'] as int,
      displayName: '${row['display_name'] ?? row['name'] ?? ''}',
      code: text(row['default_code']),
      barcode: text(row['barcode']),
      tracking: tracking(row['tracking']),
      unit: LinePlace.from(row['uom_id']),
      image: image is String && image.length > 100 && !image.contains(' ') ? image : null,
    );
  }
}
