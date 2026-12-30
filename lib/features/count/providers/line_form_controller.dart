import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/odoo/odoo_compat.dart';
import '../../../shared/services/warehouse_services.dart';
import '../model/inventory_item_model.dart';
import '../model/line_form_data.dart';
import '../model/line_form_spec.dart';
import '../model/serial_numbers.dart';
import '../services/barcode_scan_resolver.dart';
import '../services/count_inventory_service.dart';
import '../services/line_form_service.dart';
import 'count_provider.dart';

/// Resolves a scanned label into what to search and what it stated.
typedef ScanResolver = Future<ScannedEntryDefaults> Function(String scanned);

/// The line form of an operation — adding a product to a transfer, an order or an
/// inventory count, or editing one of its lines — as Odoo's barcode screen shows
/// it: its fields follow [spec], which follows the release, the operation, the
/// operator's groups and the operation type's settings.
///
/// Everything the form decides lives here, with no widgets in it: what is loaded,
/// what the fields hold, what is sent on save, and what can be deleted.
class LineFormController extends ChangeNotifier {
  LineFormController({
    required this.operation,
    required this.provider,
    required this.companyId,
    this.editItem,
    this.documentId,
    this.isBatch = false,
    this.byProduct = false,
    this.pickingTypeId,
    this.excludeProductId,
    LineFormService? service,
    ScanResolver? scanResolver,
  }) : service = service ?? LineFormService(),
       _scanResolver = scanResolver ?? BarcodeScanResolver.resolveForManualEntry;

  final LineOperation operation;
  final CountProvider provider;
  final LineFormService service;
  final int companyId;

  /// The line being edited, or null when adding.
  final InventoryItem? editItem;

  /// The transfer, batch or order the line belongs to; null for an inventory count
  /// and for a new order.
  final int? documentId;
  final bool isBatch;

  /// An order's by-product, rather than a component.
  final bool byProduct;

  /// For a new order: the operation type it is made under.
  final int? pickingTypeId;

  /// A product that cannot be added — the one the order makes.
  final int? excludeProductId;

  final ScanResolver _scanResolver;

  bool get editing => editItem != null;

  // ------------------------------------------------------------------- state
  bool _ready = false;
  bool _loadingDetails = false;
  bool _submitting = false;
  OdooCompat _compat = const OdooCompat(18);
  LineGroups _groups = LineGroups.unknown;
  LineContext _context = const LineContext();
  LineValues _initial = const LineValues();

  LineProduct? _product;
  double _quantity = 1;
  double? _onHand;
  LinePlace? _unit;
  LinePlace? _source;
  LinePlace? _destination;
  LinePlace? _package;
  LinePlace? _resultPackage;
  LinePlace? _outermostPackage;
  LinePlace? _owner;
  LinePlace? _lot;
  String _lotName = '';
  List<StockQuant> _quants = const [];
  String? _scanNote;
  SerialAssignment _serialAssignment = SerialAssignment.none;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Whether the groups and the operation's settings are known. Until then the
  /// form is a skeleton, so nothing appears or moves afterwards.
  bool get ready => _ready;

  /// Whether the product's details — what is on hand, where else it is — are on
  /// their way after a product was chosen.
  bool get loadingDetails => _loadingDetails;

  bool get submitting => _submitting;
  OdooCompat get compat => _compat;
  LineGroups get groups => _groups;
  LineContext get context => _context;
  LineProduct? get product => _product;
  double get quantity => _quantity;
  double? get onHand => _onHand;
  LinePlace? get unit => _unit;
  LinePlace? get source => _source;
  LinePlace? get destination => _destination;
  LinePlace? get package => _package;
  LinePlace? get resultPackage => _resultPackage;
  LinePlace? get outermostPackage => _outermostPackage;
  LinePlace? get owner => _owner;
  LinePlace? get lot => _lot;
  String get lotName => _lotName;
  List<StockQuant> get quants => _quants;

