import '../../../core/odoo/odoo_compat.dart';

/// What the line form is for: a transfer's move line, a manufacturing order's
/// component (or by-product), or a line of an inventory count.
enum LineOperation { picking, manufacturing, count }

/// How the lot or serial number is entered.
enum LotInput {
  /// Not shown.
  none,

  /// Typed: a receipt that creates its lots (`lot_name`).
  text,

  /// Chosen from the lots that exist (`lot_id`, no creating).
  select,

  /// Chosen from the lots that exist, or created from what is typed.
  selectOrCreate,
}

/// The groups of the signed-in user that make Odoo's barcode line form show a
/// block (`groups=` on the `stock_move_line_product_selector` and
/// `stock_quant_barcode` views).
class LineGroups {
  /// Storage Locations (`stock.group_stock_multi_locations`): the location fields.
  final bool multiLocations;

  /// Lots & Serial Numbers (`stock.group_production_lot`): the lot field.
  final bool lots;

  /// Packages (`stock.group_tracking_lot`): the package fields.
  final bool packages;

  /// Consignment (`stock.group_tracking_owner`): the owner field.
  final bool owners;

  /// Units of Measure (`uom.group_uom`): the unit beside the quantity.
  final bool uom;

  const LineGroups({
    this.multiLocations = false,
    this.lots = false,
    this.packages = false,
    this.owners = false,
    this.uom = false,
  });

  /// Every block on. For a server whose groups could not be read the locations and
  /// the lot are kept (a lookup that failed must not hide what the operator
  /// needs); the packages, the owner and the unit are decoration without the group.
  static const all = LineGroups(
    multiLocations: true,
    lots: true,
    packages: true,
    owners: true,
    uom: true,
  );

  /// What a server whose groups could not be read shows.
  static const unknown = LineGroups(multiLocations: true, lots: true);
}

/// Everything that decides what the line form shows.
class LineFormInput {
  final OdooCompat compat;
  final LineOperation operation;

  /// The operation type's code: `incoming`, `outgoing`, `internal`, or
  /// `mrp_operation`. Null for an inventory count.
  final String? pickingCode;

  /// An order's by-product, rather than one of its components.
  final bool byProduct;

  /// Editing a line that exists, rather than adding one.
  final bool editing;

  final LineGroups groups;

  /// The operation type's `use_create_lots` and `use_existing_lots`: whether a
  /// receipt may name new lots, and whether it may use existing ones.
  final bool createLots;
  final bool existingLots;

  /// The order type's `use_create_components_lots`: whether a component's lot may
  /// be created on the spot.
  final bool createComponentsLots;

  /// The product's tracking: `none`, `lot` or `serial`.
  final String tracking;

  /// Whether the line belongs to a move — then its product cannot be changed.
  final bool hasMove;

  /// Whether the operation is done.
  final bool done;

  /// What was reserved for the line: 0 for a line the operator adds. On a count,
  /// what is on hand — what the fulfil button counts.
  final double reserved;

  /// Whether the line has been processed (`picked`, from Odoo 17).
  final bool picked;

  /// For a line that exists: whether it already has a lot / a package. A count
  /// line that exists and has none does not show the field (16 and 17 hide it; it
  /// is read-only anyway).
  final bool hasLot;
  final bool hasPackage;

  const LineFormInput({
    required this.compat,
    required this.operation,
    this.pickingCode,
    this.byProduct = false,
    this.editing = false,
    this.groups = LineGroups.all,
    this.createLots = false,
    this.existingLots = true,
    this.createComponentsLots = false,
    this.tracking = 'none',
    this.hasMove = false,
    this.done = false,
    this.reserved = 0,
    this.picked = false,
    this.hasLot = false,
    this.hasPackage = false,
  });
}

