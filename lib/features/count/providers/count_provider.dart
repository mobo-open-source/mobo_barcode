import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../../core/odoo/odoo_compat.dart';

import 'package:flutter/material.dart';
import 'package:mobo_barcode/shared/helper/serial_queue.dart';
import 'package:open_file/open_file.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../operations/models/manufacturing_item.dart';
import '../model/inventory_item_model.dart';
import '../model/manufacturing_scope.dart';
import '../services/barcode_scan_resolver.dart';
import '../services/count_inventory_service.dart';
import '../services/demand_memory.dart';
import '../services/put_in_pack.dart';
import '../services/return_errors.dart';
import '../services/scan_rules.dart';
import 'package:mobo_barcode/core/exceptions/readable_error.dart';
import '../../../core/exceptions/app_exceptions.dart';
import '../../../shared/services/warehouse_services.dart';

/// Manages inventory items for both inventory-count mode and picking/manufacturing
/// mode, including barcode scanning, quantity updates, validation, and RFID batch
/// buffering.
class CountProvider extends ChangeNotifier {
  bool _disposed = false;

  /// Notifies listeners unless this object has already been disposed.
  ///
  /// Async work can outlive the widget that owns this notifier; calling
  /// [notifyListeners] after dispose throws, so notifications go through here.
  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Processed-quantity field on `stock.move.line`: `qty_done` on Odoo 16,
  /// renamed to `quantity` in Odoo 17. [OdooCompat.current] caches after the
  /// first resolution, so awaiting this per use is cheap.
  Future<String> get _qtyField async =>
      (await OdooCompat.current()).moveLineQty;

  /// Whether the server has `stock.move.line.picked` (Odoo 17+). Setting a
  /// quantity without it leaves the line unpicked on 17+, so validation would
  /// not consider the scan done.
  Future<bool> get _hasPicked async => (await OdooCompat.current()).hasPicked;

  /// Adds an unplanned component to manufacturing order [productionId]: a
  /// product being scanned that has no `stock.move` on the MO yet (it is not
  /// in the BOM, or every existing move for it is already fully consumed).
  ///
  /// Creates the underlying `stock.move` itself before the `stock.move.line`
  /// that records the scan, rather than creating a line with only
  /// `production_id`/`raw_material_production_id` set and no `move_id`.
  ///
  /// That used to be the only path here, on the assumption that Odoo links
  /// the orphan line up automatically — which `stock_barcode_mrp`'s own
  /// `stock.move.line.create()` override does, but **only from Odoo 17
  /// on** (verified in that module's `models/stock_move_line.py` on 17, 18
  /// and 19). Odoo 16's `stock_barcode_mrp` has no such override — its
  /// `stock.move.line.py` there only adds a field to the barcode payload —
  /// and core `stock.move.line.create()` only auto-creates a move via
  /// `picking_id`, never `production_id`. So on 16 the scanned line was
  /// created with `move_id = False` and stayed that way permanently:
  /// invisible to `mrp.production.move_raw_ids.move_line_ids`, which is what
  /// `button_mark_done` actually consumes — the scan was silently lost the
  /// moment the MO was validated. Creating the move explicitly here removes
  /// the dependency on that Odoo-17+-only server behaviour entirely, so the
  /// same code path is correct on 16 through 19.
  ///
  /// This is the only way a line is added to an order: the form's "Add
  /// component", and every scan that has no line to count on (a product, a
  /// serial, a second lot). Each used to build its own line, and the ones that
  /// sent no `move_id` were lost on Community, where nothing links them:
  /// accepted by the server, never listed, and never consumed.
  ///
  /// The line's own places are what Odoo's barcode client sends
  /// (`barcode_mrp_model.js` `_defaultLocation` / `_defaultDestLocation`): a
  /// component leaves [sourceLocationId] (the order's own when not given) and goes
  /// to the Production location; a by-product the other way round, to
  /// [destinationLocationId]. Sending the order's finished-goods location as a
  /// component's destination made it a Stock-to-Stock move, so the stock was
  /// never consumed at Mark as Done even though the line was picked.
  ///
  /// [picked] is on by default: a line left unpicked reads as 0 done and, from 17
  /// on, is deleted along with its move when the order is marked done.
  Future<int> _createManufactureMoveWithLine({
    required int productionId,
    required int productId,
    required double qty,
    int? lotId,
    String? lotName,
    bool picked = true,
    int? sourceLocationId,
    int? destinationLocationId,
    int? ownerId,
    bool byProduct = false,
    Map<String, dynamic> extraLineValues = const {},
  }) async {
    final moRows = await callKw({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [productionId],
        [
          'location_src_id',
          'location_dest_id',
          'production_location_id',
          'picking_type_id',
          'move_raw_ids',
          'move_byproduct_ids',
          'company_id',
        ],
      ],
      'kwargs': {},
    });
    final mo = (moRows as List).first as Map;
    final productionLocation = _relationId(mo['production_location_id']);
    // Where the product is taken from, and where it goes.
    final locationSrc = byProduct
        ? productionLocation
        : (sourceLocationId != null && sourceLocationId > 0
              ? sourceLocationId
              : _relationId(mo['location_src_id']));
    final locationDest = byProduct
        ? (destinationLocationId ?? _relationId(mo['location_dest_id']))
        : productionLocation;
    final pickingTypeId = _relationId(mo['picking_type_id']);
    final moveRawIds =
        (mo[byProduct ? 'move_byproduct_ids' : 'move_raw_ids'] as List?)
            ?.cast<int>() ??
        const [];
    // The MO's own company — not whatever company the app's switcher
    // currently has selected (`getSelectedCompanyId()`), which can differ
    // and would fail `check_company` against `raw_material_production_id`/
    // `location_id` below, both of which are always the MO's real company.
    final moCompanyId = _relationId(mo['company_id']);