  /// What a scan stated beyond the product — "From barcode — qty 3, lot A".
  String? get scanNote => _scanNote;

  /// Whether serial numbers can be assigned to this line's move in one go — Odoo's
  /// **Assign Serial Numbers**. Only where Odoo offers it (`display_assign_serial`:
  /// a transfer whose operation type creates serial numbers, not a return, not
  /// done) for a product tracked by serial number, on a line that exists.
  bool get canAssignSerials =>
      editing &&
      operation == LineOperation.picking &&
      editItem?.moveId != null &&
      (_product?.isSerial ?? false) &&
      spec.lot != LotInput.none &&
      _serialAssignment.allowed;

  /// How many serial numbers the line's move still needs, for the count to start
  /// from.
  int get serialsRemaining => _serialAssignment.remaining;

  // -------------------------------------------------------------------- spec
  bool get _isDone => provider.currentPickingState == 'done';

  /// What was reserved for the line being edited (what is on hand, on a count): what
  /// the fulfil button counts to.
  double get fulfilTarget {
    if (operation == LineOperation.count) return _onHand ?? 0;
    final item = editItem;
    return item == null ? 0 : item.theoreticalQuantity;
  }

  /// The fields to show, now.
  LineFormSpec get spec => LineFormSpec.of(
    LineFormInput(
      compat: _compat,
      operation: operation,
      pickingCode: operation == LineOperation.count ? null : _context.code,
      byProduct: byProduct,
      editing: editing,
      groups: _groups,
      createLots: _context.createLots,
      existingLots: _context.existingLots,
      createComponentsLots: _context.createComponentsLots,
      tracking: _product?.tracking ?? 'none',
      hasMove: editing && operation != LineOperation.count,
      done: _isDone,
      reserved: fulfilTarget,
      picked: (editItem?.quantity ?? 0) > 0,
      hasLot: _lot != null || _initial.lot != null,
      hasPackage: _package != null || _initial.package != null,
    ),
  );

  /// A serial number is one unit — Odoo rejects more on its line — so the
  /// quantity is fixed at one once a serial number is entered, and free before.
  ///
  /// Except where the typed serial number can be counted up (see
  /// [canNumberSerials]): there a quantity above one is not a mistake but a request
  /// for that many serial numbers, so the quantity stays free.
  bool get quantityLocked =>
      (_product?.isSerial ?? false) &&
      spec.lot != LotInput.none &&
      ((_lot != null && _lot!.id > 0) || _lotName.trim().isNotEmpty) &&
      !canNumberSerials;

  /// Whether the serial number typed can be counted up into several: a serial-
  /// numbered product, with a serial number typed that is not a lot that exists, on
  /// an operation that creates serial numbers — Odoo's rule for **Assign Serial
  /// Numbers**. Anywhere else a serial number stays one unit.
  ///
  /// * Adding a line: the operation type creates serial numbers (and on 16 does not
  ///   also use existing lots).
  /// * Editing one: the line has no serial number yet — one that has is being
  ///   renamed, which is a single unit — and Odoo offers the numbering for its move
  ///   (`display_assign_serial`, see [canAssignSerials]), which is that same rule
  ///   asked of the move itself, and also rules out a return or a finished line.
  bool get canNumberSerials {
    if (operation != LineOperation.picking) return false;
    if (!(_product?.isSerial ?? false)) return false;
    if (spec.lot == LotInput.none) return false;
    if (_lot != null && _lot!.id > 0) return false;
    if (_lotName.trim().isEmpty) return false;
    if (!editing) {
      return _context.createLots && (_compat.major >= 17 || !_context.existingLots);
    }
    final item = editItem!;
    return item.moveId != null &&
        _serialAssignment.allowed &&
        _initial.lot == null &&
        (_initial.lotName ?? '').trim().isEmpty &&
        (item.lotName ?? '').trim().isEmpty;
  }