/// The fields of Odoo's barcode line form for one operation on one release.
///
/// Odoo Community has no barcode form — `stock_barcode` is Enterprise — so there
/// nothing is read off the move line that only that module adds (the container
/// package, `product_reference_code`, `hide_lot`): the product's own reference,
/// barcode and picture are shown from the product, and the rest of the rules are
/// those of the models every edition has (the operation type's lot settings, the
/// groups). See [OdooCompat.hasStockBarcode].
///
/// Every rule is read out of the release's `stock_barcode` / `stock_barcode_mrp`
/// views and `stock.move.line` model: `invisible=` / `readonly=` / `groups=` on the
/// form's fields, and `_compute_hide_lot_name`. Where releases differ — 16 and 17
/// show the unit only in some states, 18 has no container package, 19 adds
/// properties — the difference is here, not at the call sites.
class LineFormSpec {
  // ----------------------------------------------------------------- product
  /// The product's internal reference, under its name (17 and later).
  final bool showReference;

  /// The product's barcode, under its name (18 and later).
  final bool showBarcode;

  /// The product's picture, beside its name (17 and later).
  final bool showImage;

  /// Whether the product can be chosen: for any new line. A line that belongs to a
  /// move, or a count line that exists, keeps its product.
  final bool productEditable;

  // ---------------------------------------------------------------- quantity
  /// "Counted Quantity" on a count, "Quantity" elsewhere.
  final String quantityLabel;

  /// The unit of measure beside the quantity.
  final bool showUnit;
  final bool unitEditable;

  /// The 0 / −1 / +1 pad.
  final bool showDigipad;

  /// The button that sets the quantity to what was reserved (what is on hand, on a
  /// count).
  final bool showFulfil;

  // --------------------------------------------------------------- locations
  /// "Source Location" — "Location" on a count.
  final bool showSourceLocation;
  final bool sourceLocationEditable;
  final String sourceLocationLabel;

  /// "Destination Location".
  final bool showDestinationLocation;

  // ---------------------------------------------------------------- packages
  /// "Source Package" on a transfer, "Package" on a count.
  final bool showSourcePackage;
  final bool sourcePackageEditable;
  final String sourcePackageLabel;

  /// "Destination Package" and, from Odoo 19, "Destination Container Package".
  final bool showResultPackage;
  final bool showOutermostPackage;

  // ------------------------------------------------------------------- other
  /// "Owner".
  final bool showOwner;
  final bool ownerEditable;

  /// How the lot or serial number is entered.
  final LotInput lot;
  final bool lotEditable;

  /// "Quantity in Stock": where else to pick the product from.
  final bool showStockQuants;

  const LineFormSpec({
    required this.showReference,
    required this.showBarcode,
    required this.showImage,
    required this.productEditable,
    required this.quantityLabel,
    required this.showUnit,
    required this.unitEditable,
    required this.showDigipad,
    required this.showFulfil,
    required this.showSourceLocation,
    required this.sourceLocationEditable,
    required this.sourceLocationLabel,
    required this.showDestinationLocation,
    required this.showSourcePackage,
    required this.sourcePackageEditable,
    required this.sourcePackageLabel,
    required this.showResultPackage,
    required this.showOutermostPackage,
    required this.showOwner,
    required this.ownerEditable,
    required this.lot,
    required this.lotEditable,
    required this.showStockQuants,
  });