    // A component already having no *line* yet does not mean it has no
    // *move* — lines are commonly only created on reservation, not at MO
    // confirmation. `stock_barcode_mrp`'s own `stock.move.line.create()`
    // override (17+) makes exactly this same check — "candidate_moves =
    // ml.production_id.move_raw_ids; move = candidate_moves.filtered(product
    // match)" — before ever creating a new move. Skipping it, as this used
    // to, created a second, duplicate `stock.move` for a component the BOM
    // already demands.
    int? moveId;
    if (moveRawIds.isNotEmpty) {
      final existingMoves = await callKw({
        'model': 'stock.move',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', moveRawIds],
            ['product_id', '=', productId],
            // A line must not be hung on a move that is already closed.
            ['state', 'not in', ['done', 'cancel']],
          ],
        ],
        'kwargs': {
          'fields': ['id'],
          'limit': 1,
        },
      });
      if (existingMoves is List && existingMoves.isNotEmpty) {
        moveId = (existingMoves.first as Map)['id'] as int;
      }
    }

    if (moveId == null) {
      final compat = await OdooCompat.current();
      final company = moCompanyId ?? await OdooSessionManager.getSelectedCompanyId();

      final productRows = await callKw({
        'model': 'product.product',
        'method': 'read',
        'args': [
          [productId],
          ['display_name', 'uom_id'],
        ],
        'kwargs': {},
      });
      final product = (productRows as List).first as Map;
      final uomId = _relationId(product['uom_id']);
      final rawDisplayName = product['display_name'];
      final displayName =
          (rawDisplayName is String && rawDisplayName.isNotEmpty)
              ? rawDisplayName
              : 'Component';

      final createdMove = await callKw({
        'model': 'stock.move',
        'method': 'create',
        'args': [
          {
            // Mirrors `StockMoveLine._prepare_stock_move_vals` (core +
            // `stock_barcode_mrp`'s MRP override) closely enough to satisfy
            // every required field on `stock.move` without depending on that
            // override actually running server-side. Odoo 19 dropped
            // `name` from `stock.move` altogether (see
            // [OdooCompat.hasMoveNameField]) — passing it there raises
            // "Invalid field 'name' in 'stock.move'".
            if (compat.hasMoveNameField) 'name': 'New Move: $displayName',
            'product_id': productId,
            'product_uom_qty': qty,
            compat.moveUomField: ?uomId,
            'location_id': ?locationSrc,
            'location_dest_id': ?locationDest,
            'state': 'assigned',
            'company_id': company,
            // A by-product is the order's own output, a component its input.
            if (byProduct)
              'production_id': productionId
            else
              'raw_material_production_id': productionId,
            'picking_type_id': ?pickingTypeId,
          },
        ],
        'kwargs': {},
      });
      moveId =
          createdMove is List ? createdMove.first as int : createdMove as int;
    }

    await callKw({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'move_id': moveId,
          'production_id': productionId,
          'product_id': productId,
          await _qtyField: qty,
          if (await _hasPicked) 'picked': picked,
          'location_id': ?locationSrc,
          'location_dest_id': ?locationDest,
          'lot_id': ?lotId,
          if (lotName != null && lotName.isNotEmpty) 'lot_name': lotName,
          'owner_id': ?ownerId,
          ...extraLineValues,
        },
      ],
      'kwargs': {},
    });

    return moveId;
  }

  /// Sends every RPC the scan and line logic makes; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  final CountInventoryService _service;

  /// Creates a [CountProvider] backed by the given [_service].
  CountProvider(this._service);

  final List<InventoryItem> _items = [];
  bool _isLoading = false;
  String? _error;
  Object? _loadError;
  bool _isPickingMode = false;
  int? _currentPickingId;
  int? _pickingLocationId;
  int? _pickingLocationDestId;

  /// The Odoo state of the currently loaded picking (e.g. [done], [assigned]).
  String? currentPickingState;

  /// The item representing the finished product being produced, if in manufacturing mode.
  InventoryItem? producingProd;

  /// Serializes every scan (camera-driven or RFID-buffered) so that two
  /// scans arriving close together — a multi-barcode capture, a fast
  /// scan-scan-scan session, or an RFID burst — are applied to Odoo one at a
  /// time instead of racing. Racing scans of the same product could both read
  /// "0 done" and both write "1 done" instead of "2".
  final SerialQueue _scanQueue = SerialQueue();

  final List<String> _receivedRFIDs = [];
  final List<String> _totalRFIDs = [];

  /// Barcodes completed and still pending within the current scan burst.
  /// Reset to 0/0 once the queue drains, which is what hides the batch
  /// progress overlay between bursts.
  int _barcodesProcessed = 0;
  int _barcodesToProcess = 0;

  /// All currently loaded inventory items.
  List<InventoryItem> get items => _items;

  /// Whether the item list is empty.
  bool get isEmpty => _items.isEmpty;

  /// Whether a network operation is in progress.
  bool get isLoading => _isLoading;

  /// The last error message, or null if the last operation succeeded.
  String? get error => _error;

  /// The exception from the last failed screen load ([fetchItems],
  /// [fetchPickingItems], [load]), or null once one succeeds.
  ///
  /// Unlike [error] it is not consumed by showing a snackbar, so a screen can
  /// keep its error state up — with the failure's real type, not a message
  /// already flattened to a string — until a retry gets through.
  Object? get loadError => _loadError;

  /// Drops the stored error once it has been shown.
  ///
  /// This provider is app-wide, so an error left behind by a failed operation
  /// otherwise survives navigation and even an account switch, and resurfaces
  /// on whichever screen reads it next.
  void clearError() {
    if (_error == null) return;
    _error = null;
    _safeNotify();
  }

  bool _isPackingEnabled = false;

  /// Whether the provider is operating in picking mode (stock.move.line based).
  bool get isPickingMode => _isPickingMode;

  /// Whether the [Put in Pack] action is enabled for the current picking.
  bool get isPackingEnabled => _isPackingEnabled;

  /// The ID of the currently loaded picking or manufacturing order.
  int? get currentPickingId => _currentPickingId;

  /// Whether the open document is a batch transfer rather than a single one.
  bool get isBatch => _isBatch;

  /// The manufacturing order on screen, or null when it is not an order.
  int? get manufacturingId => _manufacturingId;

  /// The source location ID of the current picking.
  int? get pickingLocationId => _pickingLocationId;

  /// The destination location ID of the current picking.
  int? get pickingLocationDestId => _pickingLocationDestId;

  /// An unmodifiable view of all RFID barcodes received in the current session.
  List<String> get receivedRFIDs => List.unmodifiable(_receivedRFIDs);

  /// An unmodifiable view of all RFID barcodes received across the lifetime of this provider.
  List<String> get totalRFIDs => List.unmodifiable(_totalRFIDs);

  /// Number of barcodes processed so far in the current batch.
  int get barcodesProcessed => _barcodesProcessed;

  /// Total number of barcodes to process in the current batch.
  int get barcodesToProcess => _barcodesToProcess;

  /// Whether the UI is blocked while a batch of barcodes is being processed.
  bool get isUIBlocked => _scanQueue.isBusy;

  /// Operations in flight that the list should show as pending — an added
  /// product, a refresh after a scan — beyond the scans in the queue.
  int _operations = 0;

  /// Runs [run] as a pending operation: [pendingCards] counts it until it
  /// finishes, however it finishes.
  Future<T> _tracked<T>(Future<T> Function() run) async {
    _operations++;
    _safeNotify();
    try {
      return await run();
    } finally {
      _operations--;
      _safeNotify();
    }
  }

  /// Saves of the Producing card in flight: its quantity or lot being written,
  /// or a lot being generated.
  int _producingOps = 0;

  /// Whether the Producing card is being saved. It shows a sheen and holds off
  /// taps until the save — and the refresh that follows it — is done.
  bool get isSavingProducing => _producingOps > 0;

  /// Runs [run] as a save of the Producing card: [isSavingProducing] holds for
  /// as long as it takes, however it ends.
  Future<T> _savingProducing<T>(Future<T> Function() run) async {
    _producingOps++;
    _safeNotify();
    try {
      return await run();
    } finally {
      _producingOps--;
      _safeNotify();
    }
  }

  /// How many shimmering placeholder cards the list should show at its head: one
  /// for each barcode still being processed (up to three), or one for an added
  /// product or a refresh in flight, or none.
  ///
  /// The list keeps its rows meanwhile; nothing blanks to the loading shimmer.
  int get pendingCards {
    if (_scanQueue.isBusy) {
      final left = _barcodesToProcess - _barcodesProcessed;
      return left < 1 ? 1 : (left > 3 ? 3 : left);
    }
    return _operations > 0 ? 1 : 0;
  }

  /// Whether a scan, an added product or a refresh is in flight.
  bool get isWorking => pendingCards > 0;

  /// Counts the loads started, so that a slow one can tell it is no longer the
  /// one on screen: this provider is shared by every counting, transfer and
  /// manufacturing screen, and an answer for the screen just left must not
  /// replace the rows of the one now open.
  int _loadSeq = 0;

  /// Whether what each row was asked for has been read for the visit on screen.
  /// Until then a reload is still the first opening.
  bool _demandKnown = false;

  /// Fetches inventory counts from Odoo for the given [companyId].
  ///
  /// Pass [silent] as true to refresh data without triggering the loading shimmer.
  Future<void> fetchItems({required int companyId, bool silent = false}) =>
      silent
      ? _tracked(() => _fetchItems(companyId: companyId, silent: true))
      : _fetchItems(companyId: companyId, silent: false);

  Future<void> _fetchItems({
    required int companyId,
    required bool silent,
  }) async {
    final load = ++_loadSeq;
    // A refresh that overtakes the opening load takes over its shimmer, and the
    // error screen should it fail.
    silent = silent && !_isLoading;
    if (!silent) {
      _isLoading = true;
      _safeNotify();
    }
    _error = null;
    _loadError = null;
    _manufacturingId = null;
    currentPickingState = null;
    _currentPickingId = null;
    // Scan-scoped state belongs to one picking: a stale last-scanned
    // product or lot policy from the previous screen would otherwise
    // steer the next picking's first tracking-number scan.
    _lastScannedProductId = null;
    _lotPolicy = null;
    _lotPolicyFetchedFor = null;
    _resetScannedLocations();
    _isPickingMode = false;

    try {
      final results = await _service.fetchInventoryCounts(companyId: companyId);
      if (load != _loadSeq) return;
      _items.clear();

      for (final res in results) {
        _items.add(InventoryItem.fromOdoo(res));
      }

      if (!silent) {
        _isLoading = false;
      }
      _safeNotify();
    } catch (e) {
      if (load != _loadSeq) return;
      if (!silent) {
        _isLoading = false;
        // A background refresh that fails keeps the list on screen; only a
        // visible load has an error screen to show.
        _loadError = e;
      }
      _error = e.toString();
      _safeNotify();
    }
  }

  /// Manufacturing component items for the current production order.
  List<ManufacturingItem> itemsss = [];

  /// The most recently scanned manufacturing item.
  ManufacturingItem? lastScanned;

  /// Product id of the line most recently touched by a scan on the picking
  /// screen.
  ///
  /// Odoo's barcode client resolves an unrecognised barcode against the
  /// *previously scanned* line — `previousProduct` in
  /// `barcode_model.js._processBarcode` — so a tracking number is attached to
  /// the product the operator just scanned rather than to whichever tracked
  /// line happens to sit first in the list. Null until a product scan lands,
  /// and cleared whenever the screen loads a different picking.
  int? _lastScannedProductId;

  /// The location the operator scanned as where stock is being taken from, and
  /// its name for messages. Odoo's `this.location`: later product and lot scans
  /// are read against it, and a new line starts out there.
  int? _scannedSourceLocationId;
  String? _scannedSourceLocationName;

  /// Move lines a scanned destination location has already been applied to, so
  /// the next destination scan moves only what was scanned since — Odoo's
  /// `previousScannedLines`.
  final Set<int> _destinationScannedLineIds = {};

  /// `picking_type_code` of the picking (or batch) on screen, keyed by the id
  /// it was read for.
  String? _pickingTypeCode;
  int? _pickingTypeCodeFetchedFor;

  /// Scan-scoped state, readable and settable from tests.
  @visibleForTesting
  int? get lastScannedProductId => _lastScannedProductId;
  @visibleForTesting
  set lastScannedProductId(int? value) => _lastScannedProductId = value;
  @visibleForTesting
  int? get scannedSourceLocationId => _scannedSourceLocationId;
  @visibleForTesting
  set scannedSourceLocationId(int? value) => _scannedSourceLocationId = value;

  /// Whether the transfer on screen is a batch of transfers.
  bool _isBatch = false;

  /// The first transfer of the batch on screen and its locations: what a line
  /// added to the batch starts from when nothing says which transfer it is for.
  /// Odoo's batch client does the same — "Get the first picking as a reference
  /// for some fields the batch hasn't" — because a batch has no source and
  /// destination of its own.
  ({int pickingId, int locationId, int locationDestId})? _batchReference;

  /// What each row of the transfer on screen was asked for, so a scan does not
  /// replace the demand with the quantity just scanned.
  final DemandMemory _demand = DemandMemory();

  /// Forgets what the previous visit scanned and what it was asked for.
  void _resetScannedLocations() {
    _demand.clear();
    _demandKnown = false;
    _batchReference = null;
    _scannedSourceLocationId = null;
    _scannedSourceLocationName = null;
    _destinationScannedLineIds.clear();
    _pickingTypeCode = null;
    _pickingTypeCodeFetchedFor = null;
  }

  /// Cached `use_create_lots` / `use_existing_lots` for the picking (or batch)
  /// currently on screen, keyed by the id it was fetched for.
  ///
  /// Both are `related` fields on `stock.picking` in every supported release
  /// (16 through 19, verified in `stock/models/stock_picking.py`), and drive
  /// Odoo's own `canCreateNewLot` / `useExistingLots` guards.
  ({bool createLots, bool existingLots})? _lotPolicy;
  int? _lotPolicyFetchedFor;

  /// All manufacturing items that are BOM components (have a [bomLineId]).
  List<ManufacturingItem> get components =>
      itemsss.where((e) => e.bomLineId != null).toList();

  /// All manufacturing items that represent finished products (no [bomLineId]).
  List<ManufacturingItem> get finished =>
      itemsss.where((e) => e.bomLineId == null).toList();

  /// The manufacturing order on screen, or null when the screen is a transfer
  /// or the inventory count. Set by [load].
  int? _manufacturingId;

  /// Whether a serial-tracked order is held to one unit on this release (17 and
  /// 18). Read with the order, for the card's "+N" and the edit sheet.
  bool _serialSingleUnit = false;

  /// Whether the order being produced is serial-tracked and held to one unit on
  /// this release, so "+" on the Producing card stops at 1.
  bool get producingLimitedToOneUnit =>
      producingProd?.tracking == 'serial' && _serialSingleUnit;

  /// The refusal for a scan on a finished or cancelled order, or null when the
  /// order is open. Odoo's barcode screen blocks them the same way
  /// (`_processBarcode`: "This picking is already done"); there is nothing on a
  /// closed order for a scan to land on.
  Map<String, dynamic>? _closedOrderRefusal() {
    if (_manufacturingId == null) return null;
    final state = currentPickingState;
    if (state != 'done' && state != 'cancel') return null;
    return {
      'success': false,
      'reason': 'order_closed',
      'message': state == 'done'
          ? 'This order is already done'
          : 'This order is cancelled',
    };
  }

  /// Whether the manufacturing order on screen is still a draft: it has its
  /// components as demand, but nothing is reserved and nothing can be produced
  /// until it is confirmed.
  bool get isManufacturingDraft =>
      _manufacturingId != null && currentPickingState == 'draft';

  /// Loads the manufacturing order identified by [moId]: its components, its
  /// by-products and the finished-product card.
  ///
  /// The rows are the order's own moves, not just its move lines. A component
  /// only gets a move line once the order is confirmed *and* stock is
  /// reserved, so a draft order — or a confirmed one waiting for stock — has
  /// demand on its moves and no lines at all; listing lines alone left that
  /// screen empty. A move with no line is listed as a demand row with nothing
  /// done, as on a draft transfer (see [InventoryItem.fromMove]).
  ///
  /// [keepScanState] is for the refresh that follows a scan on the order
  /// already on screen; see [fetchPickingItems].
  ///
  /// [silent] is for a refresh the operator is watching — after a scan, or a tap
  /// on the stepper of the Producing card: the screen stays as it is, with no
  /// loading shimmer, and the new rows replace the old ones in one step. A
  /// failure then leaves what was on screen and is reported through [error].
  Future<void> load(
    int moId, {
    bool keepScanState = false,
    bool silent = false,
    bool showPending = true,
  }) {
    // A silent refresh is a pending operation: the list shimmers a card at its
    // head while it runs — unless [showPending] is false, for a refresh that is
    // not about to add a row (the Producing card's own save shows its own sheen).
    return silent && showPending
        ? _tracked(() => _loadManufacturing(moId, keepScanState, true))
        : _loadManufacturing(moId, keepScanState, silent);
  }

  Future<void> _loadManufacturing(
    int moId,
    bool keepScanState,
    bool silent,
  ) async {
    final load = ++_loadSeq;
    silent = silent && !_isLoading;
    try {
      final keepState =
          keepScanState && _isPickingMode && _currentPickingId == moId;
      if (!silent) _isLoading = true;
      _error = null;
      _loadError = null;
      if (!silent) currentPickingState = null;
      _isPickingMode = true;
      _isPackingEnabled = false;
      _currentPickingId = moId;
      _manufacturingId = moId;
      if (!keepState) {
        // A stale last-scanned product or lot policy from the previous screen
        // would otherwise steer the next order's first tracking-number scan.
        _lastScannedProductId = null;
        _lotPolicy = null;
        _lotPolicyFetchedFor = null;
        _resetScannedLocations();
      }
      if (!silent) {
        producingProd = null;
        _items.clear();
        _safeNotify();
      }

      final scope = await _service.fetchManufacturingScope(moId);
      if (load != _loadSeq) return;
      currentPickingState = scope.state;
      final compat = await OdooCompat.current();
      if (load != _loadSeq) return;
      _serialSingleUnit = !compat.moSerialAllowsMoreThanOne;
      final results = await _service.fetchItems(moId, scope: scope);
      // The moves with no line yet. The lines above are what matters: failing
      // to read these must not blank the screen.
      List<Map<String, dynamic>> demands = const [];
      try {
        demands = await _service.fetchManufacturingDemandMoves([
          ...scope.rawMoveIds,
          ...scope.byProductMoveIds,
        ]);
      } catch (_) {
        // The lines are still listed, without their demand.
      }
      if (load != _loadSeq) return;

      // Which kind of row a line is comes from its move's place on the order —
      // `move_raw_ids`, `move_byproduct_ids`, or the finished product's own
      // move. It used to be guessed from the line's *product* (and before that
      // from the move's display name, "Production>Stock", which only matched
      // on a server whose locations were named exactly that in English); the
      // order knows, in every release and every language.
      final components = <InventoryItem>[];
      final byProducts = <InventoryItem>[];
      InventoryItem? finishedLine;

      for (final res in results) {
        final moveId = _relationId(res['move_id']);
        final item = _demand.line(
          InventoryItem.fromMoveLine(res).copyWith(moveId: moveId),
          moveId: moveId,
          // Only Odoo 16's server carries the reservation itself.
          isOdoo16Line: res.containsKey('reserved_uom_qty'),
          reloading: _demandKnown,
        );

        if (moveId != null && scope.finishedMoveIds.contains(moveId)) {
          finishedLine = item;
        } else if (moveId != null && scope.byProductMoveIds.contains(moveId)) {
          byProducts.add(item.copyWith(isByProduct: true));
        } else {
          components.add(item);
        }
      }

      final demandRows = [
        for (final move in demands) InventoryItem.fromMove(move),
      ];
      _demand.rememberDemands(demandRows);
      _demandKnown = true;
      for (final row in demandRows) {
        if (scope.byProductMoveIds.contains(row.moveId)) {
          byProducts.add(row.copyWith(isByProduct: true));
        } else {
          components.add(row);
        }
      }

      final card = await _finishedProductCard(moId, scope, finishedLine);
      if (load != _loadSeq) return;

      _items
        ..clear()
        ..addAll(_inMoveOrder(components, scope.rawMoveIds))
        ..addAll(_inMoveOrder(byProducts, scope.byProductMoveIds));
      producingProd = card;
      currentPickingState = scope.state;

      _isLoading = false;
      _safeNotify();
    } catch (e) {
      if (load != _loadSeq) return;
      // Left set, `_isLoading` kept the screen on its shimmer for good.
      _isLoading = false;
      if (silent) {
        // The screen is still showing the order; say what went wrong without
        // taking it away.
        _error = e.toString();
      } else {
        _loadError = e;
      }
      _safeNotify();
    }
  }

  /// [rows] in the order the order's moves come in (`sequence, id` — the BoM's
  /// own order), so a line and a demand row for neighbouring components sit
  /// where Odoo's form puts them instead of lines first and demands last.
  /// Rows of the same move keep the order they came in.
  List<InventoryItem> _inMoveOrder(
    List<InventoryItem> rows,
    List<int> moveOrder,
  ) {
    int rank(InventoryItem row) {
      final position = moveOrder.indexOf(row.moveId ?? -1);
      return position < 0 ? moveOrder.length : position;
    }

    final indexed = [for (var i = 0; i < rows.length; i++) (i, rows[i])];
    indexed.sort((a, b) {
      final byMove = rank(a.$2).compareTo(rank(b.$2));
      return byMove != 0 ? byMove : a.$1.compareTo(b.$1);
    });
    return [for (final entry in indexed) entry.$2];
  }

  /// The finished-product card: what is being made, [ManufacturingScope.qtyProducing]
  /// of [ManufacturingScope.productQty] done.
  ///
  /// Taken from the finished product's move line when there is one, which
  /// carries the lot being produced; otherwise built from the order and its
  /// product, because a draft order has no such line yet.
  Future<InventoryItem?> _finishedProductCard(
    int moId,
    ManufacturingScope scope,
    InventoryItem? finishedLine,
  ) async {
    InventoryItem? card;
    if (finishedLine != null) {
      card = finishedLine.copyWith(
        quantity: scope.qtyProducing,
        theoreticalQuantity: scope.productQty,
      );
    } else {
      final productId = scope.productId;
      if (productId == null) return null;
      final product = await _service.fetchProductionProduct(productId);
      if (product == null) return null;
      card = InventoryItem.fromProduction(
        productionId: moId,
        product: product,
        qtyProducing: scope.qtyProducing,
        productQty: scope.productQty,
      );
    }

    // The lot being produced is a field of the order, whether or not its
    // finished-product line exists yet — and on a done order it is the line
    // that may lag behind it.
    if (scope.lotProducingIds.isNotEmpty) {
      try {
        final lots = await callKw({
          'model': 'stock.lot',
          'method': 'read',
          'args': [
            scope.lotProducingIds,
            ['name'],
          ],
          'kwargs': const {},
        });
        if (lots is List && lots.isNotEmpty) {
          final names = [
            for (final lot in lots.whereType<Map>())
              if (lot['name'] is String) lot['name'] as String,
          ];
          if (names.isNotEmpty) {
            card = card.copyWith(
              lotId: scope.lotProducingIds.first,
              lotName: names.join(', '),
            );
          }
        }
      } catch (_) {
        // The card shows without the lot it is producing.
      }
    }
    return card;
  }

  /// Confirms manufacturing order [moId] if it is still a draft, and says
  /// whether it did.
  ///
  /// Odoo's own barcode screen confirms a draft order the first time anything
  /// is saved to it; a scan or a typed quantity on a draft order has nothing to
  /// land on until then (no move lines, and `qty_producing` is not propagated
  /// while draft). The state on screen can be old — the order may have been
  /// confirmed from Odoo meanwhile — so the server is asked rather than
  /// trusted.
  Future<bool> _confirmManufacturingIfDraft(int moId) async {
    final scope = await _service.fetchManufacturingScope(moId);
    if (!scope.isDraft) return false;
    await _service.confirmProduction(moId);
    currentPickingState = 'confirmed';
    return true;
  }

  /// Increments the [doneQty] of [item] by one and persists the change to Odoo.
  Future<void> increment(ManufacturingItem item) async {
    item.doneQty += 1;
    lastScanned = item;

    await _service.updateQty(item.id, item.doneQty);
    _safeNotify();
  }

  /// Validates the manufacturing order identified by [moId].
  Future<void> validate(int moId) async {
    await _service.validate(moId);
  }

  /// Puts the processed lines of the transfer — or batch — on screen in a pack
  /// and refreshes the list, as the Put in Pack button of Odoo's barcode screen
  /// does. See [PutInPack] for what that involves on each release.
  ///
  /// Answers `{success, reason, message}`, the shape a scan result has, so the
  /// button and the `O-BTN.pack` command barcode report it the same way.
  Future<Map<String, dynamic>> putInPack() async {
    final id = _currentPickingId;
    if (id == null) {
      return {
        'success': false,
        'reason': 'Put in Pack',
        'message': 'Open a transfer first',
      };
    }

    final result = await PutInPack.run(
      id: id,
      isBatch: _isBatch,
      compat: await OdooCompat.current(),
    );
    if (result.packed) {
      // Reloaded as the same visit, so what the scans so far set survives — and
      // silently, so the rows stay up while the packed ones come in.
      await fetchPickingItems(pickingId: id, isBatch: _isBatch, silent: true);
    }
    return {
      'success': result.packed,
      'reason': 'Put in Pack',
      'message': result.message,
    };
  }

  /// Fetches [stock.move.line] records for the picking identified by [pickingId].
  ///
  /// Sets the provider into picking mode and resolves source/destination location IDs
  /// from the picking header record.
  ///
  /// Scan-scoped state — the product scanned last, the source location the
  /// operator scanned, the lot policy, what each row was asked for — belongs to
  /// one visit to one picking. Reloading the picking already on screen keeps it:
  /// a scan is followed by a reload, and clearing it there meant a lot barcode
  /// scanned right after its product no longer knew which product that was, and
  /// a line scanned once no longer knew how many it was meant to have. Opening
  /// the picking afresh — [newVisit] — or another one clears it.
  Future<void> fetchPickingItems({
    required int pickingId,
    bool isManufacture = false,
    bool isBatch = false,
    bool newVisit = false,
    bool silent = false,
  }) async {
    // A refresh the operator is watching — after a scan or an added product —
    // is silent: the rows stay up, a pending card shimmers at the head of the
    // list, and the new rows replace the old in one step.
    if (silent) {
      _operations++;
      _safeNotify();
    }
    try {
      await _fetchPickingItems(
        pickingId: pickingId,
        isManufacture: isManufacture,
        isBatch: isBatch,
        newVisit: newVisit,
        silent: silent,
      );
    } finally {
      if (silent) {
        _operations--;
        _safeNotify();
      }
    }
  }

  Future<void> _fetchPickingItems({
    required int pickingId,
    required bool isManufacture,
    required bool isBatch,
    required bool newVisit,
    required bool silent,
  }) async {
    final load = ++_loadSeq;
    silent = silent && !_isLoading;
    final keepState =
        !newVisit && _isPickingMode && _currentPickingId == pickingId;
    if (!silent) _isLoading = true;
    _error = null;
    _loadError = null;
    _manufacturingId = null;
    _isPickingMode = true;
    _isBatch = isBatch;
    if (!silent) currentPickingState = null;
    // Whether packing is on is the user's, not the picking's, and the same visit
    // asks again below: until the answer is back the last one stands, so Put in
    // Pack does not drop out of the bar and return on every reload. Only another
    // picking's visit starts from "off".
    if (!keepState) _isPackingEnabled = false;
    _pickingLocationId = null;
    _pickingLocationDestId = null;
    _currentPickingId = pickingId;
    if (!keepState) {
      // A stale last-scanned product or lot policy from the previous screen
      // would otherwise steer the next picking's first tracking-number scan.
      _lastScannedProductId = null;
      _lotPolicy = null;
      _lotPolicyFetchedFor = null;
      _resetScannedLocations();
    }
    if (!silent) _safeNotify();
    try {
      final enabled = await _service.isPackingEnabled();
      if (load != _loadSeq) return;
      _isPackingEnabled = enabled;
      _safeNotify();

      if (isBatch) {
        // A batch groups pickings that may sit at different locations, so
        // there is no single source/destination pair to resolve — the
        // location-assignment heuristics that key off those two IDs simply
        // stay off, the same way they do when a single picking's own lookup
        // comes back empty.
        final batchDetails = await _service.fetchBatchDetails(
          batchId: pickingId,
        );
        if (load != _loadSeq) return;
        currentPickingState = batchDetails['state'];
        final reference = await _readBatchReference(batchDetails);
        if (load != _loadSeq) return;
        _batchReference = reference;
      } else {
        final pickingDetails = await _service.fetchPickingDetails(
          pickingId: pickingId,
        );
        if (load != _loadSeq) return;

        final locationId = pickingDetails['location_id'];
        final locationDestId = pickingDetails['location_dest_id'];
        currentPickingState = pickingDetails['state'];
        if (locationId is List && locationId.isNotEmpty) {
          _pickingLocationId = locationId[0] as int?;
        } else if (locationId is int) {
          _pickingLocationId = locationId;
        }

        if (locationDestId is List && locationDestId.isNotEmpty) {
          _pickingLocationDestId = locationDestId[0] as int?;
        } else if (locationDestId is int) {
          _pickingLocationDestId = locationDestId;
        }
      }

      final results = await _service.fetchPickingMoveLines(
        pickingId: pickingId,
        isBatch: isBatch,
      );
      // Demands with no move line yet — what Odoo lists on a draft transfer —
      // follow the real lines, so the screen shows the same products the
      // transfer does. The lines above are what matters: failing to read the
      // demands must not blank the screen.
      List<Map<String, dynamic>> demands = const [];
      if (!isManufacture) {
        try {
          demands = await _service.fetchMovesWithoutLines(
            pickingId: pickingId,
            isBatch: isBatch,
          );
        } catch (_) {
          // The lines are still listed, without the moves that have none.
        }
      }
      if (load != _loadSeq) return;

      final demandRows = [
        for (final move in demands) InventoryItem.fromMove(move),
      ];
      final rows = [
        for (final res in results)
          _demand.line(
            InventoryItem.fromMoveLine(res),
            moveId: _relationId(res['move_id']),
            // Only Odoo 16's server carries the reservation itself.
            isOdoo16Line: res.containsKey('reserved_uom_qty'),
            reloading: _demandKnown,
          ),
        ...demandRows,
      ];
      _demand.rememberDemands(demandRows);
      _demandKnown = true;
      _items
        ..clear()
        ..addAll(rows);

      _isLoading = false;
      _safeNotify();
    } catch (e) {
      if (load != _loadSeq) return;
      _isLoading = false;
      _error = e.toString();
      if (!silent) _loadError = e;
      _safeNotify();
    }
  }

  /// Validates the stock.quant identified by [quantId] and refreshes the item list.
  Future<void> validateQuantAndRefresh({
    required int quantId,
    required int companyId,
  }) async {
    try {
      _isLoading = true;
      _error = null;
      _safeNotify();
      final result = await _service.validateQuant(
        quantId: quantId,
        companyId: companyId,
      );
      final applied = await _handleValidationResult(result, companyId);
      await fetchItems(companyId: companyId);
      if (!applied) throw _countConflict(1);
      _isLoading = false;
      _safeNotify();
    } catch (e) {
      _isLoading = false;
      _error = e.toString();
      _safeNotify();
      rethrow;
    }
  }

  /// Answers what Odoo asks after a count was applied, and says whether the count
  /// went through. It does not when the stock changed since it was entered: Odoo
  /// then opens a conflict screen and applies nothing.
  Future<bool> _handleValidationResult(dynamic result, int companyId) async {
    if (result is Map && result['res_model'] == 'stock.inventory.conflict') {
      return false;
    }
    if (result is Map && result['res_model'] == 'stock.track.confirmation') {
      final context = result['context'] as Map<String, dynamic>?;
      if (context != null) {
        final quantIds = List<int>.from(context['default_quant_ids'] ?? []);
        final productIds = List<int>.from(context['default_product_ids'] ?? []);
        if (quantIds.isNotEmpty && productIds.isNotEmpty) {
          await _service.confirmTracking(
            quantIds: quantIds,
            productIds: productIds,
            companyId: companyId,
          );
        }
      }
    }
    return true;
  }

  /// The error for [count] counts Odoo refused because of a conflict.
  static ValidationException _countConflict(int count) => ValidationException(
    count == 1
        ? 'One count was not applied: the stock changed after it was entered. '
              'Check it and validate again.'
        : '$count counts were not applied: the stock changed after they were '
              'entered. Check them and validate again.',
  );

  /// Validates the picking (or batch transfer, when [isBatch]) identified by
  /// [pickingId]. The caller closes the screen on success, so the lines are not
  /// reloaded here.
  ///
  /// Without [skipBackorder], a [BackorderChoiceNeeded] is thrown when Odoo finds
  /// quantities missing; ask the operator and call this again with the answer.
  Future validatePicking({
    required int pickingId,
    required int companyId,
    bool? skipBackorder,
    bool barcodeTrigger = true,
    bool isBatch = false,
  }) async {
    // Not a load: the rows stay on screen while it runs — the Validate button is
    // what shows it is working — and are not read again afterwards, because the
    // screen closes on success. Reloading them here only put the loading shimmer
    // up, took Put in Pack out of the bar, and showed the transfer as done for a
    // moment before the screen went.
    //
    // A failure is the caller's alone, which words it for the operator. It is not
    // left in [error] as well: that put a second notification up — "Failed to
    // load inventory: …" — for what was not a load.
    _error = null;
    // Barcodes scanned just before the button was tapped are still counted.
    await _scanQueue.idle;
    if (isBatch) {
      await _service.validateBatch(
        batchId: pickingId,
        companyId: companyId,
        skipBackorder: skipBackorder,
        barcodeTrigger: barcodeTrigger,
      );
    } else {
      await _service.validatePicking(
        pickingId: pickingId,
        companyId: companyId,
        skipBackorder: skipBackorder,
        barcodeTrigger: barcodeTrigger,
      );
    }
  }

  /// Saves what the line form changed on a transfer's or an order's line: the
  /// quantity, as [updatePickingQuantity] does — which also creates the line of a
  /// row that was only a demand, and confirms a draft order — and then whichever
  /// of the line's other fields were changed (see
  /// [CountInventoryService.updateMoveLineFields]). The list is read again in
  /// place afterwards.
  Future<void> updateTransferLine({
    required InventoryItem item,
    double? quantity,
    required int companyId,
    LineChange<int>? source,
    LineChange<int>? destination,
    LineChange<int>? package,
    LineChange<int>? resultPackage,
    LineChange<int>? outermostPackage,
    LineChange<int>? owner,
    LineChange<int>? lot,
    LineChange<String>? lotName,
    LineChange<int>? unit,
  }) async {
    final others = [
      source,
      destination,
      package,
      resultPackage,
      outermostPackage,
      owner,
      lot,
      lotName,
      unit,
    ].any((change) => change != null);

    _error = null;
    try {
      // A quantity that did not change is not written: writing it would mark the
      // line picked.
      if (quantity != null) {
        await updatePickingQuantity(
          item: item,
          quantity: quantity,
          companyId: companyId,
        );
      }

      if (others) {
        // The row may have become a line just now, or an order's draft have been
        // confirmed and its rows read again: find the line it is.
        final line = item.moveLineId ?? _items
                  .where(
                    (row) =>
                        row.moveLineId != null &&
                        row.moveId != null &&
                        row.moveId == item.moveId,
                  )
                  .firstOrNull
                  ?.moveLineId;
        if (line == null) {
          throw Exception('The line could not be found to save its fields.');
        }
        await _service.updateMoveLineFields(
          moveLineId: line,
          source: source,
          destination: destination,
          package: package,
          resultPackage: resultPackage,
          outermostPackage: outermostPackage,
          owner: owner,
          lot: lot,
          lotName: lotName,
          unit: unit,
        );
      }

      final moId = _manufacturingId;
      if (moId != null) {
        await _loadManufacturing(moId, true, true);
      } else if (_currentPickingId != null) {
        await _fetchPickingItems(
          pickingId: _currentPickingId!,
          isManufacture: false,
          isBatch: _isBatch,
          newVisit: false,
          silent: true,
        );
      }
    } catch (e) {
      _error = e.toString();
      _safeNotify();
      rethrow;
    }
  }

  /// Gives the transfer line [item]'s move [count] serial numbers, counted up from
  /// [firstSerial], a line each — Odoo's **Assign Serial Numbers** (see
  /// [CountInventoryService.assignSerialNumbers]) — and reads the list again in
  /// place, so the new lines show. Returns how many were assigned.
  ///
  /// A failure is not put on [error]: the caller shows it, and `error` is shown by
  /// the inventory page under its own "couldn't load" wording as well.
  Future<int> assignSerialNumbers({
    required InventoryItem item,
    required String firstSerial,
    required int count,
    LineFieldChanges? changes,
  }) async {
    final moveId = item.moveId;
    if (moveId == null) {
      throw StateError('This line has no move to assign serial numbers to.');
    }
    final assigned = await _service.assignSerialNumbers(
      moveId: moveId,
      firstSerial: firstSerial,
      count: count,
      // The line being edited is the first to be numbered, and what else was
      // changed in the form goes on every line numbered.
      preferredLineId: item.moveLineId,
      changes: changes,
    );

    final pickingId = _currentPickingId;
    if (_isPickingMode && pickingId != null) {
      await _fetchPickingItems(
        pickingId: pickingId,
        isManufacture: false,
        isBatch: _isBatch,
        newVisit: false,
        silent: true,
      );
    }
    return assigned;
  }

  /// Whether [item] can be deleted — Odoo's `lineCanBeDeleted`.
  ///
  /// On a transfer or an order, a line the operator added, with nothing reserved
  /// for it; a line that was reserved is a demand, and stays (Odoo hides the trash
  /// button and the form's Delete for it, `hide_unlink_button`). A row that is only
  /// a demand — no line yet — has nothing to delete either. On the inventory
  /// count, any counted line: deleting it takes it out of the count.
  bool canDeleteItem(InventoryItem item) {
    if (item.isDemandOnly) return false;
    if (_isPickingMode) {
      final lineId = item.moveLineId;
      return lineId != null && _demand.isDeletable(lineId);
    }
    return true;
  }

  /// Deletes [item]: the move line behind it on a transfer or an order, or its
  /// place in the inventory count. It leaves the screen at once, and the list is
  /// then read again in place, so what Odoo did — a transfer's reservation given
  /// back, an order's move dropped — shows.
  Future<void> deleteItem({
    required InventoryItem item,
    required int companyId,
  }) async {
    if (!canDeleteItem(item)) {
      throw StateError('This line cannot be deleted');
    }
    _error = null;
    try {
      if (_isPickingMode) {
        await _service.deleteMoveLine(
          item.moveLineId!,
          moveId: item.moveId,
          // An order's component added by hand has a move of its own; a transfer's
          // move is the transfer's.
          dropEmptyMove: _manufacturingId != null,
        );
      } else {
        await _service.clearInventoryCount(item.id);
      }
      _items.removeWhere((i) => i.id == item.id);
      _safeNotify();

      // Read again behind the screen: no pending card, nothing is arriving.
      final moId = _manufacturingId;
      if (moId != null) {
        await _loadManufacturing(moId, true, true);
      } else if (_isPickingMode) {
        final pickingId = _currentPickingId;
        if (pickingId != null) {
          await _fetchPickingItems(
            pickingId: pickingId,
            isManufacture: false,
            isBatch: _isBatch,
            newVisit: false,
            silent: true,
          );
        }
      } else {
        await _fetchItems(companyId: companyId, silent: true);
      }
    } catch (e) {
      _error = e.toString();
      _safeNotify();
      rethrow;
    }
  }

  /// Updates the counted quantity for [item] to [quantity] and persists the change.
  ///
  /// In picking mode the update targets the associated [stock.move.line]; in
  /// inventory-count mode it targets the [stock.quant] record directly.
  Future<void> updateInventoryQuantity({
    required InventoryItem item,
    required double quantity,
    required int companyId,
    String? serialNumber,
  }) async {
    // A demand with no move line yet has no quant or line to write to: its
    // first quantity creates the line, exactly as on the picking screen.
    if (item.isDemandOnly) {
      return updatePickingQuantity(
        item: item,
        quantity: quantity,
        companyId: companyId,
      );
    }

    _error = null;

    try {
      if (item.moveLineId != null) {
        final result = await _service.updateMoveLine(
          moveLineId: item.moveLineId!,
          locationId: item.locationId,
          qty: quantity,
          lotName: serialNumber,
        );

        if (result != null) {
          final index = _items.indexWhere((i) => i.id == item.id);

          if (index != -1) {
            // quantity_product_uom only exists from Odoo 17 on; on 16 the key
            // is absent, so fall back to the value already held.
            final theoretical = result['quantity_product_uom'];
            _items[index] = item.copyWith(
              quantity: quantity,
              theoreticalQuantity: theoretical is num && theoretical != 0
                  ? theoretical.toDouble()
                  : item.theoreticalQuantity,
              lotName: result['lot_name'] != false ? result['lot_name'] : "",
            );

            _safeNotify();
          }
        }
        return;
      }
      // A serial typed on the quant line has to become a real `stock.lot`
      // before it can be saved — `stock.quant.lot_id` takes an id, and the
      // name used to be handed to the service, which had no way to use it and
      // silently dropped it.
      var lotId = item.lotId;
      final typedLot = serialNumber?.trim() ?? '';
      if (typedLot.isNotEmpty && typedLot != item.lotName) {
        lotId = await findOrCreateLot(
              productId: item.productId,
              name: typedLot,
              companyId: companyId,
            ) ??
            item.lotId;
      }

      final result = await _service.saveInventoryCount(
        productId: item.productId,
        locationId: item.locationId,
        quantity: quantity,
        lotId: lotId,
        quantId: item.id,
        companyId: companyId,
        inventoryDate: DateTime.now().toIso8601String().split('T')[0],
      );

      final index = _items.indexWhere((i) => i.id == item.id);
      if (index != -1) {
        final updatedFromServer = InventoryItem.fromOdoo(result);
        _items[index] = item.copyWith(
          quantity: quantity,
          theoreticalQuantity: updatedFromServer.theoreticalQuantity != 0
              ? updatedFromServer.theoreticalQuantity
              : item.theoreticalQuantity,
          image: updatedFromServer.image ?? item.image,
          locationName: updatedFromServer.locationName ?? item.locationName,
          lotName: updatedFromServer.lotName ?? item.lotName,
        );
      }

      _safeNotify();
    } catch (e) {
      // Not put on [error]: the page that tapped words it, and `error` is
      // shown under the inventory's "couldn't load" wording.
      rethrow;
    }
  }

  /// Adds a new inventory count for [productId] at [locationId] and refreshes the list.
  ///
  /// Fetches server defaults to resolve the inventory date and effective location,
  /// finds or creates the matching quant, saves the count, then re-fetches all items.
  Future<void> addInventoryCount({
    required int productId,
    int? locationId,
    required double quantity,
    int? lotId,
    required int companyId,
    int? packageId,
    int? ownerId,
  }) => _tracked(() async {
    // The list keeps its rows and shimmers a pending card at its head until the
    // new count is there; it is not blanked to the loading shimmer.
    _error = null;

    try {
      final defaults = await _service.getOnchangeDefaults(
        locationId: locationId,
        companyId: companyId,
      );

      final inventoryDate =
          defaults['inventory_date']?.toString() ??
          DateTime.now().toIso8601String().split('T')[0];

      final effectiveLocationId = await _countLocation(
        locationId ?? _relationId(defaults['location_id']),
        companyId,
      );

      final quantId = await _service.findQuantId(
        productId: productId,
        locationId: effectiveLocationId,
        companyId: companyId,
        lotId: lotId,
        packageId: packageId,
        ownerId: ownerId,
      );

      await _service.saveInventoryCount(
        productId: productId,
        locationId: effectiveLocationId,
        quantity: quantity,
        lotId: lotId,
        quantId: quantId,
        companyId: companyId,
        inventoryDate: inventoryDate,
        packageId: packageId,
        ownerId: ownerId,
      );

      await fetchItems(companyId: companyId, silent: true);
    } catch (e) {
      _error = e.toString();
      _safeNotify();
      rethrow;
    }
  });

  /// Where a count goes: [known] when there is one, else the main stock location
  /// of [companyId]'s warehouse.
  Future<int> _countLocation(int? known, int companyId) async {
    if (known != null) return known;
    final warehouse = await WarehouseService.getDefaultWarehouseMainLocation(
      companyId: companyId,
    );
    final locationId = warehouse?['location_id'];
    if (locationId is int) return locationId;
    throw ValidationException('Choose a location for this count.');
  }

  /// Returns real-time quant details (on-hand quantity, tracking type, etc.)
  /// for the given [productId] and optional [locationId].
  Future<Map<String, dynamic>> getQuantDetails({
    required int productId,
    int? locationId,
    required int companyId,
  }) async {
    try {
      final defaults = await _service.getOnchangeDefaults(
        locationId: locationId,
        companyId: companyId,
      );
      final inventoryDate =
          defaults['inventory_date']?.toString() ??
          DateTime.now().toIso8601String().split('T')[0];

      final effectiveLocationId = await _countLocation(
        locationId ?? _relationId(defaults['location_id']),
        companyId,
      );

      return await _service.getQuantOnchange(
        productId: productId,
        locationId: effectiveLocationId,
        companyId: companyId,
        inventoryDate: inventoryDate,
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Appends [item] to the local item list and notifies listeners.
  void addItem(InventoryItem item) {
    _items.add(item);
    _safeNotify();
  }

  /// Removes all items from the local list and notifies listeners.
  void clearItems() {
    _items.clear();
    _safeNotify();
  }

  /// Validates all currently loaded inventory quants, a few at a time, handles any
  /// tracking-confirmation actions, then refreshes the item list.
  Future<void> validateAll({required int companyId}) async {
    _isLoading = true;
    _error = null;
    _safeNotify();

    try {
      const atOnce = 5;
      final ids = [for (final item in _items) item.id];
      var conflicts = 0;
      for (var start = 0; start < ids.length; start += atOnce) {
        final results = await Future.wait(
          ids
              .skip(start)
              .take(atOnce)
              .map(
                (id) =>
                    _service.validateQuant(quantId: id, companyId: companyId),
              ),
        );
        for (final res in results) {
          if (!await _handleValidationResult(res, companyId)) conflicts++;
        }
      }

      await fetchItems(companyId: companyId);
      if (conflicts > 0) throw _countConflict(conflicts);

      _isLoading = false;
      _safeNotify();
    } catch (e) {
      // Told to the caller alone, which words it for the operator — see
      // [validatePicking].
      _isLoading = false;
      _safeNotify();
      rethrow;
    }
  }

  /// Updates the [qty_done] for [item]'s move line to [quantity] in picking mode.
  Future<void> updatePickingQuantity({
    required InventoryItem item,
    required double quantity,
    required int companyId,
  }) async {
    _error = null;

    try {
      final moId = _manufacturingId;
      if (moId != null && await _confirmManufacturingIfDraft(moId)) {
        // The order was a draft, so this row was only its demand. Confirming
        // reserves stock and creates the lines; the row the operator touched
        // is read again, as the line it has become (or, with nothing in
        // stock to reserve, as the same demand), and the quantity goes there.
        await load(moId, keepScanState: true);
        final fresh = _items
            .where((row) => row.moveId != null && row.moveId == item.moveId)
            .firstOrNull;
        if (fresh == null) return;
        return _writePickingQuantity(
          item: fresh,
          quantity: quantity,
          companyId: companyId,
        );
      }
      return _writePickingQuantity(
        item: item,
        quantity: quantity,
        companyId: companyId,
      );
    } catch (e) {
      // Not put on [error]: the page that tapped words it, and `error` is
      // shown under the inventory's "couldn't load" wording.
      rethrow;
    }
  }

  /// The write behind [updatePickingQuantity], once the order is known not to
  /// be a draft.
  Future<void> _writePickingQuantity({
    required InventoryItem item,
    required double quantity,
    required int companyId,
  }) async {
    final moId = _manufacturingId;

    try {
      if (item.isDemandOnly) {
        // A demand with no move line yet: the first quantity entered for it
        // creates the line. The row becomes that line in place, keeping its
        // demand on screen like every other line does until the next reload.
        final lineId = moId != null
            ? await _service.createManufacturingMoveLine(
                moveId: item.moveId!,
                productionId: moId,
                qtyDone: quantity,
              )
            : await _service.createMoveLineForMove(
                moveId: item.moveId!,
                qtyDone: quantity,
              );
        final index = _items.indexWhere((i) => i.id == item.id);
        if (index != -1) {
          _items[index] = item.copyWith(
            id: lineId,
            moveLineId: lineId,
            quantity: quantity,
          );
        }
        _safeNotify();
        return;
      }

      await _service.updateMoveLineQuantity(
        moveLineId: item.moveLineId!,
        quantity: quantity,
        companyId: companyId,
      );

      final index = _items.indexWhere((i) => i.id == item.id);
      if (index != -1) {
        _items[index] = _items[index].copyWith(quantity: quantity);
      }

      _safeNotify();
    } catch (e) {
      // Not put on [error]: the page that tapped words it, and `error` is
      // shown under the inventory's "couldn't load" wording.
      rethrow;
    }
  }

  /// Reads the first transfer of the batch and its locations, for
  /// [addTargetFor]. A batch with no transfer, or one that cannot be read,
  /// leaves no reference and adding to it is refused with that reason.
  Future<({int pickingId, int locationId, int locationDestId})?>
  _readBatchReference(Map<String, dynamic> batchDetails) async {
    final pickings = batchDetails['picking_ids'];
    final firstId = (pickings is List && pickings.isNotEmpty)
        ? _relationId(pickings.first)
        : null;
    if (firstId == null) return null;
    try {
      final picking = await _service.fetchPickingDetails(pickingId: firstId);
      final source = _relationId(picking['location_id']);
      final destination = _relationId(picking['location_dest_id']);
      if (source == null || destination == null) return null;
      return (
        pickingId: firstId,
        locationId: source,
        locationDestId: destination,
      );
    } catch (_) {
      return null;
    }
  }

  /// The transfer and locations a line for [productId] added by hand starts
  /// from, or null when there are none to start from.
  ///
  /// A single transfer is its own answer. A batch has no source or destination
  /// of its own, and its lines belong to the transfers inside it, so — as in
  /// Odoo's batch client, which uses the selected line's transfer or else the
  /// first one — the line goes on the transfer of the batch that already moves
  /// the product, and on the first transfer when none does.
  Future<({int pickingId, int locationId, int locationDestId})?> addTargetFor(
    int productId,
  ) async {
    final current = _currentPickingId;
    if (current == null) return null;

    if (!_isBatch) {
      final source = _pickingLocationId;
      final destination = _pickingLocationDestId;
      if (source == null || destination == null) return null;
      return (
        pickingId: current,
        locationId: source,
        locationDestId: destination,
      );
    }

    try {
      final moves = await callKw({
        'model': 'stock.move',
        'method': 'search_read',
        'args': [
          [
            _pickingScopeLeaf(current, true),
            ['product_id', '=', productId],
            ['state', 'not in', ['done', 'cancel']],
          ],
        ],
        'kwargs': {
          'fields': ['picking_id', 'location_id', 'location_dest_id'],
          'limit': 1,
        },
      });
      if (moves is List && moves.isNotEmpty && moves.first is Map) {
        final move = moves.first as Map;
        final pickingId = _relationId(move['picking_id']);
        final source = _relationId(move['location_id']);
        final destination = _relationId(move['location_dest_id']);
        if (pickingId != null && source != null && destination != null) {
          return (
            pickingId: pickingId,
            locationId: source,
            locationDestId: destination,
          );
        }
      }
    } catch (_) {
      // Falls back to the first transfer below.
    }
    return _batchReference;
  }

  /// Creates a new [stock.move.line] for [productId] in the picking identified by
  /// [pickingId], then refreshes the screen — the batch the picking belongs to
  /// when a batch is open, as the picking itself is not what is on screen then.
  Future<void> addPickingProduct({
    required int pickingId,
    required int productId,
    required int locationId,
    required int locationDestId,
    required double qtyDone,
    required int companyId,
    String? lotName,
    int? lotId,
    String? lotNameOnLine,
    int? packageId,
    int? resultPackageId,
    int? outermostPackageId,
    int? ownerId,
    int? uomId,
  }) => _tracked(() async {
    _error = null;

    try {
      // A lot the operator chose has an id. A name is looked up, or made, as a lot
      // — unless it is [lotNameOnLine], which a receipt that creates its lots
      // keeps on the line itself, as Odoo's form does.
      final lot = lotName?.trim() ?? '';
      final resolvedLotId =
          lotId ??
          (lot.isEmpty
              ? null
              : await findOrCreateLot(
                  productId: productId,
                  name: lot,
                  companyId: companyId,
                ));

      await _service.createMoveLineForPicking(
        pickingId: pickingId,
        productId: productId,
        locationId: locationId,
        locationDestId: locationDestId,
        qtyDone: qtyDone,
        companyId: companyId,
        lotId: resolvedLotId,
        lotName: lotNameOnLine,
        packageId: packageId,
        resultPackageId: resultPackageId,
        outermostPackageId: outermostPackageId,
        ownerId: ownerId,
        uomId: uomId,
      );

      await fetchPickingItems(
        pickingId: _isBatch ? (_currentPickingId ?? pickingId) : pickingId,
        isBatch: _isBatch,
        silent: true,
      );
    } catch (e) {
      _error = e.toString();
      _safeNotify();
      rethrow;
    }
  });

  /// Adds [count] serial numbers, counted up from [firstSerial], to the transfer
  /// [pickingId] as lines of one, then refreshes the screen — what the Add Product
  /// form does for a serial-numbered product with a quantity above one (see
  /// [CountInventoryService.addSerialLinesToPicking]). Returns how many were added.
  ///
  /// A failure is not put on [error]: the form shows it.
  Future<int> addPickingSerials({
    required int pickingId,
    required int productId,
    required int locationId,
    required int locationDestId,
    required int companyId,
    required String firstSerial,
    required int count,
    int? packageId,
    int? resultPackageId,
    int? outermostPackageId,
    int? ownerId,
    int? uomId,
  }) => _tracked(() async {
    final added = await _service.addSerialLinesToPicking(
      pickingId: pickingId,
      productId: productId,
      locationId: locationId,
      locationDestId: locationDestId,
      companyId: companyId,
      firstSerial: firstSerial,
      count: count,
      packageId: packageId,
      resultPackageId: resultPackageId,
      outermostPackageId: outermostPackageId,
      ownerId: ownerId,
      uomId: uomId,
    );

    await fetchPickingItems(
      pickingId: _isBatch ? (_currentPickingId ?? pickingId) : pickingId,
      isBatch: _isBatch,
      silent: true,
    );
    return added;
  });

  /// Assigns [barcode] as a serial number to the first serial-tracked item in the
  /// current picking, creating a new [stock.lot] if needed.
  ///
  /// Returns a result map with [success] and [message] keys.
  /// When [productId] is given it is the product the operator just scanned,
  /// and the serial is attached to that product's line — matching Odoo, which
  /// resolves a bare tracking number against the previously scanned line
  /// rather than against whichever tracked line comes first.
  Future<Map<String, dynamic>> handleSerialScan({
    required String barcode,
    required int pickingId,
    bool isManufacture = false,
    bool isBatch = false,
    int? preferredProductId,
  }) async {
    try {
      final targetItem = _items
              .where((item) =>
                  item.tracking == "serial" &&
                  (preferredProductId == null ||
                      item.productId == preferredProductId))
              .firstOrNull ??
          (preferredProductId == null
              ? null
              : _items.where((item) => item.tracking == "serial").firstOrNull);
      if (targetItem == null) {
        return {'success': false, 'message': 'No serial product found'};
      }
      final moves = await _openMoves(
        pickingId: pickingId,
        productId: targetItem.productId,
        isManufacture: isManufacture,
        isBatch: isBatch,
      );
      if (moves.isEmpty) {
        return {'success': false, 'message': 'No move found'};
      }
      return await _countSerial(
        name: barcode,
        productId: targetItem.productId,
        moves: moves,
        pickingId: pickingId,
        isManufacture: isManufacture,
      );
    } catch (e) {
      return {'success': false, 'message': 'Something went wrong'};
    }
  }

  /// Assigns [barcode] as a lot number to the first lot-tracked, unassigned item
  /// in the current picking, creating or reusing a [stock.lot] as appropriate.
  ///
  /// Returns a result map with [success] and [message] keys.
  /// When [preferredProductId] is given it is the product the operator just
  /// scanned, and the lot is attached to that product's line — matching Odoo,
  /// which resolves a bare tracking number against the previously scanned
  /// line rather than against whichever tracked line comes first.
  Future<Map<String, dynamic>> handleLotScan({
    required String barcode,
    required int pickingId,
    bool isManufacturing = false,
    bool isBatch = false,
    int? preferredProductId,
  }) async {
    try {
      // A lot-tracked line that already carries a lot is still a valid
      // target: a single move can legitimately be fulfilled from several
      // lots, and the code below already creates an extra move line for each
      // additional one. Requiring `lotId == null` here meant the second lot
      // scanned for a product was rejected outright with "No lot-free product
      // found", which Odoo never does.
      final lotLines = _items.where((item) => item.tracking == "lot");
      final targetItem = (preferredProductId == null
              ? null
              : lotLines
                  .where((item) => item.productId == preferredProductId)
                  .firstOrNull) ??
          // Prefer a line still waiting for its first lot, so scanning two
          // different products' lots in a row does not pile both onto one.
          lotLines.where((item) => item.lotId == null).firstOrNull ??
          lotLines.firstOrNull;

      if (targetItem == null) {
        return {
          'success': false,
          'message':
              'No lot-tracked product found. Please scan the product before its lot.',
        };
      }

      final moves = await _openMoves(
        pickingId: pickingId,
        productId: targetItem.productId,
        isManufacture: isManufacturing,
        isBatch: isBatch,
      );
      if (moves.isEmpty) {
        return {
          'success': false,
          'message': 'No move found. Please check and try again',
        };
      }
      return await _countLot(
        name: barcode,
        productId: targetItem.productId,
        moves: moves,
        pickingId: pickingId,
        isManufacture: isManufacturing,
      );
    } catch (e) {
      return {'success': false, 'message': 'Something went wrong'};
    }
  }

  /// The `stock.move` fields a scan needs to put a line on the move.
  static const List<String> _moveFields = [
    'id',
    'picking_id',
    'company_id',
    'location_id',
    'location_dest_id',
    'product_uom_qty',
    'state',
  ];

  /// The moves of [productId] on the transfer, batch or manufacturing order
  /// [pickingId] that a scan can still be counted on.
  ///
  /// The same product can be asked for by several moves (two order lines, or two
  /// transfers of a batch). The first one still short of its demand comes first,
  /// so a scan never piles onto a move that already has everything while another
  /// one stays empty.
  Future<List<Map<String, dynamic>>> _openMoves({
    required int pickingId,
    required int productId,
    bool isManufacture = false,
    bool isBatch = false,
  }) async {
    final rows = await callKw({
      'model': 'stock.move',
      'method': 'search_read',
      'args': [
        [
          if (isManufacture)
            await _moMoves(pickingId)
          else
            _pickingScopeLeaf(pickingId, isBatch),
          ['product_id', '=', productId],
        ],
      ],
      'kwargs': {'fields': _moveFields},
    });
    if (rows is! List) return const [];
    final all = [
      for (final row in rows.whereType<Map>()) Map<String, dynamic>.from(row),
    ];
    final open = all
        .where((move) => move['state'] != 'done' && move['state'] != 'cancel')
        .toList();
    // A closed transfer has only closed moves; the server decides what may
    // still be changed on it. On an order, new lines get a move of their own.
    if (open.isEmpty) return isManufacture ? const [] : all;
    if (open.length == 1) return open;

    final lines = await _linesOf(
      [for (final move in open) move['id'] as int],
      productId,
    );
    final processed = <int, double>{};
    for (final line in lines) {
      final moveId = _relationId(line['move_id']);
      if (moveId == null) continue;
      processed[moveId] = (processed[moveId] ?? 0) + await _processedOf(line);
    }
    final next = open.indexWhere(
      (move) =>
          (processed[move['id']] ?? 0) <
          (_toDouble(move['product_uom_qty']) ?? 0),
    );
    if (next > 0) open.insert(0, open.removeAt(next));
    return open;
  }

  /// The move lines of [productId] on the moves [moveIds], with everything a scan
  /// needs to choose between them.
  Future<List<Map<String, dynamic>>> _linesOf(
    List<int> moveIds,
    int productId,
  ) async {
    final rows = await callKw({
      'model': 'stock.move.line',
      'method': 'search_read',
      'args': [
        [
          ['move_id', 'in', moveIds],
          ['product_id', '=', productId],
        ],
      ],
      'kwargs': {
        'fields': [
          'id',
          'move_id',
          await _qtyField,
          if (await _hasPicked) 'picked',
          'lot_id',
          'lot_name',
          'location_id',
        ],
      },
    });
    if (rows is! List) return const [];
    return [
      for (final row in rows.whereType<Map>()) Map<String, dynamic>.from(row),
    ];
  }

  /// The quantity already processed on [line].
  ///
  /// Up to Odoo 16 that is exactly `qty_done`, which starts at 0 regardless of
  /// the reservation. From 17 on the same field (`quantity`) is pre-filled with
  /// the *reserved* amount and only counts as processed once `picked` is true:
  /// adding to it blindly would count the whole reservation as already scanned.
  /// Same rule as [InventoryItem.fromMoveLine] and Odoo's own `has_no_quantity`.
  Future<double> _processedOf(Map<String, dynamic> line) async {
    if (await _hasPicked && line['picked'] != true) return 0;
    return _toDouble(line[await _qtyField]) ?? 0;
  }

  /// Whether [line] can take more before it reaches the demand shown for it.
  /// A line the screen does not list has no known demand, and says no.
  Future<bool> _hasRoom(Map<String, dynamic> line) async {
    final demand = _items
        .where((item) => item.moveLineId == line['id'])
        .firstOrNull
        ?.theoreticalQuantity;
    return demand != null && await _processedOf(line) < demand;
  }

  /// The line of [lines] the next scan belongs on: the first one still short of
  /// its demand, else the first one.
  Future<Map<String, dynamic>?> _nextToFill(
    Iterable<Map<String, dynamic>> lines,
  ) async {
    for (final line in lines) {
      if (await _hasRoom(line)) return line;
    }
    return lines.firstOrNull;
  }

  /// The lot of [line] by name, when it has one that is not a record yet: a
  /// receipt keeps typed numbers in `lot_name` until it is validated.
  static String? _pendingLotName(Map<String, dynamic> line) =>
      _relationId(line['lot_id']) == null ? _asString(line['lot_name']) : null;

  /// Whether [line] already stands for lot [lotId], called [name].
  static bool _carriesLot(Map<String, dynamic> line, int lotId, String name) =>
      _relationId(line['lot_id']) == lotId || _pendingLotName(line) == name;

  /// Whether [line] still waits for a lot. One whose number was typed in does
  /// not: writing another lot to it would lose that number.
  static bool _waitsForLot(Map<String, dynamic> line) =>
      _relationId(line['lot_id']) == null && _pendingLotName(line) == null;

  /// Records [quantity] as processed on move line [lineId], with [extra] values.
  Future<void> _writeProcessed(
    int lineId,
    double quantity, [
    Map<String, dynamic> extra = const {},
  ]) async {
    await callKw({
      'model': 'stock.move.line',
      'method': 'write',
      'args': [
        [lineId],
        {
          ...extra,
          await _qtyField: quantity,
          if (await _hasPicked) 'picked': true,
        },
      ],
    });
  }

  /// Adds a processed line of [quantity] for [productId] to [move].
  ///
  /// The line belongs to the move's own transfer, which for a batch is one of
  /// several and never the batch itself. On a manufacturing order it is created
  /// as every other line there is (see [_createManufactureMoveWithLine]). With a
  /// source location scanned, the product is taken from there.
  Future<void> _addLine({
    required Map<String, dynamic> move,
    required int productId,
    required double quantity,
    required int pickingId,
    required bool isManufacture,
    int? lotId,
    String? lotName,
    bool picked = true,
  }) async {
    if (isManufacture) {
      await _createManufactureMoveWithLine(
        productionId: pickingId,
        productId: productId,
        qty: quantity,
        lotId: lotId,
        lotName: lotName,
        picked: picked,
        byProduct: _items.any(
          (item) => item.isByProduct && item.moveId == move['id'],
        ),
      );
      return;
    }
    await callKw({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'picking_id': _relationId(move['picking_id']) ?? pickingId,
          'move_id': move['id'],
          'product_id': productId,
          'lot_id': ?lotId,
          'lot_name': ?lotName,
          await _qtyField: quantity,
          if (await _hasPicked) 'picked': picked,
          'location_id':
              _scannedSourceLocationId ?? _relationId(move['location_id']),
          'location_dest_id': _relationId(move['location_dest_id']),
        },
      ],
    });
  }

  /// Counts serial [name] of [productId]: on the line that already stands for it
  /// (a delivery reserves its serials, a receipt can have them typed in ahead),
  /// else on a line still waiting for a serial, else on a new line.
  Future<Map<String, dynamic>> _countSerial({
    required String name,
    required int productId,
    required List<Map<String, dynamic>> moves,
    required int pickingId,
    required bool isManufacture,
  }) async {
    final lotId = await _findOrCreateLotForMove(
      productId: productId,
      name: name,
      move: moves.first,
    );
    if (lotId == null) {
      return {'success': false, 'message': 'Could not create the serial'};
    }

    final lines = await _linesOf(
      [for (final move in moves) move['id'] as int],
      productId,
    );
    final own = lines.where((line) => _carriesLot(line, lotId, name)).toList();
    for (final line in own) {
      if (await _processedOf(line) > 0) {
        return {'success': false, 'message': 'Serial already scanned'};
      }
    }

    final target =
        own.firstOrNull ??
        lines
            .where(
              (line) =>
                  _relationId(line['move_id']) == moves.first['id'] &&
                  _waitsForLot(line),
            )
            .firstOrNull;
    if (target != null) {
      await _writeProcessed(target['id'] as int, 1, {
        'lot_id': lotId,
        'lot_name': name,
      });
      return {'success': true, 'message': 'Serial assigned'};
    }

    await _addLine(
      move: moves.first,
      productId: productId,
      quantity: 1,
      pickingId: pickingId,
      isManufacture: isManufacture,
      lotId: lotId,
      lotName: name,
    );
    return {'success': true, 'message': 'Serial added'};
  }

  /// Counts one more of lot [name] of [productId]: on a line of that lot, else on
  /// a line still waiting for a lot, else on a new line — one move can be filled
  /// from several lots.
  Future<Map<String, dynamic>> _countLot({
    required String name,
    required int productId,
    required List<Map<String, dynamic>> moves,
    required int pickingId,
    required bool isManufacture,
  }) async {
    // The barcode controller finds a lot by name alone, whichever company it
    // belongs to. It is looked up again under the move's own company, or a
    // same-named lot of another one only fails when the transfer is validated.
    final lotId = await _findOrCreateLotForMove(
      productId: productId,
      name: name,
      move: moves.first,
    );
    if (lotId == null) {
      return {'success': false, 'message': 'Could not create the lot'};
    }

    final lines = await _linesOf(
      [for (final move in moves) move['id'] as int],
      productId,
    );
    bool onFirstMove(Map<String, dynamic> line) =>
        _relationId(line['move_id']) == moves.first['id'];

    final own = lines.where((line) => _carriesLot(line, lotId, name)).toList();
    var sameLot = await _nextToFill(own);
    if (sameLot != null && !await _hasRoom(sameLot)) {
      sameLot = own.where(onFirstMove).firstOrNull;
    }
    if (sameLot != null) {
      final quantity = await _processedOf(sameLot) + 1;
      await _writeProcessed(sameLot['id'] as int, quantity, {
        if (_relationId(sameLot['lot_id']) == null) 'lot_id': lotId,
      });
      return {
        'success': true,
        'message': 'Quantity incremented (${_formatQty(quantity)})',
      };
    }

    final waiting = lines
        .where((line) => onFirstMove(line) && _waitsForLot(line))
        .firstOrNull;
    if (waiting != null) {
      // A quantity typed before the lot was scanned is what this lot holds.
      final typed = await _processedOf(waiting);
      final quantity = typed > 1 ? typed : 1.0;
      await _writeProcessed(waiting['id'] as int, quantity, {
        'lot_id': lotId,
        'lot_name': name,
      });
      return {
        'success': true,
        'message': 'Lot assigned (qty = ${_formatQty(quantity)})',
      };
    }

    await _addLine(
      move: moves.first,
      productId: productId,
      quantity: 1,
      pickingId: pickingId,
      isManufacture: isManufacture,
      lotId: lotId,
      lotName: name,
    );
    return {'success': true, 'message': 'New lot added'};
  }

  /// Puts a line on [move] for the lot that is scanned next, unless one is
  /// already waiting for it.
  Future<Map<String, dynamic>> _waitForLot({
    required Map<String, dynamic> move,
    required int productId,
    required int pickingId,
    required bool isManufacture,
  }) async {
    final lines = await _linesOf([move['id'] as int], productId);
    if (lines.any(_waitsForLot)) {
      return {'success': true, 'message': 'Already waiting for lot/serial'};
    }
    await _addLine(
      move: move,
      productId: productId,
      quantity: 0,
      pickingId: pickingId,
      isManufacture: isManufacture,
      picked: false,
    );
    return {
      'success': true,
      'message': 'Product added (waiting for lot/serial)',
    };
  }

  /// Counts one more of [productId] on [move].
  ///
  /// With a source location scanned, the line at that location is the one to
  /// count on, and when there is none a new line starts there — what Odoo's
  /// client does when the operator takes from a place that was not reserved.
  Future<Map<String, dynamic>> _countProduct({
    required Map<String, dynamic> move,
    required int productId,
    required int pickingId,
    required bool isManufacture,
  }) async {
    final sourceId = isManufacture ? null : _scannedSourceLocationId;
    final lines = await _linesOf([move['id'] as int], productId);
    final line = await _nextToFill(
      lines.where(
        (line) =>
            sourceId == null || _relationId(line['location_id']) == sourceId,
      ),
    );
    if (line != null) {
      await _writeProcessed(line['id'] as int, await _processedOf(line) + 1);
      return {'success': true, 'message': 'Quantity updated'};
    }

    await _addLine(
      move: move,
      productId: productId,
      quantity: 1,
      pickingId: pickingId,
      isManufacture: isManufacture,
    );
    return {
      'success': true,
      'message': sourceId != null
          ? 'New line from ${_scannedSourceLocationName ?? 'scanned location'}'
          : 'New product added',
    };
  }

  /// Produces [quantity] more on order [moId] — a scan of the product being made
  /// — or, with [lotName], sets the lot or serial it is made under.
  ///
  /// Goes through the same call as the Producing card, so the components follow
  /// the total produced instead of having the difference added a second time.
  Future<Map<String, dynamic>> _produceScanned(
    int moId, {
    double quantity = 1,
    String? lotName,
  }) async {
    final scope = await _service.fetchManufacturingScope(moId);
    final target = scope.qtyProducing + quantity;
    if (producingLimitedToOneUnit && target > 1) {
      return {
        'success': false,
        'reason': 'single_serial',
        'message': 'To produce more products create a new MO.',
      };
    }
    if (lotName != null) {
      await _updateProduction(moId, target, lotName);
    } else {
      await _service.setProducingQuantity(
        moId: moId,
        quantity: target,
        state: scope.state,
      );
    }
    return {'success': true, 'message': 'Produced ${_formatQty(target)}'};
  }

  /// Domain leaf scoping a `stock.move`/`stock.move.line` search to
  /// [pickingId] — a single picking normally, or every picking in the batch
  /// transfer [pickingId] identifies when [isBatch].
  List<dynamic> _pickingScopeLeaf(int pickingId, bool isBatch) => isBatch
      ? ['picking_id.batch_id', '=', pickingId]
      : ['picking_id', '=', pickingId];

  /// Handles Odoo's fixed command barcodes (the ones printed on the "barcode
  /// commands" sheet), returning null when [barcode] is not one of them.
  ///
  /// The codes themselves are hard-coded in `stock_barcode`'s client and are
  /// the same on Odoo 16 through 19. The long `O-BTN.validate` and
  /// `O-BTN.pack` forms reach the same actions through alias rules the module
  /// installs into the default nomenclature; they are accepted here directly
  /// as well, so the commands keep working on a database whose nomenclature
  /// was customised or is GS1. Any other alias an administrator adds is picked
  /// up through the nomenclature, since the caller re-checks the alias-resolved
  /// code.
  ///
  /// The short `OBTxxxx`/`OCDxxxx` codes only exist as of Odoo 18 — that is
  /// the version that renamed the JS command keys from the long form
  /// (`O-CMD.cancel`, `O-BTN.print-slip`, `O-BTN.print-op`, `O-BTN.scrap`,
  /// `O-CMD.MAIN-MENU`) to the short one, and 18/19's alias data only
  /// shortens `O-BTN.validate` and `O-BTN.pack` — Cancel, Print and Scrap were
  /// never aliased on any version. Odoo 16 and 17 print and recognise only
  /// the long form for every command below except Validate and Pack, so both
  /// forms are matched explicitly rather than relying on server-side aliasing
  /// (verified against `stock_barcode/static/src/models/barcode_model.js` and
  /// `barcode_picking_model.js` on all four releases).
  Future<Map<String, dynamic>?> _handleCommandBarcode({
    required String barcode,
    required int pickingId,
    required bool isManufacture,
    bool isBatch = false,
  }) async {
    switch (barcode) {
      case 'OBTVALI':
      case 'O-BTN.validate':
        return {
          'success': true,
          'reason': 'validation',
          'message': 'validation',
        };

      case 'OCDCANC':
      case 'O-CMD.cancel':
        final cancelled = isBatch
            ? await _service.cancelPickingBatch(batchId: pickingId)
            : isManufacture
                ? await _service.cancelPickingManufacture(pickingId: pickingId)
                : await _service.cancelPicking(pickingId: pickingId);
        return cancelled
            ? {
                'success': true,
                'reason': 'Cancel',
                'message': 'Cancelled the operation',
              }
            : {
                'success': false,
                'reason': 'Cancel',
                'message': 'Could not cancel the operation',
              };

      case 'OBTPRSL':
      case 'O-BTN.print-slip':
      case 'OBTPROP':
      case 'O-BTN.print-op':
        // A batch transfer prints as one combined report covering every
        // picking in it, not the single-picking slip/operations PDF this
        // downloads — not wired up yet.
        if (isBatch) {
          return {
            'success': false,
            'reason': 'print',
            'message': 'Printing is not yet supported for batch transfers',
          };
        }
        final isDeliverySlip =
            barcode == 'OBTPRSL' || barcode == 'O-BTN.print-slip';
        return _printCommand(
          isManufacture: isManufacture,
          download: () => isDeliverySlip
              ? _service.downloadDeliveryPDF(pickingId)
              : _service.downloadPickingPDF(pickingId),
        );

      case 'OBTPACK':
      case 'O-BTN.pack':
        if (isManufacture) {
          return {
            'success': false,
            'reason': 'Put in Pack',
            'message': 'Invalid operation',
          };
        }
        // A batch is packed through its own `action_put_in_pack`, which covers
        // every transfer in it.
        return putInPack();

      case 'OCDMENU':
      case 'O-CMD.MAIN-MENU':
        return {
          'success': true,
          'reason': 'main_menu',
          'message': 'Navigate to Main menu',
        };

      case 'OBTSCRA':
      case 'O-BTN.scrap':
        if (!isManufacture) {
          return {
            'success': false,
            'reason': 'scrap',
            'message': 'Invalid operation',
          };
        }
        return {
          'success': true,
          'reason': 'scrap',
          'message': 'You scanned scrap barcode',
        };

      case 'OBTRETU':
      case 'O-BTN.return':
        return _returnCommand(
          pickingId: pickingId,
          isManufacture: isManufacture,
          isBatch: isBatch,
        );
    }

    // Odoo 20's barcode client lets the Return command say why the goods come
    // back — `OBTRETU:<return reason id>` — and hands the id on to the return.
    // Earlier versions have no such command: there it is just a barcode nothing
    // knows, as it always was.
    final reason = RegExp(r'^OBTRETU:(\d+)$').firstMatch(barcode)?.group(1);
    if (reason != null && (await OdooCompat.current()).returnsOnPicking) {
      return _returnCommand(
        pickingId: pickingId,
        isManufacture: isManufacture,
        isBatch: isBatch,
        reason: reason,
      );
    }
    return null;
  }

  /// The Return command: makes a return for the done transfer [pickingId], and
  /// answers with the new picking's id for the screen to switch to.
  ///
  /// `action_create_return_picking` — and the Return command itself — only exist
  /// from Odoo 17 on; 16's barcode module has no such command at all, so it is
  /// never emitted there.
  Future<Map<String, dynamic>> _returnCommand({
    required int pickingId,
    required bool isManufacture,
    required bool isBatch,
    String? reason,
  }) async {
    // Return is a transfer's action: a manufacturing order has nothing to
    // return, and a batch is returned one transfer at a time.
    if (isManufacture || isBatch) {
      return {
        'success': false,
        'reason': 'return',
        'message': isBatch
            ? 'A batch transfer cannot be returned. Open one of its transfers '
                'to return it.'
            : 'A manufacturing order cannot be returned.',
      };
    }
    final compat = await OdooCompat.current();
    if (!compat.hasBarcodeReturnPicking) {
      return {
        'success': false,
        'reason': 'return',
        'message': 'Returns are not supported on this server',
      };
    }
    // A refusal comes back as a message the operator can read, not as the raw
    // error wrapped in "Scan failed: …" by the catch-all further up.
    final int? newPickingId;
    try {
      newPickingId = await _service.returnOperation(pickingId, reason: reason);
    } catch (e) {
      return {
        'success': false,
        'reason': 'return',
        'message': returnErrorMessage(e),
      };
    }
    if (newPickingId == null) {
      return {
        'success': false,
        'reason': 'return',
        'message': 'Could not create the return',
      };
    }
    return {
      'success': true,
      'reason': 'return',
      'message': 'Return created',
      'newPickingId': newPickingId,
    };
  }

  Future<Map<String, dynamic>> _printCommand({
    required bool isManufacture,
    required Future<dynamic> Function() download,
  }) async {
    if (isManufacture) {
      return {
        'success': false,
        'reason': 'print',
        'message': 'Invalid operation',
      };
    }
    final file = await download();
    if (file == null) {
      return {
        'success': false,
        'reason': 'print',
        'message': 'Error occurred while downloading',
      };
    }
    await OpenFile.open(file.path);
    return {
      'success': true,
      'reason': 'print',
      'message': 'Downloaded successfully',
    };
  }

  /// Applies a scanned location to the transfer [pickingId].
  ///
  /// What a location scan means depends on the operation, as in Odoo's client
  /// (`_setLocationFromBarcode`, see [ScanRules.locationRole]):
  ///
  ///  * **Source** — where the operator is taking stock from. It is remembered,
  ///    the products and lots scanned after it are taken from there, and a
  ///    planned transfer refuses a location outside the one it reserved from.
  ///    This is valid on a transfer with no lines yet, which a destination is
  ///    not; refusing it with "No products found" was the usual reason a
  ///    location "would not scan" on a delivery or an internal transfer.
  ///  * **Destination** — where the lines scanned so far are put. Only those
  ///    lines are moved, not every line of the transfer: the old behaviour
  ///    overwrote the destination of lines the operator had not reached, and of
  ///    ones already sent to another location by an earlier scan.
  Future<Map<String, dynamic>> _applyLocationScan({
    required Map<String, dynamic> location,
    required int pickingId,
    bool isBatch = false,
  }) async {
    final locationId = _relationId(location['id']);
    if (locationId == null) {
      return {
        'success': false,
        'reason': 'invalid',
        'message': 'Unknown location',
      };
    }
    final name = _asString(location['display_name']) ??
        _asString(location['name']) ??
        'location';

    final qtyField = await _qtyField;
    final hasPicked = await _hasPicked;
    final rows = await callKw({
      'model': 'stock.move.line',
      'method': 'search_read',
      'args': [
        [_pickingScopeLeaf(pickingId, isBatch)],
      ],
      'kwargs': {
        'fields': [
          'id',
          'location_id',
          'location_dest_id',
          qtyField,
          if (hasPicked) 'picked',
        ],
      },
    });
    final lines = [
      for (final row in (rows is List ? rows : const []).whereType<Map>())
        Map<String, dynamic>.from(row),
    ];

    bool isProcessed(Map<String, dynamic> line) => hasPicked
        ? line['picked'] == true
        : (_toDouble(line[qtyField]) ?? 0) > 0;

    final processedLines = [
      for (final line in lines)
        if (isProcessed(line)) line,
    ];
    final pendingLines = [
      for (final line in processedLines)
        if (!_destinationScannedLineIds.contains(_relationId(line['id']))) line,
    ];
    // A transfer with lines still to work is a planned one, which only accepts
    // locations inside the ones it was planned for.
    final isPlanned = !isBatch && lines.any((line) => !isProcessed(line));

    final role = ScanRules.locationRole(
      pickingTypeCode:
          await _pickingTypeCodeFor(pickingId: pickingId, isBatch: isBatch),
      hasPendingLines: pendingLines.isNotEmpty,
    );

    if (role == LocationScanRole.source) {
      final operationSource = _pickingLocationId;
      if (isPlanned && operationSource != null) {
        final reservedFrom = {
          for (final line in lines) _relationId(line['location_id']),
        };
        if (!reservedFrom.contains(locationId) &&
            !ScanRules.isSublocation(
              location['parent_path'],
              await _locationPath(operationSource),
            )) {
          return {
            'success': false,
            'reason': 'location_not_in_operation',
            'message':
                "The scanned location doesn't belong to this operation's location",
          };
        }
      }
      _scannedSourceLocationId = locationId;
      _scannedSourceLocationName = name;
      return {
        'success': true,
        'reason': 'source_location',
        'message': 'Taking from $name',
      };
    }

    if (lines.isEmpty) {
      return {
        'success': false,
        'reason': 'no_lines',
        'message': 'No products found',
      };
    }

    final operationDest = _pickingLocationDestId;
    if (isPlanned &&
        operationDest != null &&
        !ScanRules.isSublocation(
          location['parent_path'],
          await _locationPath(operationDest),
        )) {
      return {
        'success': false,
        'reason': 'location_not_in_operation',
        'message':
            "The scanned location doesn't belong to this operation's destination",
      };
    }

    // Nothing scanned yet: the location is for the whole transfer, which is
    // what this scan always did here. Once something has been scanned it is for
    // what was scanned since the last destination.
    final targets = processedLines.isEmpty ? lines : pendingLines;
    final targetIds = [
      for (final line in targets) _relationId(line['id']),
    ].whereType<int>().toList();
    if (targetIds.isEmpty) {
      return {
        'success': false,
        'reason': 'no_lines',
        'message': 'No newly scanned products to put in $name',
      };
    }

    await callKw({
      'model': 'stock.move.line',
      'method': 'write',
      'args': [
        targetIds,
        {'location_dest_id': locationId},
      ],
    });
    if (processedLines.isNotEmpty) _destinationScannedLineIds.addAll(targetIds);

    return {
      'success': true,
      'reason': 'location_updated',
      'message': 'Moved ${targetIds.length} line(s) to $name',
    };
  }

  /// The active `stock.location` whose barcode is exactly [barcode], or null.
  Future<Map<String, dynamic>?> _findLocationByBarcode(String barcode) async {
    try {
      final rows = await callKw({
        'model': 'stock.location',
        'method': 'search_read',
        'args': [
          [
            ['barcode', '=', barcode],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name', 'display_name', 'parent_path'],
          'limit': 1,
        },
      });
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        return Map<String, dynamic>.from(rows.first as Map);
      }
    } catch (_) {
      // Read as an unknown location.
    }
    return null;
  }

  /// `parent_path` of the location [id] (`"1/7/22/"`), or null when unreadable.
  Future<String?> _locationPath(int id) async {
    try {
      final rows = await callKw({
        'model': 'stock.location',
        'method': 'read',
        'args': [
          [id],
          ['parent_path'],
        ],
        'kwargs': const {},
      });
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        return _asString((rows.first as Map)['parent_path']);
      }
    } catch (_) {
      // Read as an unknown location.
    }
    return null;
  }

  /// `picking_type_code` (`incoming`, `outgoing`, `internal`, …) of the picking
  /// or batch [pickingId], cached for as long as it stays on screen. A failed
  /// read is not cached, so the next scan asks again.
  Future<String?> _pickingTypeCodeFor({
    required int pickingId,
    required bool isBatch,
  }) async {
    if (_pickingTypeCodeFetchedFor == pickingId && _pickingTypeCode != null) {
      return _pickingTypeCode;
    }
    String? code;
    try {
      int? typeId;
      if (isBatch) {
        // A batch carries its operation type rather than the type's code.
        final batches = await callKw({
          'model': 'stock.picking.batch',
          'method': 'read',
          'args': [
            [pickingId],
            ['picking_type_id'],
          ],
          'kwargs': const {},
        });
        if (batches is List && batches.isNotEmpty && batches.first is Map) {
          typeId = _relationId((batches.first as Map)['picking_type_id']);
        }
      } else {
        final rows = await callKw({
          'model': 'stock.picking',
          'method': 'read',
          'args': [
            [pickingId],
            ['picking_type_code'],
          ],
          'kwargs': const {},
        });
        if (rows is List && rows.isNotEmpty && rows.first is Map) {
          code = _asString((rows.first as Map)['picking_type_code']);
        }
      }
      if (code == null && typeId != null) {
        final types = await callKw({
          'model': 'stock.picking.type',
          'method': 'read',
          'args': [
            [typeId],
            ['code'],
          ],
          'kwargs': const {},
        });
        if (types is List && types.isNotEmpty && types.first is Map) {
          code = _asString((types.first as Map)['code']);
        }
      }
    } catch (_) {
      // Treated like any other transfer.
    }
    if (code != null) {
      _pickingTypeCode = code;
      _pickingTypeCodeFetchedFor = pickingId;
    }
    return code;
  }

  /// Applies a scanned package (cluster pack) to the picking [pickingId].
  ///
  /// Scanning a package that holds stock brings its whole content onto the
  /// transfer: one move line per quant, each carrying the package as its
  /// source. Scanning a package that is empty — or one whose name does not
  /// exist yet — instead assigns it as the *destination* package of the lines
  /// already processed, which is what "put in this pack" means at a cluster
  /// station.
  ///
  /// The package model was renamed in Odoo 19 (`stock.quant.package` →
  /// `stock.package`), so the model name comes from [OdooCompat.packageModel];
  /// every field this method writes kept its name across 16 to 19.
  Future<Map<String, dynamic>> _applyPackageScan({
    required ResolvedScan scan,
    required int pickingId,
    bool isBatch = false,
  }) async {
    final compat = await OdooCompat.current();
    final package = scan.package;

    if (package == null) {
      // A package barcode naming a package that does not exist yet: create it
      // by putting the processed lines in a pack under that name.
      final name = scan.packageName;
      if (name == null) {
        return {
          'success': false,
          'reason': 'package',
          'message': 'Unknown package',
        };
      }
      // Through `action_put_in_pack`, as Odoo's client does, so the server's
      // own rules — which lines, the putaway, a wizard it may raise — apply.
      final created = await PutInPack.run(
        id: pickingId,
        isBatch: isBatch,
        compat: compat,
        packageName: name,
      );
      return created.packed
          ? {
              'success': true,
              'reason': 'package_created',
              'message': 'Put in pack "$name"',
            }
          : {
              'success': false,
              'reason': 'package',
              'message': created.message,
            };
    }

    final packageId = package['id'] as int;
    final packageName = (package['name'] ?? scan.packageName ?? '').toString();
    final packageLocationId = _relationId(package['location_id']);

    Future<Map<String, dynamic>> useAsDestination() async {
      final assigned = await _assignResultPackage(
        pickingId: pickingId,
        packageId: packageId,
        isBatch: isBatch,
      );
      return assigned
          ? {
              'success': true,
              'reason': 'package_assigned',
              'message': 'Assigned package $packageName',
            }
          : {
              'success': false,
              'reason': 'package',
              'message': 'Scan a product before assigning a package',
            };
    }

    // A package sitting at the transfer's destination is one the operator is
    // packing *into*, not one to pick from, so its content must not be pulled
    // onto the transfer.
    if (packageLocationId != null &&
        packageLocationId == _pickingLocationDestId &&
        packageLocationId != _pickingLocationId) {
      return useAsDestination();
    }

    final quants = await callKw({
      'model': 'stock.quant',
      'method': 'search_read',
      'args': [
        [
          ['package_id', '=', packageId],
          ['quantity', '>', 0],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'product_id', 'lot_id', 'quantity', 'location_id'],
      },
    });

    // An empty package is a container to pack into, not stock to pick.
    if (quants is! List || quants.isEmpty) {
      return useAsDestination();
    }

    final qtyField = await _qtyField;
    final hasPicked = await _hasPicked;
    final unprocessedLeaves = await _unprocessedLineLeaves();
    var applied = 0;

    for (final raw in quants) {
      if (raw is! Map) continue;
      final quant = Map<String, dynamic>.from(raw);
      final productId = _relationId(quant['product_id']);
      final quantity = _toDouble(quant['quantity']) ?? 0;
      if (productId == null || quantity <= 0) continue;

      final lotId = _relationId(quant['lot_id']);
      final quantLocationId = _relationId(quant['location_id']);

      final move = await _findMoveForProduct(
        pickingId: pickingId,
        productId: productId,
        isBatch: isBatch,
      );

      // A line already carrying this package is either one that was scanned
      // before, which must not be doubled, or the reservation of this very
      // package, which is what the scan confirms.
      final existing = await callKw({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [
          [
            _pickingScopeLeaf(pickingId, isBatch),
            ['product_id', '=', productId],
            ['package_id', '=', packageId],
            ['lot_id', '=', lotId ?? false],
          ],
        ],
        'kwargs': {
          'fields': ['id', qtyField, if (hasPicked) 'picked'],
        },
      });

      if (existing is List && existing.isNotEmpty) {
        for (final row in existing.whereType<Map>()) {
          final line = Map<String, dynamic>.from(row);
          if (await _processedOf(line) > 0) continue;
          // From 17 on the line says how much of the package is reserved; it can
          // be shared with other transfers.
          final reserved = hasPicked ? (_toDouble(line[qtyField]) ?? 0) : 0.0;
          await _writeProcessed(
            line['id'] as int,
            reserved > 0 ? reserved : quantity,
          );
          applied++;
        }
        continue;
      }

      // Prefer an unprocessed reserved line for this product so the transfer's
      // own demand is consumed instead of an extra line being added.
      final reserved = await callKw({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [
          [
            _pickingScopeLeaf(pickingId, isBatch),
            ['product_id', '=', productId],
            ['package_id', '=', false],
            ...unprocessedLeaves,
            if (lotId != null) ['lot_id', 'in', [false, lotId]],
          ],
        ],
        'kwargs': {
          'fields': ['id'],
          'limit': 1,
        },
      });

      final lineValues = <String, dynamic>{
        qtyField: quantity,
        'package_id': packageId,
      };
      if (hasPicked) lineValues['picked'] = true;
      if (lotId != null) lineValues['lot_id'] = lotId;

      if (reserved is List && reserved.isNotEmpty) {
        await callKw({
          'model': 'stock.move.line',
          'method': 'write',
          'args': [
            [reserved[0]['id']],
            lineValues,
          ],
        });
        applied++;
        continue;
      }

      if (isBatch && move == null) {
        // No picking in this batch demands this product — there is no
        // single picking a new line could sensibly belong to, so this
        // quant's content is left unapplied rather than written under the
        // batch's own id.
        continue;
      }

      final createValues = <String, dynamic>{
        ...lineValues,
        // The move's own picking — for a batch that is one of several
        // pickings, never the batch id itself.
        'picking_id': _relationId(move?['picking_id']) ?? pickingId,
        'product_id': productId,
      };
      if (quantLocationId != null) {
        createValues['location_id'] = quantLocationId;
      }
      if (move != null) {
        createValues['move_id'] = move['id'];
        createValues['location_dest_id'] = _relationId(move['location_dest_id']);
      }

      await callKw({
        'model': 'stock.move.line',
        'method': 'create',
        'args': [createValues],
      });
      applied++;
    }

    if (applied == 0) {
      return {
        'success': false,
        'reason': 'package_already_scanned',
        'message': 'This package is already scanned',
      };
    }

    return {
      'success': true,
      'reason': 'package_scanned',
      'message': 'Added $applied line(s) from package $packageName',
    };
  }

  /// Sets [packageId] as the destination package of every processed line of
  /// the picking that does not have one yet. Returns false when there is
  /// nothing to assign it to.
  Future<bool> _assignResultPackage({
    required int pickingId,
    required int packageId,
    bool isBatch = false,
  }) async {
    final lines = await callKw({
      'model': 'stock.move.line',
      'method': 'search_read',
      'args': [
        [
          _pickingScopeLeaf(pickingId, isBatch),
          ...await _processedLineLeaves(),
          ['result_package_id', '=', false],
        ],
      ],
      'kwargs': {
        'fields': ['id'],
      },
    });

    if (lines is! List || lines.isEmpty) return false;

    await callKw({
      'model': 'stock.move.line',
      'method': 'write',
      'args': [
        lines.map((line) => line['id'] as int).toList(),
        {'result_package_id': packageId},
      ],
    });
    return true;
  }

  /// Applies a GS1 scan that carried several pieces of information at once.
  ///
  /// A GS1 label typically encodes the product's GTIN, its lot or serial, the
  /// quantity and an expiry date in a single symbol. Odoo's own client applies
  /// them together to one move line, and so does this: splitting them into
  /// separate scans would create a line per element.
  Future<Map<String, dynamic>> _applyCompositeScan({
    required ResolvedScan scan,
    required int pickingId,
    required bool isManufacture,
    bool isBatch = false,
  }) async {
    final product = scan.product;
    if (product == null) {
      return {
        'success': false,
        'reason': 'invalid',
        'message': 'Scanned barcode has no known product',
      };
    }

    if (isManufacture) {
      final refusal = _closedOrderRefusal();
      if (refusal != null) return refusal;
      // Odoo confirms a draft order the first time anything is saved to it.
      await _confirmManufacturingIfDraft(pickingId);
    }

    final productId = product['id'] as int;
    final tracking = OdooCompat.normalizeTracking(product['tracking']);
    final qtyField = await _qtyField;
    final hasPicked = await _hasPicked;

    if (isManufacture && productId == producingProd?.productId) {
      return _produceScanned(
        pickingId,
        quantity: tracking == 'serial' ? 1 : (scan.quantity ?? 1),
        lotName: tracking == 'none'
            ? null
            : scan.lotName ?? _asString(scan.lot?['name']),
      );
    }

    // A serial number is one unit by definition, whatever the label claims.
    final quantity = tracking == 'serial' ? 1.0 : (scan.quantity ?? 1.0);

    // Found before the lot so a brand-new lot can be created under the same
    // company as the move it will be attached to, rather than whatever
    // company happens to be selected in the app — see
    // [_findOrCreateLotForMove].
    final move = await _findMoveForProduct(
      pickingId: pickingId,
      productId: productId,
      isManufacture: isManufacture,
      isBatch: isBatch,
    );

    int? lotId = scan.lot?['id'] as int?;
    final lotName = scan.lotName ?? _asString(scan.lot?['name']);

    // Re-resolved against the move's own company even when the barcode
    // controller already found a lot by name: it searches every company the
    // session can see, and two companies can each have their own lot
    // literally named the same thing. Trusting that resolution blindly is
    // what let a same-named lot from the wrong company through to
    // `check_company` failing at validate time — see
    // [_findOrCreateLotForMove].
    if (tracking != 'none' && lotName != null && move != null) {
      lotId = await _findOrCreateLotForMove(
        productId: productId,
        name: lotName,
        move: move,
      );
    }

    // Reuse the line that is still free, exactly as a plain product scan does, so
    // the transfer's demand is consumed.
    final sourceId = isManufacture ? null : _scannedSourceLocationId;
    final lines = move == null
        ? const <Map<String, dynamic>>[]
        : await _linesOf([move['id'] as int], productId);
    final here = lines.where(
      (line) =>
          sourceId == null || _relationId(line['location_id']) == sourceId,
    );
    final Map<String, dynamic>? target;
    if (lotId != null && lotName != null) {
      final own = lines.where((line) => _carriesLot(line, lotId!, lotName));
      if (tracking == 'serial') {
        for (final line in own) {
          if (await _processedOf(line) > 0) {
            return {
              'success': false,
              'reason': 'duplicate_serial',
              'message': 'Serial $lotName is already scanned',
            };
          }
        }
      }
      target = await _nextToFill(own) ?? here.where(_waitsForLot).firstOrNull;
    } else {
      target = await _nextToFill(here);
    }

    final expirationDate = scan.expirationDate ?? scan.useDate;
    final expirationValue =
        expirationDate != null && await _hasMoveLineExpirationDate()
            ? _odooDateTime(expirationDate)
            : null;
    final resultPackageId = scan.package?['id'];

    Map<String, dynamic> lineValues(double newQty) {
      final values = <String, dynamic>{qtyField: newQty};
      if (hasPicked) values['picked'] = true;
      if (lotId != null) {
        values['lot_id'] = lotId;
      } else if (lotName != null && tracking != 'none') {
        values['lot_name'] = lotName;
      }
      if (resultPackageId != null) values['result_package_id'] = resultPackageId;
      if (expirationValue != null) values['expiration_date'] = expirationValue;
      return values;
    }

    if (target != null) {
      final processed = await _processedOf(target);
      final sameLot =
          lotId == null ||
          lotName == null ||
          _carriesLot(target, lotId, lotName);
      // A line that was still waiting for its lot keeps a quantity typed before
      // the label was scanned, unless the label states one itself.
      final total = sameLot
          ? processed + quantity
          : (scan.quantity == null && processed > quantity
                ? processed
                : quantity);
      await callKw({
        'model': 'stock.move.line',
        'method': 'write',
        'args': [
          [target['id']],
          lineValues(tracking == 'serial' ? 1 : total),
        ],
      });
    } else {
      if (isBatch && move == null) {
        return {
          'success': false,
          'reason': 'not_in_batch',
          'message': 'This product is not part of this batch',
        };
      }
      if (isManufacture && move == null) {
        // A product the order has no move for yet: it needs a move of its own,
        // which Community never makes from a bare line (see
        // [_createManufactureMoveWithLine]).
        await _createManufactureMoveWithLine(
          productionId: pickingId,
          productId: productId,
          qty: quantity,
          lotId: lotId,
          lotName: (lotId == null && tracking != 'none') ? lotName : null,
          extraLineValues: {
            'result_package_id': ?resultPackageId,
            'expiration_date': ?expirationValue,
          },
        );
      } else {
        await callKw({
          'model': 'stock.move.line',
          'method': 'create',
          'args': [
            {
              if (isManufacture)
                'production_id': pickingId
              else
                // The move's own picking — for a batch that is one of
                // several pickings, never the batch id itself.
                'picking_id': _relationId(move?['picking_id']) ?? pickingId,
              if (move != null) 'move_id': move['id'],
              'product_id': productId,
              if (move != null || sourceId != null)
                'location_id': sourceId ?? _relationId(move?['location_id']),
              if (move != null)
                'location_dest_id': _relationId(move['location_dest_id']),
              ...lineValues(quantity),
            },
          ],
        });
      }
    }

    if (scan.locationDest != null && !isManufacture) {
      await callKw({
        'model': 'stock.move.line',
        'method': 'search',
        'args': [
          [
            _pickingScopeLeaf(pickingId, isBatch),
            ['product_id', '=', productId],
          ],
        ],
        'kwargs': const {},
      }).then((ids) async {
        if (ids is List && ids.isNotEmpty) {
          await callKw({
            'model': 'stock.move.line',
            'method': 'write',
            'args': [
              ids,
              {'location_dest_id': scan.locationDest!['id']},
            ],
          });
        }
      });
    }

    final parts = <String>[
      _asString(product['display_name']) ?? 'Product',
      if (lotName != null) 'lot $lotName',
      'qty ${_formatQty(quantity)}',
    ];
    return {
      'success': true,
      'reason': 'gs1_applied',
      'message': parts.join(' · '),
    };
  }

  /// Domain leaves selecting move lines the operator has actually processed.
  ///
  /// Odoo 16 records that as a non-zero `qty_done`. From Odoo 17 on the
  /// renamed `quantity` field is *pre-filled from the reservation*, so a
  /// non-zero value says nothing about whether anything was scanned — `picked`
  /// does. Filtering on the quantity there would treat every reserved line as
  /// already handled.
  Future<List<dynamic>> _processedLineLeaves() async {
    final compat = await OdooCompat.current();
    return compat.hasPicked
        ? [
            ['picked', '=', true],
          ]
        : [
            [compat.moveLineQty, '>', 0],
          ];
  }

  /// The complement of [_processedLineLeaves]: lines still waiting to be
  /// scanned.
  Future<List<dynamic>> _unprocessedLineLeaves() async {
    final compat = await OdooCompat.current();
    return compat.hasPicked
        ? [
            ['picked', '=', false],
          ]
        : [
            [compat.moveLineQty, '=', 0],
          ];
  }

  /// Tracking mode (`none`, `lot` or `serial`) of the product the scanned
  /// [lot] belongs to.
  ///
  /// The barcode endpoint returns `stock.lot` rows without their product's
  /// tracking mode, and a lot barcode does not have to match a product too, so
  /// reading it off the first product of the response throws whenever the scan
  /// resolved to a lot alone — which is the normal case for a lot barcode.
  Future<String> _trackingForLot(List<dynamic> products, dynamic lot) async {
    final productId = _relationId(lot is Map ? lot['product_id'] : null);

    for (final product in products) {
      if (product is Map && product['id'] == productId) {
        return OdooCompat.normalizeTracking(product['tracking']);
      }
    }
    if (productId == null) return 'none';

    final read = await callKw({
      'model': 'product.product',
      'method': 'read',
      'args': [
        [productId],
        ['tracking'],
      ],
      'kwargs': const {},
    });
    if (read is List && read.isNotEmpty) {
      return OdooCompat.normalizeTracking((read.first as Map)['tracking']);
    }
    return 'none';
  }

  /// Adds a line for a lot scanned on a transfer that has no move for its
  /// product, the way a product scan does for an untracked one.
  Future<Map<String, dynamic>> _addLotLineWithoutMove({
    required int pickingId,
    required int productId,
    required String lotName,
    required String tracking,
    required int companyId,
  }) async {
    final lotId = await findOrCreateLot(
      productId: productId,
      name: lotName,
      companyId: companyId,
    );
    if (lotId == null) {
      return {'success': false, 'message': 'Could not resolve the lot'};
    }

    if (tracking == 'serial') {
      final duplicate = await callKw({
        'model': 'stock.move.line',
        'method': 'search_count',
        'args': [
          [
            ['picking_id', '=', pickingId],
            ['lot_id', '=', lotId],
          ],
        ],
      });
      if (duplicate is int && duplicate > 0) {
        return {'success': false, 'message': 'Serial already scanned'};
      }
    }

    await callKw({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'picking_id': pickingId,
          'product_id': productId,
          'lot_id': lotId,
          'lot_name': lotName,
          await _qtyField: 1,
          if (await _hasPicked) 'picked': true,
          if (_scannedSourceLocationId != null)
            'location_id': _scannedSourceLocationId,
        },
      ],
    });
    return {'success': true, 'message': 'New lot added'};
  }

  /// The lot a lot-only scan means, when more than one lot carries that name.
  ///
  /// A lot name is unique per product (and company), not across the database,
  /// so `LOT-0001` can exist for two products at once. The scan alone cannot
  /// say which; the transfer can. Odoo's client resolves it from the line the
  /// operator is on, and this does the same from the product scanned last, then
  /// from the products the transfer is actually moving — see
  /// [ScanRules.rankLots]. Returns the scan's own lot, with no extra request,
  /// whenever there is nothing to choose between.
  Future<Map<String, dynamic>?> _chooseLot(
    ResolvedScan scan, {
    required int pickingId,
    bool isManufacture = false,
    bool isBatch = false,
  }) async {
    final scanned = scan.lot;
    // A scanned product already pinned the lot to itself.
    if (scanned == null || scan.product != null) return scanned;

    var candidates = scan.records['stock.lot'] ?? const <Map<String, dynamic>>[];

    // Odoo 16 to 18's controller answers with one lot per model, so a second
    // lot of the same name has to be asked for. 19 and 20 send them all.
    if (candidates.length < 2 && !(await OdooCompat.current()).returnsEveryMatch) {
      try {
        final siblings = await callKw({
          'model': 'stock.lot',
          'method': 'search_read',
          'args': [
            [
              ['name', '=', scanned['name']],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'name', 'ref', 'product_id'],
          },
        });
        if (siblings is List && siblings.length > 1) {
          candidates = [
            for (final row in siblings.whereType<Map>())
              Map<String, dynamic>.from(row),
          ];
        }
      } catch (_) {
        // Keeps the one lot the scan already found.
      }
    }
    if (candidates.length < 2) return scanned;

    final productIds = {
      for (final row in candidates) _relationId(row['product_id']),
    }.whereType<int>().toSet();
    final onTransfer = await _productsOnTransfer(
      productIds,
      pickingId: pickingId,
      isManufacture: isManufacture,
      isBatch: isBatch,
    );

    return ScanRules.rankLots(
      candidates,
      scanned: scan.effective,
      lastProductId: _lastScannedProductId,
      transferProductIds: onTransfer,
    ).first;
  }

  /// Which of [productIds] the transfer (or manufacturing order) has a move
  /// for. Empty when the read fails — the ranking then falls back to the
  /// server's order, which is no worse than before.
  Future<Set<int>> _productsOnTransfer(
    Set<int> productIds, {
    required int pickingId,
    bool isManufacture = false,
    bool isBatch = false,
  }) async {
    if (productIds.isEmpty) return const {};
    try {
      final moves = await callKw({
        'model': 'stock.move',
        'method': 'search_read',
        'args': [
          [
            if (isManufacture)
              await _moMoves(pickingId)
            else
              _pickingScopeLeaf(pickingId, isBatch),
            ['product_id', 'in', productIds.toList()],
          ],
        ],
        'kwargs': {
          'fields': ['product_id'],
        },
      });
      if (moves is! List) return const {};
      return {
        for (final move in moves.whereType<Map>())
          _relationId(move['product_id']),
      }.whereType<int>().toSet();
    } catch (_) {
      return const {};
    }
  }

  /// Domain leaf selecting the `stock.move` records of manufacturing order
  /// [moId].
  ///
  /// The order is asked for its own moves rather than searched for by
  /// `raw_material_production_id` / `production_id`: those also match the order's
  /// *scrap* moves, so a scan could land on the line of something already
  /// scrapped, or a duplicate-serial check could trip on a scrapped serial. Which
  /// moves are scrap is decided by a domain that differs in 16/17/18, 19 and 20 —
  /// see [ManufacturingScope].
  Future<List<dynamic>> _moMoves(int moId) async => [
    'id',
    'in',
    (await _service.fetchManufacturingScope(moId)).allMoveIds,
  ];

  /// The `stock.move` of [pickingId] (or manufacturing order) for [productId],
  /// or null when the transfer has no demand for it.
  Future<Map<String, dynamic>?> _findMoveForProduct({
    required int pickingId,
    required int productId,
    bool isManufacture = false,
    bool isBatch = false,
  }) async => (await _openMoves(
    pickingId: pickingId,
    productId: productId,
    isManufacture: isManufacture,
    isBatch: isBatch,
  )).firstOrNull;

  /// The picking type's lot policy for the picking (or batch) [pickingId],
  /// cached for as long as that stays on screen.
  ///
  /// Mirrors Odoo's `canCreateNewLot` / `useExistingLots`: `use_create_lots`
  /// permits inventing a tracking number that does not exist yet,
  /// `use_existing_lots` permits selecting one that does. A picking type with
  /// both off is not tracked through barcode at all.
  ///
  /// Fails **open** (both true) on any RPC error, matching the convention the
  /// rest of this codebase uses for capability probes — a transient failure
  /// must not silently stop an operator from recording a lot they are
  /// entitled to record.
  Future<({bool createLots, bool existingLots})> _lotPolicyFor({
    required int pickingId,
    required bool isBatch,
    bool isManufacture = false,
  }) async {
    if (_lotPolicyFetchedFor == pickingId && _lotPolicy != null) {
      return _lotPolicy!;
    }

    ({bool createLots, bool existingLots}) policy =
        (createLots: true, existingLots: true);
    try {
      if (isManufacture) {
        // An order's id is not a transfer's. Its operation type has a flag of
        // its own for the lots of components.
        final orders = await callKw({
          'model': 'mrp.production',
          'method': 'read',
          'args': [
            [pickingId],
            ['picking_type_id'],
          ],
          'kwargs': const {},
        });
        final typeId = (orders is List && orders.isNotEmpty)
            ? _relationId((orders.first as Map)['picking_type_id'])
            : null;
        final types = typeId == null
            ? null
            : await callKw({
                'model': 'stock.picking.type',
                'method': 'read',
                'args': [
                  [typeId],
                  ['use_create_components_lots'],
                ],
                'kwargs': const {},
              });
        if (types is List && types.isNotEmpty) {
          policy = (
            createLots:
                (types.first as Map)['use_create_components_lots'] != false,
            existingLots: true,
          );
        }
      } else if (isBatch) {
        // A batch has no related flags of its own; it carries the picking
        // type directly, so the flags come off the type.
        final batches = await callKw({
          'model': 'stock.picking.batch',
          'method': 'read',
          'args': [
            [pickingId],
            ['picking_type_id'],
          ],
          'kwargs': const {},
        });
        final typeId = (batches is List && batches.isNotEmpty)
            ? _relationId((batches.first as Map)['picking_type_id'])
            : null;
        if (typeId != null) {
          final types = await callKw({
            'model': 'stock.picking.type',
            'method': 'read',
            'args': [
              [typeId],
              ['use_create_lots', 'use_existing_lots'],
            ],
            'kwargs': const {},
          });
          if (types is List && types.isNotEmpty) {
            final row = types.first as Map;
            policy = (
              createLots: row['use_create_lots'] == true,
              existingLots: row['use_existing_lots'] == true,
            );
          }
        }
      } else {
        // `stock.picking` exposes both as related fields on every release
        // from 16 to 19, so one read is enough for a plain picking.
        final rows = await callKw({
          'model': 'stock.picking',
          'method': 'read',
          'args': [
            [pickingId],
            ['use_create_lots', 'use_existing_lots'],
          ],
          'kwargs': const {},
        });
        if (rows is List && rows.isNotEmpty) {
          final row = rows.first as Map;
          policy = (
            createLots: row['use_create_lots'] == true,
            existingLots: row['use_existing_lots'] == true,
          );
        }
      }
    } catch (_) {
      // Fail open — see doc comment.
      policy = (createLots: true, existingLots: true);
    }

    _lotPolicy = policy;
    _lotPolicyFetchedFor = pickingId;
    return policy;
  }

  /// The id of the `stock.lot` named [name] for [productId], creating it
  /// under the same company as [move] when the server does not have it yet.
  ///
  /// [move] must be the `stock.move` this lot is about to be attached to, and
  /// must carry a `company_id` field. Its company — not whatever company the
  /// app currently has selected — is what the new lot is created under.
  ///
  /// Odoo 16/17 default a new lot's `company_id` to the *session's* active
  /// company (`default=lambda self: self.env.company.id`); Odoo 18/19 instead
  /// compute it from the *product's* own company
  /// (`@api.depends('product_id.company_id')`). Either way, if the app's
  /// currently selected company differs from the company the picking being
  /// scanned actually belongs to — a multi-company user working a picking
  /// that isn't under their currently active company — the lot lands in the
  /// wrong company. That mismatch does not always fail immediately; it
  /// surfaces as a `check_company` error on `stock.move.line.lot_id` when the
  /// transfer is validated. Explicitly setting `company_id` to the move's own
  /// company sidesteps both versions' defaulting logic and guarantees the two
  /// can never disagree.
  Future<int?> _findOrCreateLotForMove({
    required int productId,
    required String name,
    required Map<String, dynamic> move,
  }) =>
      findOrCreateLot(
        productId: productId,
        name: name,
        companyId: _relationId(move['company_id']),
      );

  /// The id of the `stock.lot` named [name] for [productId], creating it under
  /// [companyId] when the server does not have it yet.
  ///
  /// [companyId] must be the company of the document the lot is about to be
  /// attached to — the move for a transfer, the quant's company for an
  /// inventory count — and not whichever company the app's switcher currently
  /// has selected; see [_findOrCreateLotForMove] for why the two must not be
  /// allowed to disagree.
  Future<int?> findOrCreateLot({
    required int productId,
    required String name,
    required int? companyId,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final moveCompanyId = companyId;

    // Odoo allows the same lot *name* to exist more than once for the same
    // product — once per company. A search that ignores company can find a
    // same-named lot that belongs to a different one, and reusing it is
    // exactly the bug this method exists to avoid: the move line's company is
    // forced from the move at create time (verified on every version's
    // `stock.move.line.create()` override), so a lot from another company
    // fails `check_company` the moment the transfer is validated — the
    // "Incompatible companies" error. A lot with no company at all
    // (`company_id = False`) is shared and always compatible, matching the
    // same `[('company_id', 'in', [company, False])]` shape Odoo's own
    // `_check_company_domain` builds.
    final existing = await callKw({
      'model': 'stock.lot',
      'method': 'search_read',
      'args': [
        [
          ['name', '=', trimmed],
          ['product_id', '=', productId],
          if (moveCompanyId != null)
            '|',
          if (moveCompanyId != null) ['company_id', '=', moveCompanyId],
          if (moveCompanyId != null) ['company_id', '=', false],
        ],
      ],
      'kwargs': {
        'fields': ['id'],
        'limit': 1,
      },
    });
    if (existing is List && existing.isNotEmpty) {
      return existing.first['id'] as int;
    }
    final created = await callKw({
      'model': 'stock.lot',
      'method': 'create',
      'args': [
        {
          'name': trimmed,
          'product_id': productId,
          'company_id': ?moveCompanyId,
        },
      ],
    });
    return created is int ? created : null;
  }

  /// Whether `stock.move.line` carries an `expiration_date`.
  ///
  /// The field comes from the optional `product_expiry` module rather than
  /// from a particular Odoo release, so it is probed rather than inferred from
  /// the version, and the answer is cached for the process.
  static bool? _moveLineHasExpirationDate;

  Future<bool> _hasMoveLineExpirationDate() async {
    final cached = _moveLineHasExpirationDate;
    if (cached != null) return cached;
    try {
      final fields = await callKw({
        'model': 'stock.move.line',
        'method': 'fields_get',
        'args': [
          ['expiration_date'],
          ['type'],
        ],
        'kwargs': const {},
      });
      final present = fields is Map && fields.containsKey('expiration_date');
      _moveLineHasExpirationDate = present;
      return present;
    } catch (_) {
      // Not remembered: a moment without connection says nothing about the
      // module, and would drop every expiry date until the app is restarted.
      return false;
    }
  }

  /// Formats [value] the way Odoo expects a Datetime over RPC (UTC, no `T`).
  static String _odooDateTime(DateTime value) {
    final utc = value.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
        '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}';
  }

  static String _formatQty(double value) =>
      value == value.roundToDouble() ? value.toInt().toString() : '$value';

  static String? _asString(dynamic value) =>
      (value is String && value.isNotEmpty) ? value : null;

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  /// Reads a many2one that may arrive as `[id, name]`, as `{id: …}`, as a bare
  /// id, or as `false`.
  static int? _relationId(dynamic value) {
    if (value is Map) return _relationId(value['id']);
    if (value is List && value.isNotEmpty) {
      final head = value.first;
      return head is int ? head : int.tryParse('$head');
    }
    if (value is int) return value;
    if (value is bool) return null;
    return int.tryParse('$value');
  }

  /// Processes a scanned [barcode] for the picking or manufacturing order
  /// identified by [pickingId], applying the appropriate Odoo barcode action.
  ///
  /// Handles locations, products (with and without lot/serial tracking), lots,
  /// serials, packages, GS1 barcodes, and Odoo command barcodes (validate,
  /// cancel, print, pack, etc.). Returns a result map with at minimum
  /// [success], [reason], and [message] keys.
  ///
  /// Runs through a [SerialQueue] rather than directly: a camera can report
  /// several barcodes from one capture, or several captures in quick
  /// succession, faster than one scan's Odoo round trip completes. Running
  /// them concurrently would let two scans of the same product both read the
  /// line's current quantity before either had written its update, losing one
  /// of the two increments. Queuing makes every scan's read-then-write atomic
  /// with respect to the others while still returning each caller its own
  /// scan's own result — nothing here changes what a single, isolated scan
  /// does.
  Future<Map<String, dynamic>> scanBarcode({
    required String barcode,
    required int pickingId,
    required int companyId,
    bool isManufacture = false,
    bool isBatch = false,
  }) {
    _barcodesToProcess++;
    _safeNotify();
    return _scanQueue.run(() => _performScan(
          barcode: barcode,
          pickingId: pickingId,
          companyId: companyId,
          isManufacture: isManufacture,
          isBatch: isBatch,
        )).whenComplete(() {
      _barcodesProcessed++;
      if (!_scanQueue.isBusy) {
        // Burst finished: reset so the next one starts its own count from
        // zero and the progress overlay hides between bursts.
        _barcodesProcessed = 0;
        _barcodesToProcess = 0;
      }
      _safeNotify();
    });
  }

  /// The answer to a scan that could not be looked up. Nothing may be concluded
  /// from it — least of all that the barcode is a new lot.
  static const Map<String, dynamic> _lookupFailedAnswer = {
    'success': false,
    'reason': 'lookup_failed',
    'message':
        "Couldn't look this barcode up. Check the connection and scan it again.",
  };

  /// Applies one scan on the Inventory Adjustment (count) screen, mirroring
  /// Odoo's barcode Inventory mode: a scanned product counts one more unit
  /// on its quant line (`inventory_quantity + 1`), a lot barcode counts one
  /// more of that lot, a GS1 label counts its embedded quantity, and a
  /// product not on the count yet is added with a count of 1. The counted
  /// value (`inventory_quantity`) is what moves — the on-hand value
  /// (`quantity`) only changes when the count is applied, which
  /// `stock.quant.action_validate` does identically on 16 through 19.
  Future<Map<String, dynamic>> _performCountScan({
    required String barcode,
    required int companyId,
  }) async {
    final scan = await BarcodeScanResolver.resolve(barcode);
    if (scan.lookupFailed) return _lookupFailedAnswer;

    // Which product was counted, and under which lot. A lot barcode carries
    // its product; a GS1 composite can carry product, lot and quantity at
    // once.
    // A lot name can exist for several products; the count already on screen
    // says which of them is being counted.
    var scannedLot = scan.lot;
    final lotCandidates = scan.records['stock.lot'] ?? const [];
    if (scannedLot != null && scan.product == null && lotCandidates.length > 1) {
      scannedLot = ScanRules.rankLots(
        lotCandidates,
        scanned: scan.effective,
        transferProductIds: {for (final item in _items) item.productId},
      ).first;
    }

    int? productId = _relationId(scan.product?['id']);
    var lotId = _relationId(scannedLot?['id']);
    if (productId == null && scannedLot != null) {
      productId = _relationId(scannedLot['product_id']);
    }

    if (productId == null) {
      return {
        'success': false,
        'reason': 'invalid',
        'message': 'Barcode not linked to a product',
      };
    }

    // A GS1 label naming a lot the server has never seen resolves to a name
    // with no record behind it. Creating it here is what lets the very first
    // count of a new batch carry its lot instead of silently counting it
    // against the product's lot-less quant.
    if (lotId == null && (scan.lotName?.trim().isNotEmpty ?? false)) {
      lotId = await findOrCreateLot(
        productId: productId,
        name: scan.lotName!,
        companyId: companyId,
      );
    }

    final delta = scan.quantity ?? 1.0;

    // Prefer the exact lot line; a scan without a lot goes to the lot-less
    // line so it can never silently inflate some other lot's count.
    final matches = _items.where((i) => i.productId == productId);
    final item = lotId != null
        ? matches.where((i) => i.lotId == lotId).firstOrNull
        : matches.where((i) => i.lotId == null).firstOrNull ??
            (matches.length == 1 ? matches.first : null);

    if (item != null) {
      await updateInventoryQuantity(
        item: item,
        quantity: item.quantity + delta,
        companyId: companyId,
      );
      return {
        'success': true,
        'reason': 'counted',
        'message': 'Counted ${item.quantity + delta} × ${item.name}',
      };
    }

    await addInventoryCount(
      productId: productId,
      quantity: delta,
      lotId: lotId,
      companyId: companyId,
    );
    return {
      'success': true,
      'reason': 'counted',
      'message': 'Added to count (qty $delta)',
    };
  }

  /// The actual scan logic behind [scanBarcode], run one at a time by the
  /// [SerialQueue].
  Future<Map<String, dynamic>> _performScan({
    required String barcode,
    required int pickingId,
    required int companyId,
    bool isManufacture = false,
    bool isBatch = false,
  }) async {
    try {
      if (pickingId == 0) {
        if (isManufacture) {
          // manufacture_detailed.dart passes `moId ?? 0` when its "create a
          // new MO" flow is opened before a production order actually
          // exists yet (`ManufactureScreen(moId: null, ...)` from the "+"
          // action in manufacturing_operation.dart) — never mistake that for
          // count mode, which is keyed off the same sentinel for a genuinely
          // different screen.
          return {
            'success': false,
            'reason': 'invalid_mode',
            'message': 'No manufacturing order selected yet',
          };
        }
        // Inventory-adjustment (count) mode. Odoo's barcode Inventory screen
        // treats a product scan as "counted one more": the matching quant's
        // `inventory_quantity` goes up by one (or by the GS1 quantity) and a
        // quant that isn't on the count yet gets added with a count of 1.
        // This used to be rejected outright with "only available in picking
        // mode".
        return _performCountScan(barcode: barcode, companyId: companyId);
      }

      // Odoo's own client tests the command codes before it looks anything up,
      // so a record that happens to carry the same barcode cannot shadow them.
      final command = await _handleCommandBarcode(
        barcode: barcode,
        pickingId: pickingId,
        isManufacture: isManufacture,
        isBatch: isBatch,
      );
      if (command != null) return command;

      final scan = await BarcodeScanResolver.resolve(barcode);
      if (scan.lookupFailed) return _lookupFailedAnswer;

      // An alias rule can rewrite a scanned code into a command — that is how
      // `O-BTN.validate` reaches Validate on a stock database — so the
      // commands are tested again once the nomenclature has had its say.
      if (scan.effective != barcode) {
        final aliased = await _handleCommandBarcode(
          barcode: scan.effective,
          pickingId: pickingId,
          isManufacture: isManufacture,
          isBatch: isBatch,
        );
        if (aliased != null) return aliased;
      }

      // A GS1 label carries several pieces at once — product, lot, quantity,
      // package, expiry — and has to be applied as a unit; the single-record
      // branches below can only express one of them.
      // So does the barcode of a packaging (a box of 12) or of a weighed product.
      final carriesQuantity =
          scan.product != null &&
          (scan.quantity ?? 0) > 0 &&
          OdooCompat.normalizeTracking(scan.product!['tracking']) == 'none';
      if (scan.isComposite || carriesQuantity) {
        return await _applyCompositeScan(
          scan: scan,
          pickingId: pickingId,
          isManufacture: isManufacture,
          isBatch: isBatch,
        );
      }

      // Scanning a package pulls its whole content onto the transfer, which is
      // the cluster-pack flow; it is not expressible as a product scan.
      if (!isManufacture && (scan.package != null || scan.packageName != null)) {
        return _applyPackageScan(
          scan: scan,
          pickingId: pickingId,
          isBatch: isBatch,
        );
      }

      // A lot name can exist for several products at once; which one this scan
      // means depends on what the transfer is moving.
      final chosenLot = await _chooseLot(
        scan,
        pickingId: pickingId,
        isManufacture: isManufacture,
        isBatch: isBatch,
      );

      final locations = <dynamic>[if (scan.location != null) scan.location!];
      final products = <dynamic>[if (scan.product != null) scan.product!];
      final lots = <dynamic>[?chosenLot];
      final packages = <dynamic>[if (scan.package != null) scan.package!];
      // The products the lookup sent back with a lot — not a product scan, but
      // where the lot's tracking mode is read from without another request.
      final lotProducts = <dynamic>[
        ...?scan.records['product.product'],
      ];

      // Odoo's `previousProduct`: remembered here, at the one point every
      // resolved product scan passes through, so a bare tracking number
      // scanned next lands on the product the operator just scanned rather
      // than on whichever tracked line sits first in the list.
      if (products.isNotEmpty) {
        final scannedId = products[0] is Map ? products[0]['id'] : null;
        if (scannedId is int) _lastScannedProductId = scannedId;
      }

      if (locations.isEmpty &&
          products.isEmpty &&
          lots.isEmpty &&
          packages.isEmpty) {
        // The lookup above found nothing — it fails quietly on a bad moment
        // of connectivity — so a plain location barcode gets one more direct
        // look before the scan is written off. (A manufacturing order has no
        // locations to scan, and its id is not a picking's.)
        final location =
            isManufacture ? null : await _findLocationByBarcode(barcode);
        if (location != null) {
          return _applyLocationScan(
            location: location,
            pickingId: pickingId,
            isBatch: isBatch,
          );
        }

        // A barcode that matched no record at all is, in Odoo's own client, a
        // new lot/serial number for the tracked product being worked on:
        //
        //   // If the current product is tracked and the barcode doesn't fit
        //   // anything else, we assume it's a new lot/serial number.
        //   if (previousProduct.tracking !== 'none' && !barcodeData.match &&
        //       this.canCreateNewLot) { barcodeData.lotName = barcode; ... }
        //
        // — `stock_barcode/static/src/models/barcode_model.js`, byte-identical
        // on 16, 17, 18 and 19, so no version gate is needed here.
        //
        // This used to require the scan to literally start with `SN` or `LOT`,
        // which has no counterpart anywhere in Odoo and rejected the
        // overwhelming majority of real tracking numbers — they look like
        // `0000123` or `ABC-2024-001`. Anything already matching a record
        // (including an existing `stock.lot`) was resolved further up, so
        // reaching here genuinely means "not a known record".
        // Odoo gates this on `canCreateNewLot` — a picking type with
        // `use_create_lots` off must not have tracking numbers invented on
        // it, and one with neither flag set is not lot-tracked via barcode at
        // all. Without this the app happily created lots on picking types
        // configured to forbid exactly that.
        final lotPolicy = await _lotPolicyFor(
          pickingId: pickingId,
          isBatch: isBatch,
          isManufacture: isManufacture,
        );
        if (!lotPolicy.createLots) {
          return {
            'success': false,
            'reason': 'invalid',
            'message': lotPolicy.existingLots
                ? 'Unknown barcode. This operation type only accepts existing '
                    'lot/serial numbers.'
                : 'Unknown barcode.',
          };
        }

        // Odoo attaches the tracking number to `previousProduct` — the line
        // just scanned — so prefer that product when it is tracked, and only
        // fall back to scanning the list when nothing has been scanned yet.
        final lastItem = _lastScannedProductId == null
            ? null
            : _items
                .where((i) => i.productId == _lastScannedProductId)
                .firstOrNull;

        final wantsSerial = lastItem != null
            ? lastItem.tracking == 'serial'
            : _items.any((i) => i.tracking == 'serial');
        final wantsLot = lastItem != null
            ? lastItem.tracking == 'lot'
            : _items.any((i) => i.tracking == 'lot');

        // The old prefixes are kept, but only to disambiguate a picking that
        // holds both a serial- and a lot-tracked product; they are no longer
        // required for the scan to be recognised at all.
        final prefersLot = barcode.startsWith('LOT');

        // A new tracking number is written to the order, so a draft one is
        // confirmed first, as Odoo does on save.
        if (isManufacture && (wantsSerial || wantsLot)) {
          final refusal = _closedOrderRefusal();
          if (refusal != null) return refusal;
          await _confirmManufacturingIfDraft(pickingId);
        }

        if (wantsSerial && !(prefersLot && wantsLot)) {
          return handleSerialScan(
            barcode: barcode,
            pickingId: pickingId,
            isManufacture: isManufacture,
            isBatch: isBatch,
            preferredProductId: lastItem?.productId,
          );
        } else if (wantsLot) {
          return handleLotScan(
            barcode: barcode,
            pickingId: pickingId,
            isManufacturing: isManufacture,
            isBatch: isBatch,
            preferredProductId: lastItem?.productId,
          );
        }

        return {
          'success': false,
          'reason': 'invalid',
          'message': ScanRules.unknownBarcodeMessage(barcode),
        };
      }

      if (isManufacture) {
        final refusal = _closedOrderRefusal();
        if (refusal != null) return refusal;

        // Everything below writes to the order, and a draft one has nothing to
        // write to yet: no move lines, and `qty_producing` is not propagated
        // to the moves. Odoo's own screen confirms it on the first save.
        await _confirmManufacturingIfDraft(pickingId);

        if (products.isNotEmpty && lots.isEmpty) {
          final productId = products[0]['id'] as int;

          // Odoo's own client special-cases this exact comparison
          // (`barcode_mrp_model.js._findLine`): a scan of the item being made
          // produces one more instead of consuming it as a component.
          if (productId == producingProd?.productId) {
            return await _produceScanned(pickingId);
          }

          final moves = await _openMoves(
            pickingId: pickingId,
            productId: productId,
            isManufacture: true,
          );
          if (moves.isEmpty) {
            await _createManufactureMoveWithLine(
              productionId: pickingId,
              productId: productId,
              qty: 1,
            );
            return {
              'success': true,
              'reason': 'already_fulfilled',
              'message': 'new added',
            };
          }
          if (products[0]['tracking'] == 'lot') {
            return await _waitForLot(
              move: moves.first,
              productId: productId,
              pickingId: pickingId,
              isManufacture: true,
            );
          }
          return await _countProduct(
            move: moves.first,
            productId: productId,
            pickingId: pickingId,
            isManufacture: true,
          );
        }
        if (lots.isNotEmpty) {
          final productId = _relationId(lots[0]['product_id']);
          if (productId == null) {
            return {'success': false, 'message': 'Lot has no product'};
          }
          final tracking = await _trackingForLot(lotProducts, lots[0]);
          final lotName = lots[0]['name'] as String;

          if (productId == producingProd?.productId) {
            // The lot of what is being made. The first one also starts the
            // production; after that it only says which lot it goes to.
            final made = producingProd!.quantity;
            return await _produceScanned(
              pickingId,
              quantity: made > 0 && tracking != 'serial' ? 0 : 1,
              lotName: lotName,
            );
          }

          final moves = await _openMoves(
            pickingId: pickingId,
            productId: productId,
            isManufacture: true,
          );
          if (moves.isEmpty) {
            return {'success': false, 'message': 'No move found'};
          }
          return tracking == 'serial'
              ? await _countSerial(
                  name: lotName,
                  productId: productId,
                  moves: moves,
                  pickingId: pickingId,
                  isManufacture: true,
                )
              : await _countLot(
                  name: lotName,
                  productId: productId,
                  moves: moves,
                  pickingId: pickingId,
                  isManufacture: true,
                );
        }

        return {
          'success': false,
          'reason': 'invalid',
          'message': ScanRules.unknownBarcodeMessage(barcode),
        };
      } else {
        if (lots.isNotEmpty) {
          final productId = _relationId(lots[0]['product_id']);
          if (productId == null) {
            return {'success': false, 'message': 'Lot has no product'};
          }
          final tracking = await _trackingForLot(lotProducts, lots[0]);
          final lotName = lots[0]['name'] as String;

          final moves = await _openMoves(
            pickingId: pickingId,
            productId: productId,
            isBatch: isBatch,
          );

          if (moves.isEmpty) {
            if (isBatch) {
              // No picking in this batch demands this product — there is no
              // single picking a new line could sensibly belong to.
              return {
                'success': false,
                'reason': 'not_in_batch',
                'message': 'This product is not part of this batch',
              };
            }
            // A product that is not on the transfer is added by scanning it, so
            // scanning one of its lots adds it too — rejecting the lot while
            // accepting the product made the same batch scan or not depending
            // on which label happened to be read.
            return _addLotLineWithoutMove(
              pickingId: pickingId,
              productId: productId,
              lotName: lotName,
              tracking: tracking,
              companyId: companyId,
            );
          }

          return tracking == 'serial'
              ? await _countSerial(
                  name: lotName,
                  productId: productId,
                  moves: moves,
                  pickingId: pickingId,
                  isManufacture: false,
                )
              : await _countLot(
                  name: lotName,
                  productId: productId,
                  moves: moves,
                  pickingId: pickingId,
                  isManufacture: false,
                );
        }

        if (locations.isNotEmpty) {
          return _applyLocationScan(
            location: Map<String, dynamic>.from(locations[0] as Map),
            pickingId: pickingId,
            isBatch: isBatch,
          );
        }

        if (products.isNotEmpty && lots.isEmpty) {
          final productId = products[0]['id'] as int;
          final waitsForLot = products[0]['tracking'] == 'lot';

          final moves = await _openMoves(
            pickingId: pickingId,
            productId: productId,
            isBatch: isBatch,
          );
          if (moves.isEmpty) {
            if (isBatch) {
              // No picking in this batch demands this product — there is no
              // single picking a new line could sensibly belong to.
              return {
                'success': false,
                'reason': 'not_in_batch',
                'message': 'This product is not part of this batch',
              };
            }
            await callKw({
              'model': 'stock.move.line',
              'method': 'create',
              'args': [
                {
                  'picking_id': pickingId,
                  'product_id': productId,
                  await _qtyField: waitsForLot ? 0 : 1,
                  if (await _hasPicked) 'picked': !waitsForLot,
                },
              ],
            });
            return waitsForLot
                ? {
                    'success': true,
                    'message': 'Product added (waiting for lot/serial)',
                  }
                : {
                    'success': true,
                    'reason': 'already_fulfilled',
                    'message': 'new added',
                  };
          }

          return waitsForLot
              ? await _waitForLot(
                  move: moves.first,
                  productId: productId,
                  pickingId: pickingId,
                  isManufacture: false,
                )
              : await _countProduct(
                  move: moves.first,
                  productId: productId,
                  pickingId: pickingId,
                  isManufacture: false,
                );
        }

        return {
          'success': false,
          'reason': 'error',
          'message': 'Scan failed: scanner not identified',
        };
      }
    } catch (e) {
      return {
        'success': false,
        'reason': 'error',
        'message': readableOdooError(
          e,
          generic: "Couldn't process this scan. Please try again.",
        ),
      };
    }
  }

  /// Whether every item in the current picking has been fully fulfilled.
  bool get allItemsFulfilled {
    if (_items.isEmpty) return false;
    return _items.every((item) => item.isFulfilled);
  }

  /// The number of items that have been fully fulfilled.
  int get fulfilledItemsCount {
    return _items.where((item) => item.isFulfilled).length;
  }

  /// The number of items that have not yet been fully fulfilled.
  int get unfulfilledItemsCount {
    return _items.where((item) => !item.isFulfilled).length;
  }

  /// Records [barcode] as received from a batch-style input (an RFID reader,
  /// or any source that hands the app many tags from one physical action) and
  /// scans it exactly as [scanBarcode] would.
  ///
  /// Tags are applied immediately rather than collected and flushed after a
  /// pause: an operator relies on the per-tag beep/vibrate to know a tag
  /// registered, and waiting for a quiet moment before doing anything would
  /// delay that feedback for the whole burst. [SerialQueue] inside
  /// [scanBarcode] still guarantees tags are applied one at a time, so a fast
  /// burst cannot race itself the way an unqueued loop would.
  Future<Map<String, dynamic>> addToBuffer(
    String barcode, {
    required int pickingId,
    required int companyId,
    bool isManufacture = false,
  }) {
    _receivedRFIDs.add(barcode);
    _totalRFIDs.add(barcode);
    _safeNotify();
    return scanBarcode(
      barcode: barcode,
      pickingId: pickingId,
      companyId: companyId,
      isManufacture: isManufacture,
    );
  }

  /// Clears the list of received RFID barcodes for the current session.
  void clearRFIDCounts() {
    _receivedRFIDs.clear();
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Sets the quantity — and, with [lotName], the lot or serial — being produced
  /// on manufacturing order [moid], as the pencil on the "Producing" card of
  /// Odoo's barcode screen does, and reloads it.
  ///
  /// A draft order is confirmed first. The quantity is carried over to the
  /// components and by-products ([CountInventoryService.setProducingQuantity]),
  /// down as well as up. A done order can be edited too — Odoo 18 to 20 keep the
  /// card live there, and `mrp.production.write` updates the finished move — but
  /// has no moves left to carry it to. A cancelled one cannot.
  Future updateProduction({
    required int moid,
    required double quantity,
    String? lotName,
  }) => _savingProducing(() => _updateProduction(moid, quantity, lotName));

  Future<void> _updateProduction(
    int moid,
    double quantity,
    String? lotName,
  ) async {
    await _confirmManufacturingIfDraft(moid);

    final scope = await _service.fetchManufacturingScope(moid);
    if (scope.state == 'cancel') {
      throw Exception('A cancelled order cannot be changed.');
    }
    if (quantity < 0) {
      throw Exception('The produced quantity cannot be negative.');
    }

    final compat = await OdooCompat.current();
    // Odoo's barcode client holds a serial-tracked order to one unit before
    // 19 ("To produce more products create a new MO."), and core forces
    // `qty_producing` back to 1 in the same releases.
    final tracking = producingProd?.tracking;
    if (tracking == 'serial' &&
        !compat.moSerialAllowsMoreThanOne &&
        quantity > 1) {
      throw Exception('To produce more products create a new MO.');
    }

    final lot = lotName?.trim() ?? '';
    final tracked = tracking == 'serial' || tracking == 'lot';
    if (lot.isNotEmpty && tracked && scope.productId != null) {
      if (scope.state == 'done' && !compat.doneOrderLotFollowsWrite) {
        // 19 and 20 no longer write the lot onto the finished move lines of a
        // done order, so the lot would change on the order and not on what
        // was made.
        throw Exception(
          "The lot of a finished order can't be changed on this Odoo version.",
        );
      }
      final order = await callKw({
        'model': 'mrp.production',
        'method': 'read',
        'args': [
          [moid],
          ['company_id'],
        ],
        'kwargs': const {},
      });
      final companyId = (order is List && order.isNotEmpty)
          ? _relationId((order.first as Map)['company_id'])
          : null;
      final lotId = await findOrCreateLot(
        productId: scope.productId!,
        name: lot,
        companyId: companyId,
      );
      if (lotId != null) {
        await _service.setProducingLot(
          moId: moid,
          lotId: lotId,
          // A serial added to an order for several units joins the others; a
          // lot, or the only serial of a one-unit order, replaces what was set.
          replace: !(tracking == 'serial' && compat.moSerialAllowsMoreThanOne),
        );
      }
    }

    // Written, then carried over to the components — a plain write leaves them
    // untouched in every release. A done order has no moves left to carry it
    // to; `mrp.production.write` itself updates what was produced.
    await _service.setProducingQuantity(
      moId: moid,
      quantity: quantity,
      state: scope.state,
    );

    // No pending card at the head of the component list: nothing is being added
    // there. The Producing card shows its own sheen while this runs.
    await load(moid, keepScanState: true, silent: true, showPending: false);
  }

  /// Has Odoo generate the lot or serial number to produce on [moid] (what the
  /// "+" beside the lot does in its own barcode screen), then reloads.
  Future<void> generateProducingLot(int moid) => _savingProducing(() async {
    await _confirmManufacturingIfDraft(moid);
    await _service.generateProducingLot(moid);
    await load(moid, keepScanState: true, silent: true, showPending: false);
  });

  /// Adds a new product line to the manufacturing order via [_service] and reloads.
  Future addProductManufacture({
    required int moveId,
    required int productId,
    required double quantity,
  }) async {
    try {
      final res = await _service.addProduct(
        moveId: moveId,
        productId: productId,
        quantity: quantity,
      );
      await load(res);
    } catch (e) {
      rethrow;
    }
  }

  /// The company of manufacturing order [productionId], which a lot created for
  /// it must belong to.
  Future<int?> _productionCompanyId(int productionId) async {
    final rows = await callKw({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [productionId],
        ['company_id'],
      ],
      'kwargs': const {},
    });
    if (rows is! List || rows.isEmpty) return null;
    return _relationId((rows.first as Map)['company_id']);
  }

  /// Adds a component — or, with [byProduct], a by-product — to the
  /// manufacturing order [productionId] and reloads its items.
  ///
  /// [locationId] is where a component is taken from and [destinationLocationId]
  /// where a by-product goes; the other end is the order's own (see
  /// [_createManufactureMoveWithLine]).
  Future addComponents({
    required int productionId,
    required double quantity,
    required int productId,
    required int locationId,
    String lotName = "",
    int? lotId,
    int? ownerId,
    int? destinationLocationId,
    bool byProduct = false,
  }) async {
    try {
      // The pending card shimmers at the head of the list until the new
      // component is there, instead of the list going blank.
      await _tracked(() async {
        // Odoo confirms a draft order the first time anything is saved to it.
        await _confirmManufacturingIfDraft(productionId);
        // A typed lot is created now, as Odoo's many2one "Create" does: a bare
        // `lot_name` on a component line only becomes a lot at Produce when the
        // order type has `use_create_lots`, and never on a line with no move.
        var resolvedLotId = lotId;
        if (resolvedLotId == null && lotName.trim().isNotEmpty) {
          resolvedLotId = await findOrCreateLot(
            productId: productId,
            name: lotName,
            companyId: await _productionCompanyId(productionId),
          );
        }
        await _createManufactureMoveWithLine(
          productionId: productionId,
          productId: productId,
          qty: quantity,
          lotId: resolvedLotId,
          lotName: resolvedLotId == null ? lotName : null,
          sourceLocationId: locationId,
          destinationLocationId: destinationLocationId,
          ownerId: ownerId,
          byProduct: byProduct,
        );

        await _loadManufacturing(productionId, true, true);
      });
    } catch (e) {
      rethrow;
    }
  }
}