  /// Whether saving makes several serial numbers: the quantity, counted up from the
  /// one typed, instead of one.
  bool get numbersSerials =>
      canNumberSerials && _quantity > 1 && _quantity == _quantity.roundToDouble();

  /// What the serial number field says about the quantity, under it: what will be
  /// made, or why it cannot be. Null when there is nothing to say.
  ({String text, bool error})? get serialNote {
    if (!canNumberSerials) return null;
    final most = CountInventoryService.maxSerialNumbersAtOnce;
    if (_quantity != _quantity.roundToDouble()) {
      return (text: 'A serial-numbered product needs a whole quantity.', error: true);
    }
    if (_quantity > most) {
      return (text: 'At most $most serial numbers can be made at once.', error: true);
    }
    final count = _quantity.toInt();
    if (count <= 1) {
      // Said when a line is being added, where a serial number is typed before the
      // quantity is raised. On a line that exists it is the common case of one unit
      // of several, and needs no comment.
      if (editing) return null;
      return (
        text: 'A higher quantity makes more serial numbers, counted up from this one.',
        error: false,
      );
    }
    final names = SerialNumbers.countUp(_lotName.trim(), count);
    return (
      text: '$count serial numbers will be made, counted up from this one: '
          '${names.first} … ${names.last}',
      error: false,
    );
  }

  /// The quantity that will be saved.
  ///
  /// A serial number is at least one unit: a line with nothing counted yet — the
  /// reserved line of a receipt — that is given one is counted as one, as it always
  /// was when the quantity was fixed at one, and not left at nothing.
  double get effectiveQuantity {
    if (quantityLocked) return 1;
    if (canNumberSerials && _quantity < 1) return 1;
    return _quantity;
  }

  // ----------------------------------------------------------------- loading
  /// Reads what the form needs before it can be shown: the groups, the compat of
  /// the release, the operation's settings — and, for a line being edited, the
  /// line itself.
  Future<void> load() async {
    _compat = await OdooCompat.current();

    final groups = service.fetchGroups().then<LineGroups>(
      (g) => g,
      onError: (_) => LineGroups.unknown,
    );
    final context = _loadContext();
    final answers = await Future.wait<Object>([groups, context]);
    _groups = answers[0] as LineGroups;
    _context = answers[1] as LineContext;

    if (editing) {
      await _startFromLine();
    } else {
      _startFromContext();
    }
    _ready = true;
    notifyListeners();

    // What is under the form is read behind it.
    if (_product != null) unawaited(_loadDetails());
    if (editing && operation == LineOperation.picking) {
      unawaited(_loadSerialAssignment());
    }
  }

  /// Asks Odoo whether the line's move may have serial numbers assigned, behind the
  /// form: the button appears once it is known, and the form never waits for it.
  Future<void> _loadSerialAssignment() async {
    final moveId = editItem?.moveId;
    if (moveId == null || !(_product?.isSerial ?? false)) return;
    final answer = await service.fetchSerialAssignment(moveId);
    if (_disposed) return;
    _serialAssignment = answer;
    notifyListeners();
  }