  factory LineFormSpec.of(LineFormInput i) {
    final major = i.compat.major;
    final g = i.groups;
    final count = i.operation == LineOperation.count;
    final order = i.operation == LineOperation.manufacturing;
    final tracked = i.tracking == 'lot' || i.tracking == 'serial';
    final serial = i.tracking == 'serial';
    final code = i.pickingCode;

    // ------------------------------------------------------------------ lot
    final LotInput lot;
    if (!g.lots) {
      lot = LotInput.none;
    } else if (count) {
      // 16 and 17 show the lot field for any product, 18 and later only for a
      // tracked one; for a line that exists with no lot it is hidden. A count's lot
      // may be created, `lot_id` has no `no_create`.
      final shown =
          (major >= 18 || !i.compat.hasStockBarcode ? tracked : true) &&
          !(i.editing && !i.hasLot);
      lot = shown ? LotInput.selectOrCreate : LotInput.none;
    } else if (!tracked) {
      lot = LotInput.none;
    } else if (order) {
      // The order's lot field: creatable when the order type creates component
      // lots, or for a by-product (`newByProduct`).
      lot = (i.createComponentsLots || i.byProduct)
          ? LotInput.selectOrCreate
          : LotInput.select;
    } else {
      // `_compute_hide_lot_name`, for a line with no lot name yet.
      final text = i.createLots && !i.existingLots;
      final select = i.existingLots;
      lot = text
          ? LotInput.text
          : select
          ? (i.createLots ? LotInput.selectOrCreate : LotInput.select)
          : LotInput.none;
    }

    // --------------------------------------------------------------- location
    final bool showSource;
    final bool showDestination;
    if (count) {
      showSource = g.multiLocations;
      showDestination = false;
    } else if (order) {
      showSource = g.multiLocations && !i.byProduct && code != 'incoming';
      showDestination = g.multiLocations && i.byProduct;
    } else {
      showSource = g.multiLocations && code != 'incoming';
      showDestination = g.multiLocations && code != 'outgoing';
    }

    // --------------------------------------------------------------- the unit
    // Community has no form to hide it on: the unit is shown with its group.
    final enterprise = i.compat.hasStockBarcode;
    final bool showUnit;
    if (!g.uom) {
      showUnit = false;
    } else if (!enterprise) {
      showUnit = true;
    } else if (count) {
      showUnit = major >= 18; // 16 and 17 keep the field, invisible
    } else if (major >= 18) {
      showUnit = true;
    } else if (major == 17) {
      showUnit = i.picked; // `invisible="not picked"`
    } else {
      showUnit = i.reserved == 0; // 16: `invisible` when something is reserved
    }

    return LineFormSpec(
      // From the product itself on Community; from the form's own fields in
      // Enterprise, which has them from 17 (reference, picture) and 18 (barcode).
      showReference: !enterprise || major >= 17,
      showBarcode: !enterprise || major >= 18,
      showImage: !enterprise || major >= 17,
      productEditable: count ? !i.editing : !i.hasMove,
      quantityLabel: count ? 'Counted Quantity' : 'Quantity',
      showUnit: showUnit,
      unitEditable: !count && (major >= 18 || (major == 17 ? i.picked : i.reserved == 0)),
      // 16 and 17 hide the pad for a serial-numbered product; from 18 it is hidden
      // only when the serial number is asked for (the quantity is one then) — and a
      // count always has it.
      showDigipad: count
          ? (major >= 18 || !serial || !enterprise)
          : (major >= 18 || !enterprise
                ? !(serial && lot != LotInput.none)
                : !serial),
      showFulfil: i.reserved > 0,
      showSourceLocation: showSource,
      sourceLocationEditable: !(count && i.editing),
      sourceLocationLabel: count ? 'Location' : 'Source Location',
      showDestinationLocation: showDestination,
      // A count line that exists with no package hides the field on 16 and 17.
      showSourcePackage: g.packages &&
          !order &&
          !(count && major <= 17 && enterprise && i.editing && !i.hasPackage),
      sourcePackageEditable: !(count && i.editing),
      sourcePackageLabel: count ? 'Package' : 'Source Package',
      // Not on a count, nor on an order (`picking_code == 'mrp_operation'`).
      showResultPackage: g.packages && !count && !order,
      // The container package is a field `stock_barcode` adds to the move line, so
      // there is none to set on Community.
      showOutermostPackage:
          g.packages && !count && !order && major >= 19 && enterprise,
      showOwner: g.owners,
      ownerEditable: !(count && i.editing),
      lot: lot,
      lotEditable: !(count && i.editing),
      // Not shown in this app.
      showStockQuants: false,
    );
  }
}