  /// Assigns [count] serial numbers, counted up from [first], to the line's move,
  /// a line each, and answers what to tell the operator. The form is busy while
  /// Odoo works, and what Odoo refused with is thrown. See
  /// [CountProvider.assignSerialNumbers].
  Future<String> assignSerialNumbers({
    required String first,
    required int count,
  }) async {
    final item = editItem;
    if (item == null) throw StateError('There is no line to assign serial numbers to.');
    _submitting = true;
    notifyListeners();
    try {
      final assigned = await provider.assignSerialNumbers(
        item: item,
        firstSerial: first,
        count: count,
        // What else was changed in the form is not lost to it.
        changes: _fieldChanges(),
      );
      return assigned == 1 ? '1 serial number assigned' : '$assigned serial numbers assigned';
    } finally {
      _submitting = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<LineContext> _loadContext() async {
    try {
      final id = documentId;
      if (operation == LineOperation.picking && id != null) {
        return await service.fetchPickingContext(pickingId: id, isBatch: isBatch);
      }
      if (operation == LineOperation.manufacturing && id != null) {
        return await service.fetchOrderContext(id);
      }
    } catch (_) {
      // The form still works with Odoo's defaults.
    }
    return LineContext(code: operation == LineOperation.manufacturing ? 'mrp_operation' : null);
  }

  void _startFromContext() {
    // A new line starts from the document's own places.
    if (operation == LineOperation.manufacturing && byProduct) {
      _destination = _context.destination;
    } else {
      _source = _context.source;
      if (operation == LineOperation.picking) _destination = _context.destination;
    }
  }

  Future<void> _startFromLine() async {
    final item = editItem!;
    _product = LineProduct(
      id: item.productId,
      displayName: '${item.productCode} ${item.name}'.trim(),
      code: item.productCode.isEmpty ? null : item.productCode.replaceAll(RegExp(r'[\[\]]'), ''),
      barcode: item.barcode,
      tracking: item.tracking ?? 'none',
      unit: item.uom == null ? null : LinePlace(0, item.uom!),
      image: item.image,
    );
    _quantity = item.quantity;
    _onHand = operation == LineOperation.count ? item.theoreticalQuantity : null;

    try {
      if (operation == LineOperation.count) {
        _initial = await service.fetchQuantValues(item.id);
      } else if (item.moveLineId != null) {
        _initial = await service.fetchMoveLineValues(item.moveLineId!);
      }
    } catch (_) {
      // The line's other fields stay as the document's.
    }
    _source = _initial.source ?? _context.source;
    _destination = _initial.destination ?? _context.destination;
    _package = _initial.package;
    _resultPackage = _initial.resultPackage;
    _outermostPackage = _initial.outermostPackage;
    _owner = _initial.owner;
    _lot = _initial.lot;
    _lotName = _initial.lotName ?? '';
    _unit = _initial.unit ?? _product!.unit;

    // The full product (picture, reference, barcode) is read behind the form.
    final full = await service.fetchProduct(item.productId).then<LineProduct?>(
      (p) => p,
      onError: (_) => null,
    );
    if (full != null) {
      _product = LineProduct(
        id: full.id,
        displayName: full.displayName,
        code: full.code,
        barcode: full.barcode,
        tracking: full.tracking,
        unit: full.unit,
        image: full.image ?? item.image,
      );
      _unit = _initial.unit ?? full.unit;
    }
    _openedAs = _signature();
  }

  /// What the form held when an existing line was opened, to tell whether the
  /// operator has since changed anything.
  String _openedAs = '';

  /// The values the operator can edit, as one comparable string.
  String _signature() => [
    effectiveQuantity,
    _product?.id,
    _source?.id,
    _destination?.id,
    _package?.id,
    _resultPackage?.id,
    _outermostPackage?.id,
    _owner?.id,
    _lot?.id,
    _lotName.trim(),
    _unit?.id,
  ].join('|');

  /// Whether the form differs from how it opened. A new line is always "changed".
  bool get hasChanges => !editing || _signature() != _openedAs;

  /// What is read after a product is chosen, behind the form: what is on hand (a
  /// count), where else the product is in stock (a transfer or order), and — on a
  /// batch — the transfer a new line goes to.
  Future<void> _loadDetails() async {
    final p = _product;
    if (p == null) return;
    _loadingDetails = true;
    notifyListeners();
    try {
      if (operation == LineOperation.count) {
        final details = await provider.getQuantDetails(
          productId: p.id,
          locationId: _source?.id,
          companyId: companyId,
        );
        if (_product?.id != p.id) return;
        _onHand = (details['quantity'] as num?)?.toDouble();
        if (_source == null) {
          final location = LinePlace.from(details['location_id']);
          _source = location ?? await _defaultCountLocation();
        }
      } else {
        if (spec.showStockQuants) {
          final quants = await service.fetchStockQuants(
            productId: p.id,
            parentLocationId: _context.source?.id,
            companyId: _context.companyId ?? companyId,
          );
          if (_product?.id != p.id) return;
          _quants = quants;
        }
        if (isBatch && !editing && _source == null) {
          // A batch has no places of its own: the line starts from the transfer of
          // the batch that already moves the product.
          final target = await provider.addTargetFor(p.id);
          if (target != null && _product?.id == p.id) {
            _source = LinePlace(target.locationId, '');
            _destination = LinePlace(target.locationDestId, '');
          }
        }
      }
    } catch (_) {
      // Nothing under the form is needed to save it.
    } finally {
      if (_product?.id == p.id) {
        _loadingDetails = false;
        notifyListeners();
      }
    }
  }

  Future<LinePlace?> _defaultCountLocation() async {
    try {
      final warehouse = await WarehouseService.getDefaultWarehouseMainLocation(companyId: companyId);
      final id = warehouse?['location_id'];
      if (id is int) return LinePlace(id, '${warehouse?['location_name'] ?? id}');
    } catch (_) {
      // The location is then the operator's to choose.
    }
    return null;
  }

  // ------------------------------------------------------------------ fields
  /// Chooses the product. The lot and the quantity start again, as in Odoo's form.
  Future<void> selectProduct(LineProduct product) async {
    _product = product;
    _quantity = 1;
    _unit = product.unit;
    _lot = null;
    _lotName = '';
    _quants = const [];
    _onHand = null;
    _scanNote = null;
    // Shown loading from the first frame, so nothing flashes before the details.
    _loadingDetails = true;
    notifyListeners();
    await _loadDetails();
  }

  void clearProduct() {
    if (_product == null) return;
    _product = null;
    _lot = null;
    _lotName = '';
    _quants = const [];
    _onHand = null;
    _loadingDetails = false;
    notifyListeners();
  }

  void setQuantity(double value) {
    _quantity = value;
    notifyListeners();
  }

  void setSource(LinePlace? value) {
    _source = value;
    notifyListeners();
  }

  void setDestination(LinePlace? value) {
    _destination = value;
    notifyListeners();
  }

  void setPackage(LinePlace? value) {
    _package = value;
    notifyListeners();
  }

  void setResultPackage(LinePlace? value) {
    _resultPackage = value;
    notifyListeners();
  }

  void setOutermostPackage(LinePlace? value) {
    _outermostPackage = value;
    notifyListeners();
  }

  void setOwner(LinePlace? value) {
    _owner = value;
    notifyListeners();
  }

  /// A lot chosen from the lots that exist.
  void setLot(LinePlace? value) {
    _lot = value;
    _lotName = '';
    notifyListeners();
  }

  /// A lot typed — a name for a lot to be created.
  void setLotName(String value) {
    _lotName = value;
    if (value.isNotEmpty) _lot = null;
    notifyListeners();
  }

  /// Chooses a row of "Quantity in Stock": the line is taken from there, so its
  /// location, lot, package and owner become that quant's.
  void useQuant(StockQuant quant) {
    if (spec.showSourceLocation && quant.location != null) _source = quant.location;
    if (quant.lot != null) {
      _lot = quant.lot;
      _lotName = '';
    }
    if (spec.showSourcePackage) _package = quant.package;
    if (spec.showOwner) _owner = quant.owner;
    notifyListeners();
  }

  // -------------------------------------------------------------- the lookups
  Future<List<LineProduct>> searchProducts(String query) =>
      service.searchProducts(query, excludeId: excludeProductId);

  Future<List<LinePlace>> searchSourceLocations(String query) => service.searchLocations(
    query,
    childOf: operation == LineOperation.count ? null : _context.source?.id,
    companyId: _context.companyId ?? companyId,
  );

  Future<List<LinePlace>> searchDestinationLocations(String query) => service.searchLocations(
    query,
    childOf: _context.destination?.id,
    companyId: _context.companyId ?? companyId,
  );

  Future<List<LinePlace>> searchPackages(String query) =>
      service.searchPackages(query, companyId: _context.companyId ?? companyId);

  Future<List<LinePlace>> searchOwners(String query) => service.searchOwners(query);

  Future<List<LinePlace>> searchLots(String query) {
    final p = _product;
    if (p == null) return Future.value(const []);
    return service.searchLots(query, p.id, companyId: _context.companyId ?? companyId);
  }

  // -------------------------------------------------------------------- scan
  /// Reads a scanned label into the form: the product it names — chosen — and what
  /// the label stated beyond it, a quantity and a lot. Returns what to tell the
  /// operator, or null when nothing was found.
  Future<String?> applyScan(String scanned) async {
    final defaults = await _scanResolver(scanned);
    final found = await service.searchProducts(defaults.searchTerm, excludeId: excludeProductId);
    if (found.isEmpty) return null;

    await selectProduct(found.first);

    final notes = <String>[];
    // The lot first: a serial number it brings fixes the quantity at one.
    final lot = defaults.lotName?.trim() ?? '';
    if (lot.isNotEmpty && spec.lot != LotInput.none) {
      _lotName = lot;
      _lot = null;
    }
    final quantity = defaults.quantity;
    if (quantity != null && quantity > 0 && !quantityLocked) {
      _quantity = quantity;
      notes.add('quantity ${_format(quantity)}');
    }
    if (lot.isNotEmpty && spec.lot != LotInput.none) notes.add('lot $lot');
    _scanNote = notes.isEmpty ? null : notes.join(', ');
    notifyListeners();
    return _scanNote ?? '';
  }

  String _format(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  // -------------------------------------------------------------------- save
  /// What stops the form from being saved, or null.
  String? get problem {
    if (_product == null) return 'Please select a product';
    if (_loadingDetails && _saveNeedsDetails) return 'Loading the product';
    final note = serialNote;
    if (note != null && note.error) return note.text;
    return null;
  }

  /// Whether a save waits for what is read behind the form: a new count's location
  /// and a new batch line's transfer come from it. Everything else saves from the
  /// form alone, so the stock list loading never holds Confirm back.
  bool get _saveNeedsDetails =>
      !editing && (operation == LineOperation.count || (operation == LineOperation.picking && isBatch));

  /// Editing an existing line, Confirm waits for an actual change.
  bool get canSave => problem == null && !_submitting && hasChanges;

  /// Saves the form — what the operation does with it — and answers what to tell
  /// the operator. Throws what Odoo refused with.
  Future<String> save() async {
    final failure = problem;
    if (failure != null) throw StateError(failure);
    _submitting = true;
    notifyListeners();
    try {
      return switch (operation) {
        LineOperation.count => editing ? await _saveCountEdit() : await _saveCountAdd(),
        LineOperation.picking => editing ? await _saveTransferEdit() : await _savePickingAdd(),
        LineOperation.manufacturing => editing ? await _saveTransferEdit() : await _saveOrderAdd(),
      };
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// What the lot field holds, as the three things a save can do with it: the id of
  /// a lot chosen, a name to create a lot from, and a name to keep on the line (a
  /// receipt that creates its lots).
  ({int? id, String? createName, String? nameOnLine}) _lotForSave() {
    final input = spec.lot;
    if (input == LotInput.none) return (id: null, createName: null, nameOnLine: null);
    final typed = _lotName.trim().isEmpty ? null : _lotName.trim();
    final id = (_lot != null && _lot!.id > 0) ? _lot!.id : null;
    return switch (input) {
      LotInput.text => (id: null, createName: null, nameOnLine: typed),
      // A select field can also create, when no lot matched what was typed.
      _ => (id: id, createName: id == null ? typed : null, nameOnLine: null),
    };
  }

  Future<String> _savePickingAdd() async {
    final p = _product!;
    final target = await provider.addTargetFor(p.id);
    if (target == null) {
      throw Exception('Picking locations not available. Please try again.');
    }
    final s = spec;
    final lot = _lotForSave();
    if (numbersSerials) {
      // A quantity above one with a serial number typed: that many serial numbers,
      // counted up from it, a line each — as Odoo's Assign Serial Numbers does.
      final count = _quantity.toInt();
      await provider.addPickingSerials(
        pickingId: target.pickingId,
        productId: p.id,
        locationId: s.showSourceLocation ? (_source?.id ?? target.locationId) : target.locationId,
        locationDestId: s.showDestinationLocation
            ? (_destination?.id ?? target.locationDestId)
            : target.locationDestId,
        companyId: companyId,
        firstSerial: _lotName.trim(),
        count: count,
        packageId: s.showSourcePackage ? _package?.id : null,
        resultPackageId: s.showResultPackage ? _resultPackage?.id : null,
        outermostPackageId: s.showOutermostPackage ? _outermostPackage?.id : null,
        ownerId: s.showOwner ? _owner?.id : null,
        uomId: (s.showUnit && _unit != null && _unit!.id > 0 && _unit!.id != p.unit?.id) ? _unit!.id : null,
      );
      return '$count serial numbers added to picking successfully';
    }
    await provider.addPickingProduct(
      pickingId: target.pickingId,
      productId: p.id,
      // What the form shows is what is used; a field it does not show is the
      // transfer's own.
      locationId: s.showSourceLocation ? (_source?.id ?? target.locationId) : target.locationId,
      locationDestId: s.showDestinationLocation
          ? (_destination?.id ?? target.locationDestId)
          : target.locationDestId,
      qtyDone: effectiveQuantity,
      companyId: companyId,
      lotId: lot.id,
      lotName: lot.createName,
      lotNameOnLine: lot.nameOnLine,
      packageId: s.showSourcePackage ? _package?.id : null,
      resultPackageId: s.showResultPackage ? _resultPackage?.id : null,
      outermostPackageId: s.showOutermostPackage ? _outermostPackage?.id : null,
      ownerId: s.showOwner ? _owner?.id : null,
      uomId: (s.showUnit && _unit != null && _unit!.id > 0 && _unit!.id != p.unit?.id) ? _unit!.id : null,
    );
    return 'Product added to picking successfully';
  }

  Future<String> _saveOrderAdd() async {
    final p = _product!;
    final id = documentId;
    if (id == null) {
      // No order yet: the product starts one.
      await provider.addProductManufacture(
        moveId: pickingTypeId ?? 0,
        productId: p.id,
        quantity: effectiveQuantity,
      );
      return 'Add Product successfully';
    }
    final s = spec;
    final lot = _lotForSave();
    await provider.addComponents(
      productionId: id,
      quantity: effectiveQuantity,
      productId: p.id,
      locationId: _source?.id ?? _context.source?.id ?? 0,
      lotName: lot.createName ?? lot.nameOnLine ?? '',
      lotId: lot.id,
      ownerId: s.showOwner ? _owner?.id : null,
      destinationLocationId: byProduct ? (_destination?.id ?? _context.destination?.id) : null,
      byProduct: byProduct,
    );
    return 'Component added successfully';
  }

  Future<String> _saveCountAdd() async {
    final p = _product!;
    final lot = _lotForSave();
    final lotId =
        lot.id ??
        (lot.createName == null
            ? null
            : await provider.findOrCreateLot(
                productId: p.id,
                name: lot.createName!,
                companyId: companyId,
              ));
    final s = spec;
    await provider.addInventoryCount(
      productId: p.id,
      locationId: _source?.id,
      quantity: effectiveQuantity,
      companyId: companyId,
      lotId: lotId,
      packageId: s.showSourcePackage ? _package?.id : null,
      ownerId: s.showOwner ? _owner?.id : null,
    );
    return 'Added to inventory successfully';
  }

  Future<String> _saveCountEdit() async {
    final s = spec;
    final lot = _lotForSave();
    await provider.updateInventoryQuantity(
      item: editItem!,
      quantity: effectiveQuantity,
      companyId: companyId,
      // A lot typed on a line that has none; one that exists is not changed.
      serialNumber: (s.lotEditable && (lot.createName ?? lot.nameOnLine) != null)
          ? (lot.createName ?? lot.nameOnLine)
          : null,
    );
    return 'Quantity updated successfully';
  }

  /// A change of a many2one field: null when it is as it was.
  LineChange<int>? _changed(LinePlace? now, LinePlace? before) =>
      now?.id == before?.id ? null : LineChange(now?.id);

  /// What the operator changed in the line's other fields: where it goes, its
  /// packages, its owner and its unit — each null when it is as it was.
  LineFieldChanges _fieldChanges() {
    final s = spec;
    return LineFieldChanges(
      source: s.showSourceLocation ? _changed(_source, _initial.source) : null,
      destination: s.showDestinationLocation ? _changed(_destination, _initial.destination) : null,
      package: s.showSourcePackage ? _changed(_package, _initial.package) : null,
      resultPackage: s.showResultPackage ? _changed(_resultPackage, _initial.resultPackage) : null,
      outermostPackage: s.showOutermostPackage ? _changed(_outermostPackage, _initial.outermostPackage) : null,
      owner: s.showOwner ? _changed(_owner, _initial.owner) : null,
      unit: (s.showUnit && s.unitEditable && _unit != null && _unit!.id > 0 && _unit!.id != _initial.unit?.id)
          ? LineChange(_unit!.id)
          : null,
    );
  }

  Future<String> _saveTransferEdit() async {
    final item = editItem!;
    final s = spec;
    if (numbersSerials) {
      // A line with no serial number yet, a quantity above one and a serial number
      // typed: that many serial numbers, counted up from it — the line being edited
      // is the first, and nothing else changed in the form is lost.
      final count = _quantity.toInt();
      final assigned = await provider.assignSerialNumbers(
        item: item,
        firstSerial: _lotName.trim(),
        count: count,
        changes: _fieldChanges(),
      );
      return assigned == 1 ? '1 serial number assigned' : '$assigned serial numbers assigned';
    }
    final lot = _lotForSave();

    // The lot: a lot chosen, or a name typed — whichever differs from the line's.
    LineChange<int>? lotChange;
    LineChange<String>? lotNameChange;
    if (s.lot != LotInput.none) {
      if (lot.id != null) {
        lotChange = lot.id == _initial.lot?.id ? null : LineChange(lot.id);
      } else if (lot.createName != null) {
        final created = await provider.findOrCreateLot(
          productId: item.productId,
          name: lot.createName!,
          companyId: companyId,
        );
        if (created != null && created != _initial.lot?.id) lotChange = LineChange(created);
      } else if (lot.nameOnLine != null && lot.nameOnLine != _initial.lotName) {
        lotNameChange = LineChange(lot.nameOnLine);
      } else if (_lot == null && _initial.lot != null && _lotName.isEmpty) {
        lotChange = const LineChange<int>(null);
      }
    }

    final quantityChanged = effectiveQuantity != item.quantity;
    final changes = _fieldChanges();
    await provider.updateTransferLine(
      item: item,
      // Unchanged, it is not written: that would mark the line picked. A row that is
      // only a demand needs it, for its line to be made.
      quantity: (quantityChanged || item.isDemandOnly) ? effectiveQuantity : null,
      companyId: companyId,
      source: changes.source,
      destination: changes.destination,
      package: changes.package,
      resultPackage: changes.resultPackage,
      outermostPackage: changes.outermostPackage,
      owner: changes.owner,
      lot: lotChange,
      lotName: lotNameChange,
      unit: changes.unit,
    );
    return 'Quantity updated successfully';
  }
}
