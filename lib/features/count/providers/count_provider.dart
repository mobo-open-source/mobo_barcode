import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobo_barcode/shared/helper/helper_method.dart';
import 'package:open_file/open_file.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../operations/models/manufacturingItem.dart';
import '../model/inventory_item_model.dart';
import '../services/count_inventory_service.dart';

/// Manages inventory items for both inventory-count mode and picking/manufacturing
/// mode, including barcode scanning, quantity updates, validation, and RFID batch
/// buffering.
class CountProvider extends ChangeNotifier {
  final CountInventoryService _service;

  /// Creates a [CountProvider] backed by the given [_service].
  CountProvider(this._service);

  final List<InventoryItem> _items = [];
  bool _isLoading = false;
  String? _error;
  bool _isPickingMode = false;
  int? _currentPickingId;
  int? _pickingLocationId;
  int? _pickingLocationDestId;

  /// The Odoo state of the currently loaded picking (e.g. [done], [assigned]).
  String? currentPickingState;

  /// The item representing the finished product being produced, if in manufacturing mode.
  InventoryItem? producingProd;

  final List<String> _bufferedBarcodes = [];
  Timer? _bufferingTimer;

  /// Batch window in milliseconds used to collect RFID barcodes before processing.
  final int _batchTimeMs = 2000;

  final List<String> _receivedRFIDs = [];
  final List<String> _totalRFIDs = [];

  int _barcodesProcessed = 0;
  int _barcodesToProcess = 0;
  bool _isUIBlocked = false;

  /// All currently loaded inventory items.
  List<InventoryItem> get items => _items;

  /// Whether the item list is empty.
  bool get isEmpty => _items.isEmpty;

  /// Whether a network operation is in progress.
  bool get isLoading => _isLoading;

  /// The last error message, or null if the last operation succeeded.
  String? get error => _error;

  bool _isPackingEnabled = false;

  /// Whether the provider is operating in picking mode (stock.move.line based).
  bool get isPickingMode => _isPickingMode;

  /// Whether the [Put in Pack] action is enabled for the current picking.
  bool get isPackingEnabled => _isPackingEnabled;

  /// The ID of the currently loaded picking or manufacturing order.
  int? get currentPickingId => _currentPickingId;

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
  bool get isUIBlocked => _isUIBlocked;

  /// Whether there are barcodes waiting in the RFID buffer.
  bool get hasBufferedBarcodes => _bufferedBarcodes.isNotEmpty;

  /// Fetches inventory counts from Odoo for the given [companyId].
  ///
  /// Pass [silent] as true to refresh data without triggering the loading shimmer.
  Future<void> fetchItems({required int companyId, bool silent = false}) async {
    if (!silent) {
      _isLoading = true;
      notifyListeners();
    }
    _error = null;
    currentPickingState = null;
    _currentPickingId = null;
    _isPickingMode = false;

    try {
      final results = await _service.fetchInventoryCounts(companyId: companyId);
      _items.clear();

      for (final res in results) {
        _items.add(InventoryItem.fromOdoo(res));
      }

      if (!silent) {
        _isLoading = false;
      }
      notifyListeners();
    } catch (e) {
      if (!silent) {
        _isLoading = false;
      }
      _error = e.toString();
      notifyListeners();
    }
  }

  /// Manufacturing component items for the current production order.
  List<ManufacturingItem> itemsss = [];

  /// The most recently scanned manufacturing item.
  ManufacturingItem? lastScanned;

  /// All manufacturing items that are BOM components (have a [bomLineId]).
  List<ManufacturingItem> get components =>
      itemsss.where((e) => e.bomLineId != null).toList();

  /// All manufacturing items that represent finished products (no [bomLineId]).
  List<ManufacturingItem> get finished =>
      itemsss.where((e) => e.bomLineId == null).toList();

  /// Loads move lines for the manufacturing order identified by [moId].
  Future<void> load(int moId) async {
    _isLoading = true;
    _error = null;
    currentPickingState = null;
    _isPickingMode = true;
    _isPackingEnabled = false;
    _currentPickingId = moId;
    producingProd = null;
    _items.clear();
    notifyListeners();

    final results = await _service.fetchItems(moId);

    for (final res in results) {
      final item = InventoryItem.fromMoveLine(res);
      final moveName = res['move_id'][1] ?? "";

      if (moveName.contains('Production>Stock')) {
        producingProd = item;
        final moves = await OdooSessionManager.callKwWithCompany({
          'model': 'mrp.production',
          'method': 'read',
          'args': [
            [moId],
          ],
          'kwargs': {},
        });
        if (moves != null) {
          producingProd = producingProd!.copyWith(
            quantity: moves[0]['qty_producing'],
          );
        }
      } else if (moveName.contains('Stock>Production')) {
        _items.add(item);
      }
    }

    _isLoading = false;
    notifyListeners();
  }

  /// Increments the [doneQty] of [item] by one and persists the change to Odoo.
  Future<void> increment(ManufacturingItem item) async {
    item.doneQty += 1;
    lastScanned = item;

    await _service.updateQty(item.id, item.doneQty);
    notifyListeners();
  }

  /// Validates the manufacturing order identified by [moId].
  Future<void> validate(int moId) async {
    await _service.validate(moId);
  }

  /// Triggers the [Put in Pack] action for the move line with the given [id] and
  /// refreshes the picking items afterwards.
  Future actionPutInPack(int id) async {
    try {
      _isLoading = true;
      notifyListeners();
      final result = await _service.actionPutInPack(moveLineId: id);
      if (result.isNotEmpty) {
        await fetchPickingItems(pickingId: id);
        return "Items are Packed Successfully";
      }
    } catch (e) {
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Fetches [stock.move.line] records for the picking identified by [pickingId].
  ///
  /// Sets the provider into picking mode and resolves source/destination location IDs
  /// from the picking header record.
  Future<void> fetchPickingItems({
    required int pickingId,
    bool isManufacture = false,
  }) async {
    _isLoading = true;
    _error = null;
    _isPickingMode = true;
    currentPickingState = null;
    _isPackingEnabled = false;
    _currentPickingId = pickingId;
    notifyListeners();
    try {
      final enabled = await _service.isPackingEnabled();
      _isPackingEnabled = enabled;
      notifyListeners();

      final pickingDetails = await _service.fetchPickingDetails(
        pickingId: pickingId,
      );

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

      final results = await _service.fetchPickingMoveLines(
        pickingId: pickingId,
      );
      _items.clear();

      for (final res in results) {
        _items.add(InventoryItem.fromMoveLine(res));
      }

      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _error = e.toString();
      notifyListeners();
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
      notifyListeners();
      final result = await _service.validateQuant(
        quantId: quantId,
        companyId: companyId,
      );
      await _handleValidationResult(result, companyId);
      await fetchItems(companyId: companyId);
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _handleValidationResult(dynamic result, int companyId) async {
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
  }

  /// Validates the picking identified by [pickingId] and refreshes its move lines.
  Future validatePicking({
    required int pickingId,
    required int companyId,
    bool skipBackorder = true,
    bool barcodeTrigger = true,
  }) async {
    try {
      _isLoading = true;
      _error = null;
      notifyListeners();
      await _service.validatePicking(
        pickingId: pickingId,
        companyId: companyId,
        skipBackorder: skipBackorder,
        barcodeTrigger: barcodeTrigger,
      );

      await fetchPickingItems(pickingId: pickingId);
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _error = e.toString();
      notifyListeners();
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
            _items[index] = item.copyWith(
              quantity: quantity,
              theoreticalQuantity: result['quantity_product_uom'] != 0
                  ? result['quantity_product_uom']
                  : item.theoreticalQuantity,
              lotName: result['lot_name'] != false ? result['lot_name'] : "",
            );

            notifyListeners();
          }
        }
        return;
      }
      final result = await _service.saveInventoryCount(
        productId: item.productId,
        locationId: item.locationId,
        quantity: quantity,
        lotId: item.lotId,
        quantId: item.id,
        companyId: companyId,
        lotName: serialNumber,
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

      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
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
  }) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final defaults = await _service.getOnchangeDefaults(
        locationId: locationId,
        companyId: companyId,
      );

      final inventoryDate =
          defaults['inventory_date']?.toString() ??
          DateTime.now().toIso8601String().split('T')[0];

      final effectiveLocationId =
          locationId ??
          (defaults['location_id'] is List
              ? defaults['location_id'][0]
              : defaults['location_id']?['id'] ?? defaults['location_id']);

      final quantId = await _service.findQuantId(
        productId: productId,
        locationId: effectiveLocationId ?? 8,
        companyId: companyId,
      );

      await _service.saveInventoryCount(
        productId: productId,
        locationId: effectiveLocationId ?? 8,
        quantity: quantity,
        lotId: lotId,
        quantId: quantId,
        companyId: companyId,
        inventoryDate: inventoryDate,
      );

      await fetchItems(companyId: companyId);

      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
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

      final effectiveLocationId =
          locationId ??
          (defaults['location_id'] is List
              ? defaults['location_id'][0]
              : defaults['location_id']?['id'] ?? defaults['location_id']);

      return await _service.getQuantOnchange(
        productId: productId,
        locationId: effectiveLocationId ?? 8,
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
    notifyListeners();
  }

  /// Removes all items from the local list and notifies listeners.
  void clearItems() {
    _items.clear();
    notifyListeners();
  }

  /// Validates all currently loaded inventory quants in parallel, handles any
  /// tracking-confirmation actions, then refreshes the item list.
  Future<void> validateAll({required int companyId}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final results = await Future.wait(
        _items.map(
          (it) => _service.validateQuant(quantId: it.id, companyId: companyId),
        ),
      );

      for (final res in results) {
        await _handleValidationResult(res, companyId);
      }

      await fetchItems(companyId: companyId);

      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _error = e.toString();
      notifyListeners();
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
      await _service.updateMoveLineQuantity(
        moveLineId: item.moveLineId!,
        quantity: quantity,
        companyId: companyId,
      );

      final index = _items.indexWhere((i) => i.id == item.id);
      if (index != -1) {
        _items[index] = _items[index].copyWith(quantity: quantity);
      }

      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  /// Creates a new [stock.move.line] for [productId] in the picking identified by
  /// [pickingId], then refreshes the picking's move lines.
  Future<void> addPickingProduct({
    required int pickingId,
    required int productId,
    required int locationId,
    required int locationDestId,
    required double qtyDone,
    required int companyId,
  }) async {
    _error = null;

    try {
      await _service.createMoveLineForPicking(
        pickingId: pickingId,
        productId: productId,
        locationId: locationId,
        locationDestId: locationDestId,
        qtyDone: qtyDone,
        companyId: companyId,
      );

      await fetchPickingItems(pickingId: pickingId);
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  /// Assigns [barcode] as a serial number to the first serial-tracked item in the
  /// current picking, creating a new [stock.lot] if needed.
  ///
  /// Returns a result map with [success] and [message] keys.
  Future<Map<String, dynamic>> handleSerialScan({
    required String barcode,
    required int pickingId,
    bool isManufacture = false,
  }) async {
    try {
      InventoryItem? targetItem;
      try {
        targetItem = _items.firstWhere(
          (item) => item.tracking == "serial",
        );
      } catch (e) {
        targetItem = null;
      }
      if (targetItem == null) {
        return {
          'success': false,
          'message': 'No serial product found',
        };
      }
      final productId = targetItem.productId;

      final existingLot = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.lot',
        'method': 'search_read',
        'args': [
          [
            ['name', '=', barcode],
            ['product_id', '=', productId],
          ]
        ],
        'kwargs': {
          'fields': ['id'],
          'limit': 1,
        },
      });
      int lotId;
      if (existingLot.isNotEmpty) {
        lotId = existingLot[0]['id'];
      } else {
        lotId = await OdooSessionManager.callKwWithCompany({
          'model': 'stock.lot',
          'method': 'create',
          'args': [
            {
              'name': barcode,
              'product_id': productId,
            }
          ],
        });
      }

      final duplicate = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'search_count',
        'args': [
          [
            ['picking_id', '=', pickingId],
            ['lot_id', '=', lotId],
          ]
        ],
      });

      if (duplicate > 0) {
        return {
          'success': false,
          'message': 'Serial already scanned',
        };
      }

      final moves = await OdooSessionManager.callKwWithCompany({
        "model": "stock.move",
        "method": "search_read",
        "args": [
          [
            ['picking_id', '=', pickingId],
            ['product_id', '=', productId],
          ],
        ],
        "kwargs": {
          "fields": ["id", "location_id", "location_dest_id"],
          "limit": 1,
        },
      });

      if (moves.isEmpty) {
        return {
          'success': false,
          'message': 'No move found',
        };
      }

      final move = moves[0];
      final moveId = move['id'];
      final locationId = move['location_id'][0];
      final locationDestId = move['location_dest_id'][0];

      final emptyLines = await OdooSessionManager.callKwWithCompany({
        "model": "stock.move.line",
        "method": "search_read",
        "args": [
          [
            ['move_id', '=', moveId],
            ['product_id', '=', productId],
            ['lot_id', '=', false],
          ],
        ],
        "kwargs": {
          "fields": ["id"],
          "limit": 1,
        },
      });

      if (emptyLines.isNotEmpty) {
        final lineId = emptyLines[0]['id'];

        await OdooSessionManager.callKwWithCompany({
          "model": "stock.move.line",
          "method": "write",
          "args": [
            [lineId],
            {
              'lot_id': lotId,
              "lot_name": barcode,
              'qty_done': 1,
            },
          ],
        });

        return {
          'success': true,
          'message': 'Serial assigned',
        };
      }

      await OdooSessionManager.callKwWithCompany({
        "model": "stock.move.line",
        "method": "create",
        "args": [
          {
            'picking_id': pickingId,
            'move_id': moveId,
            'product_id': productId,
            'lot_id': lotId,
            'qty_done': 1,
            "lot_name": barcode,
            'location_id': locationId,
            'location_dest_id': locationDestId,
          },
        ],
      });

      return {
        'success': true,
        'message': 'Serial added',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Something went wrong',
      };
    }
  }

  /// Assigns [barcode] as a lot number to the first lot-tracked, unassigned item
  /// in the current picking, creating or reusing a [stock.lot] as appropriate.
  ///
  /// Returns a result map with [success] and [message] keys.
  Future<Map<String, dynamic>> handleLotScan({
    required String barcode,
    required int pickingId,
    bool isManufacturing = false,
  }) async {
    try {
      InventoryItem? targetItem;
      try {
        targetItem = _items.firstWhere(
          (item) => item.tracking == "lot" && item.lotId == null,
        );
      } catch (e) {
        targetItem = null;
      }

      if (targetItem == null) {
        return {
          'success': false,
          'message': 'No lot-free product found,Please add product before scan lot',
        };
      }

      if (!isManufacturing) {
        final existingLot = await OdooSessionManager.callKwWithCompany({
          'model': 'stock.lot',
          'method': 'search_read',
          'args': [
            [
              ['name', '=', barcode],
              ['product_id', '=', targetItem.productId],
            ]
          ],
          'kwargs': {
            'fields': ['id'],
            'limit': 1,
          },
        });

        int lotId;

        if (existingLot.isNotEmpty) {
          lotId = existingLot[0]['id'];
        } else {
          lotId = await OdooSessionManager.callKwWithCompany({
            'model': 'stock.lot',
            'method': 'create',
            'args': [
              {
                'name': barcode,
                'product_id': targetItem.productId,
              }
            ],
          });
        }

        final moves = await OdooSessionManager.callKwWithCompany({
          "model": "stock.move",
          "method": "search_read",
          "args": [
            [
              ['picking_id', '=', pickingId],
              ['product_id', '=', targetItem.productId],
            ],
          ],
          "kwargs": {
            "fields": ["id", "location_id", "location_dest_id"],
            "limit": 1,
          },
        });

        if (moves.isEmpty) {
          return {
            'success': false,
            'message': 'No move found Please check and try again',
          };
        }

        final move = moves[0];
        final moveId = move['id'];
        final locationId = move['location_id'][0];
        final locationDestId = move['location_dest_id'][0];

        final existingLine = await OdooSessionManager.callKwWithCompany({
          "model": "stock.move.line",
          "method": "search_read",
          "args": [
            [
              ['move_id', '=', moveId],
              ['product_id', '=', targetItem.productId],
              ['lot_id', '=', lotId],
            ],
          ],
          "kwargs": {
            "fields": ["id", "qty_done"],
            "limit": 1,
          },
        });

        if (existingLine.isNotEmpty) {
          final lineId = existingLine[0]['id'];
          final currentQty = existingLine[0]['qty_done'] ?? 0;

          await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "write",
            "args": [
              [lineId],
              {'qty_done': currentQty + 1},
            ],
          });

          return {
            'success': true,
            'message': 'Lot quantity updated',
          };
        }

        final emptyLines = await OdooSessionManager.callKwWithCompany({
          "model": "stock.move.line",
          "method": "search_read",
          "args": [
            [
              ['move_id', '=', moveId],
              ['product_id', '=', targetItem.productId],
              ['lot_id', '=', false],
            ],
          ],
          "kwargs": {
            "fields": ["id"],
            "limit": 1,
          },
        });

        if (emptyLines.isNotEmpty) {
          final lineId = emptyLines[0]['id'];

          await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "write",
            "args": [
              [lineId],
              {
                'lot_id': lotId,
                "lot_name": barcode,
                'qty_done': 1,
              },
            ],
          });

          return {
            'success': true,
            'message': 'Lot assigned (qty = 1)',
          };
        }
        await OdooSessionManager.callKwWithCompany({
          "model": "stock.move.line",
          "method": "create",
          "args": [
            {
              'picking_id': pickingId,
              'move_id': moveId,
              'product_id': targetItem.productId,
              'lot_id': lotId,
              "lot_name": barcode,
              'qty_done': 1,
              'location_id': locationId,
              'location_dest_id': locationDestId,
            },
          ],
        });

        return {
          'success': true,
          'message': 'New lot added',
        };
      } else {
        final moves = await OdooSessionManager.callKwWithCompany({
          'model': 'stock.move.line',
          "method": "search_read",
          "args": [
            [
              '|',
              ['move_id.raw_material_production_id', '=', pickingId],
              ['move_id.production_id', '=', pickingId],
              ['product_id', '=', targetItem.productId],
            ],
          ],
        });

        final move = moves[0];
        final moveId = move['id'];
        final locationId = move['location_id'][0];
        final locationDestId = move['location_dest_id'][0];

        final existing = await OdooSessionManager.callKwWithCompany({
          "model": "stock.move.line",
          "method": "search_read",
          "args": [
            [
              '|',
              ['move_id.raw_material_production_id', '=', pickingId],
              ['move_id.production_id', '=', pickingId],
              ["product_id", "=", targetItem.productId],
              ['lot_id', '=', false],
            ],
          ],
          "kwargs": {
            "fields": ["id"],
          },
        });

        final lotId = await OdooSessionManager.callKwWithCompany({
          'model': 'stock.lot',
          'method': 'create',
          'args': [
            {
              'name': barcode,
              'product_id': targetItem.productId,
            }
          ],
        });

        await OdooSessionManager.callKwWithCompany({
          "model": "stock.move.line",
          "method": "write",
          "args": [
            [existing[0]["id"]],
            {
              'lot_id': lotId,
              "lot_name": barcode,
              'qty_done': 1,
            },
          ],
        });

        return {
          'success': true,
          'message': 'Added lot id into product',
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message': 'Something went wrong',
      };
    }
  }

  /// Processes a scanned [barcode] for the picking or manufacturing order identified
  /// by [pickingId], applying the appropriate Odoo barcode action.
  ///
  /// Handles locations, products (with and without lot/serial tracking), lots,
  /// serials, and Odoo command barcodes (validate, cancel, print, pack, etc.).
  /// Returns a result map with at minimum [success], [reason], and [message] keys.
  Future<Map<String, dynamic>> scanBarcode({
    required String barcode,
    required int pickingId,
    required int companyId,
    bool isManufacture = false,
  }) async {
    try {
      _isUIBlocked = true;
      notifyListeners();

      if (pickingId == 0) {
        return {
          'success': false,
          'reason': 'invalid_mode',
          'message': 'Barcode scanning only available in picking mode',
        };
      }

      final response = await OdooSessionManager.safeCallRPC(
        "/stock_barcode/get_specific_barcode_data",
        "call",
        {
          "barcode": barcode,
          "model_name": "product.product",
        },
      );

      final locations = response['stock.location'] ?? [];
      final products = response['product.product'] ?? [];
      final pickings = response['stock.picking'] ?? [];
      final lots = response['stock.lot'] ?? [];
      final packages = response['stock.package'] ?? [];
      final uoms = response['uom.uom'] ?? [];

      if (locations.isEmpty &&
          products.isEmpty &&
          pickings.isEmpty &&
          lots.isEmpty &&
          packages.isEmpty) {
        final res = await OdooSessionManager.callKwWithCompany({
          'model': 'stock.location',
          'method': 'search_read',
          'args': [
            [['barcode', '=', barcode]]
          ],
          'kwargs': {'fields': ['id', 'name']}
        });

        if (res.isNotEmpty) {
          final locationId = res[0]['id'];

          final moveLines = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                ['picking_id', '=', pickingId],
              ],
            ],
            "kwargs": {
              "fields": ["id"],
            },
          });

          if (moveLines.isEmpty) {
            return {
              'success': false,
              'reason': 'no_lines',
              'message': 'No products found',
            };
          }

          final lineIds = moveLines.map((e) => e['id'] as int).toList();

          await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "write",
            "args": [
              lineIds,
              {'location_dest_id': locationId},
            ],
          });

          return {
            'success': true,
            'reason': 'location_updated',
            'message': 'Updated ${lineIds.length}  products location',
          };
        }

        if (barcode == "OBTVALI" || barcode == "O-BTN.validate") {
          return {
            'success': true,
            'reason': 'validation',
            'message': 'validation',
          };
        } else if (barcode == "OCDCANC") {
          final result = isManufacture
              ? await _service.cancelPickingManufacture(pickingId: pickingId)
              : await _service.cancelPicking(pickingId: pickingId);

          if (result) {
            return {
              'success': true,
              'reason': 'Cancel',
              'message': 'Cancel the operation',
            };
          } else {
            return {
              'success': false,
              'reason': 'Cancel',
              'message': 'some error  in the cancelling  the operation',
            };
          }
        } else if (barcode == "OBTPRSL") {
          if (isManufacture) {
            return {
              'success': false,
              'reason': 'print',
              'message': 'invalid operation',
            };
          }
          final file = await _service.downloadDeliveryPDF(pickingId);

          if (file == null) {
            return {
              'success': false,
              'reason': 'print',
              'message': 'error occured while downloading',
            };
          }
          await OpenFile.open(file.path);
          return {
            'success': true,
            'reason': 'print',
            'message': 'Downloaded successfully',
          };
        } else if (barcode == "OBTPROP") {
          if (isManufacture) {
            return {
              'success': false,
              'reason': 'print',
              'message': 'invalid operation',
            };
          }
          final file = await _service.downloadPickingPDF(pickingId);
          if (file == null) {
            return {
              'success': false,
              'reason': 'print',
              'message': 'error occured while downloading',
            };
          }
          await OpenFile.open(file.path);
          return {
            'success': true,
            'reason': 'print',
            'message': 'Downloaded successfully',
          };
        } else if (barcode == 'OBTPACK' || barcode == "O-BTN.pack") {
          if (isManufacture) {
            return {
              'success': false,
              'reason': 'Put in Pack',
              'message': 'Invalid operation',
            };
          }

          try {
            await actionPutInPack(_currentPickingId!);
            return {
              'success': true,
              'reason': 'Put in Pack',
              'message': 'Put in pack Successfully',
            };
          } catch (e) {
            rethrow;
          }
        } else if (barcode == 'OCDMENU') {
          return {
            'success': true,
            'reason': 'main_menu',
            'message': 'Navigate to Main menu',
          };
        } else if (barcode == "OBTSCRA") {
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
        } else if (barcode.startsWith('SN')) {
          return handleSerialScan(
            barcode: barcode,
            pickingId: pickingId,
            isManufacture: isManufacture,
          );
        } else if (barcode.startsWith("LOT")) {
          return handleLotScan(
            barcode: barcode,
            pickingId: pickingId,
            isManufacturing: isManufacture,
          );
        }

        return {
          'success': false,
          'reason': 'invalid',
          'message': 'barcode invalide',
        };
      }

      if (isManufacture) {
        if (products.isNotEmpty && lots.isEmpty) {
          final productId = products[0]['id'];
          final tracking = products[0]['tracking'];

          if (tracking == 'lot') {
            final moves = await OdooSessionManager.callKwWithCompany({
              'model': 'stock.move.line',
              "method": "search_read",
              "args": [
                [
                  '|',
                  ['move_id.raw_material_production_id', '=', pickingId],
                  ['move_id.production_id', '=', pickingId],
                  ['product_id', '=', productId],
                ],
              ],
            });

            if (moves.isEmpty) {
              final mo = await OdooSessionManager.callKwWithCompany({
                'model': 'mrp.production',
                'method': 'read',
                'args': [
                  [pickingId],
                ],
                'kwargs': {
                  'fields': ['location_src_id', 'location_dest_id'],
                },
              });

              final locationDestId = mo[0]['location_dest_id'][0];
              final locationSrc = mo[0]['location_src_id'][0];
              final company = await OdooSessionManager.getSelectedCompanyId();
              await OdooSessionManager.callKwWithCompany({
                "model": 'stock.move.line',
                "method": 'create',
                "args": [
                  {
                    "location_id": locationSrc,
                    "production_id": pickingId,
                    "quantity": 1,
                    "product_id": productId,
                    "company_id": company,
                    "location_dest_id": locationDestId,
                  },
                ],
              });
              return {
                'success': true,
                'reason': 'already_fulfilled',
                'message': 'new added',
              };
            }

            final move = moves[0];
            final moveId = move['id'];
            final locationId = move['location_id'][0];
            final locationDestId = move['location_dest_id'][0];

            final existing = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "search_read",
              "args": [
                [
                  '|',
                  ['move_id.raw_material_production_id', '=', pickingId],
                  ['move_id.production_id', '=', pickingId],
                  ['lot_id', '=', false],
                ],
              ],
              "kwargs": {
                "fields": ["id"],
              },
            });

            if (existing.isEmpty) {
              await OdooSessionManager.callKwWithCompany({
                "model": "stock.move.line",
                "method": "create",
                "args": [
                  {
                    'picking_id': pickingId,
                    'move_id': moveId,
                    'product_id': productId,
                    'qty_done': 0,
                    'location_id': locationId,
                    'location_dest_id': locationDestId,
                  },
                ],
              });

              return {
                'success': true,
                'message': 'Product added (waiting for lot/serial)',
              };
            }

            return {
              'success': true,
              'message': 'Already waiting for lot/serial',
            };
          }

          final moves = await OdooSessionManager.callKwWithCompany({
            'model': 'stock.move.line',
            "method": "search_read",
            "args": [
              [
                '|',
                ['move_id.raw_material_production_id', '=', pickingId],
                ['move_id.production_id', '=', pickingId],
                ['product_id', '=', productId],
              ],
            ],
          });
          if (moves.isEmpty) {
            final mo = await OdooSessionManager.callKwWithCompany({
              'model': 'mrp.production',
              'method': 'read',
              'args': [
                [pickingId],
              ],
              'kwargs': {
                'fields': ['location_src_id', 'location_dest_id'],
              },
            });

            final locationDestId = mo[0]['location_dest_id'][0];
            final locationSrc = mo[0]['location_src_id'][0];
            await OdooSessionManager.callKwWithCompany({
              "model": 'stock.move.line',
              "method": 'create',
              "args": [
                {
                  "location_id": locationSrc,
                  "production_id": pickingId,
                  "quantity": 1,
                  "product_id": productId,
                  "company_id": 1,
                  "location_dest_id": locationDestId,
                },
              ],
            });
            return {
              'success': true,
              'reason': 'already_fulfilled',
              'message': 'new added',
            };
          }

          final move = moves[0];
          final moveId = move['id'];
          final locationId = move['location_id'][0];
          final locationDestId = move['location_dest_id'][0];

          final moveLines = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                '|',
                ['move_id.raw_material_production_id', '=', pickingId],
                ['move_id.production_id', '=', pickingId],
                ['product_id', '=', productId],
              ],
            ],
            "kwargs": {
              "fields": ["id", "qty_done"],
            },
          });

          if (moveLines.isNotEmpty) {
            final lineId = moveLines[0]['id'];

            final fresh = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "read",
              "args": [
                [lineId],
                ["qty_done"],
              ],
            });

            final latestQty = fresh[0]['qty_done'] ?? 0;

            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "write",
              "args": [
                [lineId],
                {'qty_done': latestQty + 1},
              ],
            });

            return {'success': true, 'message': 'Quantity updated'};
          } else {
            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "create",
              "args": [
                {
                  'picking_id': pickingId,
                  'move_id': moveId,
                  'product_id': productId,
                  'qty_done': 1,
                  'location_id': locationId,
                  'location_dest_id': locationDestId,
                },
              ],
            });

            return {'success': true, 'message': 'New product added'};
          }
        }
        if (lots.isNotEmpty) {
          final lotId = lots[0]['id'];
          final productId = lots[0]['product_id'];
          final tracking = products[0]['tracking'];
          final lotName = lots[0]['name'];

          final moves = await OdooSessionManager.callKwWithCompany({
            'model': 'stock.move.line',
            "method": "search_read",
            "args": [
              [
                '|',
                ['move_id.raw_material_production_id', '=', pickingId],
                ['move_id.production_id', '=', pickingId],
                ['product_id', '=', productId],
              ],
            ],
          });

          if (moves.isEmpty) {
            return {'success': false, 'message': 'No move found'};
          }

          final move = moves[0];
          final moveId = move['id'];
          final locationId = move['location_id'][0];
          final locationDestId = move['location_dest_id'][0];

          if (tracking == 'serial') {
            final existing = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "search_read",
              "args": [
                [
                  '|',
                  ['move_id.raw_material_production_id', '=', pickingId],
                  ['move_id.production_id', '=', pickingId],
                  ['product_id', '=', productId],
                  ['lot_id', '=', lotId],
                ],
              ],
              "kwargs": {
                "fields": ["id"],
              },
            });

            if (existing.isNotEmpty) {
              return {'success': false, 'message': 'Serial already scanned'};
            }

            final emptyLines = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "search_read",
              "args": [
                [
                  '|',
                  ['move_id.raw_material_production_id', '=', pickingId],
                  ['move_id.production_id', '=', pickingId],
                  ['product_id', '=', productId],
                  ['lot_id', '=', false],
                ],
              ],
              "kwargs": {
                "fields": ["id"],
              },
            });

            if (emptyLines.isNotEmpty) {
              final lineId = emptyLines[0]['id'];

              await OdooSessionManager.callKwWithCompany({
                "model": "stock.move.line",
                "method": "write",
                "args": [
                  [lineId],
                  {'lot_id': lotId, 'lot_name': lotName, 'qty_done': 1},
                ],
              });

              return {'success': true, 'message': 'Serial assigned'};
            }

            final mo = await OdooSessionManager.callKwWithCompany({
              'model': 'mrp.production',
              'method': 'read',
              'args': [
                [pickingId],
              ],
              'kwargs': {
                'fields': ['location_src_id', 'location_dest_id'],
              },
            });

            final locationDestIds = mo[0]['location_dest_id'][0];
            final locationSrc = mo[0]['location_src_id'][0];
            final company = await OdooSessionManager.getSelectedCompanyId();
            await OdooSessionManager.callKwWithCompany({
              "model": 'stock.move.line',
              "method": 'create',
              "args": [
                {
                  "location_id": locationSrc,
                  "production_id": pickingId,
                  "quantity": 1,
                  "product_id": productId,
                  'lot_id': lotId,
                  'lot_name': lotName,
                  "company_id": company,
                  "location_dest_id": locationDestIds,
                },
              ],
            });

            return {'success': true, 'message': 'Serial added'};
          }

          final existing = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                '|',
                ['move_id.raw_material_production_id', '=', pickingId],
                ['move_id.production_id', '=', pickingId],
                ['product_id', '=', productId],
                ['lot_id', '=', lotId],
              ],
            ],
            "kwargs": {
              "fields": ["id"],
            },
          });

          if (existing.isNotEmpty) {
            final lineId = existing[0]['id'];

            final fresh = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "read",
              "args": [
                [lineId],
                ["qty_done"],
              ],
            });
            final qty = fresh[0]['qty_done'] ?? 0;
            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "write",
              "args": [
                [lineId],
                {'qty_done': qty + 1},
              ],
            });
            return {
              'success': true,
              'message': 'Quantity incremented (${qty + 1})',
            };
          }

          final emptyLines = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                '|',
                ['move_id.raw_material_production_id', '=', pickingId],
                ['move_id.production_id', '=', pickingId],
                ['product_id', '=', productId],
                ['lot_id', '=', false],
              ],
            ],
            "kwargs": {
              "fields": ["id"],
            },
          });

          if (emptyLines.isNotEmpty) {
            final lineId = emptyLines[0]['id'];

            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "write",
              "args": [
                [lineId],
                {'lot_id': lotId, 'lot_name': lotName, 'qty_done': 1},
              ],
            });

            return {'success': true, 'message': 'Lot assigned (qty = 1)'};
          }

          final mo = await OdooSessionManager.callKwWithCompany({
            'model': 'mrp.production',
            'method': 'read',
            'args': [
              [pickingId],
            ],
            'kwargs': {
              'fields': ['location_src_id', 'location_dest_id'],
            },
          });

          final locationDestIds = mo[0]['location_dest_id'][0];
          final locationSrc = mo[0]['location_src_id'][0];
          final company = await OdooSessionManager.getSelectedCompanyId();
          await OdooSessionManager.callKwWithCompany({
            "model": 'stock.move.line',
            "method": 'create',
            "args": [
              {
                "location_id": locationSrc,
                "production_id": pickingId,
                "quantity": 1,
                "product_id": productId,
                'lot_id': lotId,
                'lot_name': lotName,
                "company_id": company,
                "location_dest_id": locationDestIds,
              },
            ],
          });

          return {'success': true, 'message': 'New lot added'};
        }

        return {'success': false, 'message': 'This is Manufacturing '};
      } else {
        if (lots.isNotEmpty) {
          final lotId = lots[0]['id'];
          final productId = lots[0]['product_id'];
          final tracking = products[0]['tracking'];
          final lotName = lots[0]['name'];

          final moves = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move",
            "method": "search_read",
            "args": [
              [
                ['picking_id', '=', pickingId],
                ['product_id', '=', productId],
              ],
            ],
          });

          if (moves.isEmpty) {
            return {'success': false, 'message': 'No move found'};
          }

          final move = moves[0];
          final moveId = move['id'];
          final locationId = move['location_id'][0];
          final locationDestId = move['location_dest_id'][0];

          if (tracking == 'serial') {
            return handleSerialScan(barcode: barcode, pickingId: pickingId);
          }

          final existing = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                ['move_id', '=', moveId],
                ['lot_id', '=', lotId],
              ],
            ],
            "kwargs": {
              "fields": ["id", "qty_done"],
            },
          });

          if (existing.isNotEmpty) {
            final lineId = existing[0]['id'];

            final fresh = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "read",
              "args": [
                [lineId],
                ["qty_done"],
              ],
            });

            final qty = fresh[0]['qty_done'] ?? 0;

            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "write",
              "args": [
                [lineId],
                {'qty_done': qty + 1},
              ],
            });

            return {
              'success': true,
              'message': 'Quantity incremented (${qty + 1})',
            };
          }

          final emptyLines = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                ['move_id', '=', moveId],
                ['product_id', '=', productId],
                ['lot_id', '=', false],
              ],
            ],
            "kwargs": {
              "fields": ["id"],
            },
          });

          if (emptyLines.isNotEmpty) {
            final lineId = emptyLines[0]['id'];

            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "write",
              "args": [
                [lineId],
                {'lot_id': lotId, 'lot_name': lotName, 'qty_done': 1},
              ],
            });

            return {'success': true, 'message': 'Lot assigned (qty = 1)'};
          }

          await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "create",
            "args": [
              {
                'picking_id': pickingId,
                'move_id': moveId,
                'product_id': productId,
                'lot_id': lotId,
                'lot_name': lotName,
                'qty_done': 1,
                'location_id': locationId,
                'location_dest_id': locationDestId,
              },
            ],
          });

          return {'success': true, 'message': 'New lot added'};
        }

        if (locations.isNotEmpty) {
          final locationId = locations[0]['id'];

          final moveLines = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                ['picking_id', '=', pickingId],
              ],
            ],
            "kwargs": {
              "fields": ["id"],
            },
          });

          if (moveLines.isEmpty) {
            return {
              'success': false,
              'reason': 'no_lines',
              'message': 'No products found',
            };
          }

          final lineIds = moveLines.map((e) => e['id'] as int).toList();

          await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "write",
            "args": [
              lineIds,
              {'location_dest_id': locationId},
            ],
          });

          return {
            'success': true,
            'reason': 'location_updated',
            'message': 'Updated ${lineIds.length}  products location',
          };
        }

        if (products.isNotEmpty && lots.isEmpty) {
          final productId = products[0]['id'];
          final tracking = products[0]['tracking'];

          if (tracking == 'lot') {
            final moves = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move",
              "method": "search_read",
              "args": [
                [
                  ['picking_id', '=', pickingId],
                  ['product_id', '=', productId],
                ],
              ],
            });

            if (moves.isEmpty) {
              await OdooSessionManager.callKwWithCompany({
                "model": "stock.move.line",
                "method": "create",
                "args": [
                  {
                    'picking_id': pickingId,
                    'product_id': productId,
                    'qty_done': 0,
                  },
                ],
              });

              return {
                'success': true,
                'message': 'Product added (waiting for lot/serial)',
              };
            }

            final move = moves[0];
            final moveId = move['id'];
            final locationId = move['location_id'][0];
            final locationDestId = move['location_dest_id'][0];

            final existing = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "search_read",
              "args": [
                [
                  ['move_id', '=', moveId],
                  ['lot_id', '=', false],
                ],
              ],
              "kwargs": {
                "fields": ["id"],
              },
            });

            if (existing.isEmpty) {
              await OdooSessionManager.callKwWithCompany({
                "model": "stock.move.line",
                "method": "create",
                "args": [
                  {
                    'picking_id': pickingId,
                    'move_id': moveId,
                    'product_id': productId,
                    'qty_done': 0,
                    'location_id': locationId,
                    'location_dest_id': locationDestId,
                  },
                ],
              });

              return {
                'success': true,
                'message': 'Product added (waiting for lot/serial)',
              };
            }

            return {
              'success': true,
              'message': 'Already waiting for lot/serial',
            };
          }

          final moves = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move",
            "method": "search_read",
            "args": [
              [
                ['picking_id', '=', pickingId],
                ['product_id', '=', productId],
              ],
            ],
          });

          if (moves.isEmpty) {
            await OdooSessionManager.callKwWithCompany({
              "model": 'stock.move.line',
              "method": 'create',
              "args": [
                {
                  'picking_id': pickingId,
                  'product_id': productId,
                  'qty_done': 1,
                },
              ],
            });
            return {
              'success': true,
              'reason': 'already_fulfilled',
              'message': 'new added',
            };
          }

          final move = moves[0];
          final moveId = move['id'];
          final locationId = move['location_id'][0];
          final locationDestId = move['location_dest_id'][0];

          final moveLines = await OdooSessionManager.callKwWithCompany({
            "model": "stock.move.line",
            "method": "search_read",
            "args": [
              [
                ['move_id', '=', moveId],
                ['product_id', '=', productId],
                ['picking_id', '=', pickingId],
              ],
            ],
            "kwargs": {
              "fields": ["id", "qty_done"],
            },
          });
          if (moveLines.isNotEmpty) {
            final lineId = moveLines[0]['id'];

            final fresh = await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "read",
              "args": [
                [lineId],
                ["qty_done"],
              ],
            });

            final latestQty = fresh[0]['qty_done'] ?? 0;

            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "write",
              "args": [
                [lineId],
                {'qty_done': latestQty + 1},
              ],
            });

            return {'success': true, 'message': 'Quantity updated'};
          } else {
            await OdooSessionManager.callKwWithCompany({
              "model": "stock.move.line",
              "method": "create",
              "args": [
                {
                  'picking_id': pickingId,
                  'move_id': moveId,
                  'product_id': productId,
                  'qty_done': 1,
                  'location_id': locationId,
                  'location_dest_id': locationDestId,
                },
              ],
            });

            return {'success': true, 'message': 'New product added'};
          }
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
        'message': 'Scan failed: ${cleanedError(e.toString())}',
      };
    } finally {
      _isUIBlocked = false;
      notifyListeners();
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

  /// Adds [barcode] to the RFID batch buffer and resets the debounce timer.
  ///
  /// The buffer is flushed automatically after [_batchTimeMs] of inactivity.
  void addToBuffer(String barcode) {
    _bufferedBarcodes.add(barcode);
    _receivedRFIDs.add(barcode);
    _totalRFIDs.add(barcode);
    notifyListeners();

    _bufferingTimer?.cancel();
    _bufferingTimer = Timer(Duration(milliseconds: _batchTimeMs), () {
      processBufferedBarcodes();
    });
  }

  /// Processes all barcodes currently in the RFID buffer as a single batch.
  Future<void> processBufferedBarcodes() async {
    if (_bufferedBarcodes.isEmpty) return;

    final barcodesToProcess = List<String>.from(_bufferedBarcodes);
    _bufferedBarcodes.clear();
    _bufferingTimer?.cancel();

    blockUI(barcodesToProcess.length);

    for (int i = 0; i < barcodesToProcess.length; i++) {
      try {
        updateBarcodesProcessed();
      } catch (e) {
      }
    }

    clearBarcodesProcessed();
  }

  /// Clears the RFID barcode buffer and cancels the debounce timer.
  void clearBuffer() {
    _bufferedBarcodes.clear();
    _bufferingTimer?.cancel();
    notifyListeners();
  }

  /// Clears the list of received RFID barcodes for the current session.
  void clearRFIDCounts() {
    _receivedRFIDs.clear();
    notifyListeners();
  }

  /// Blocks the UI and registers [count] barcodes as pending processing.
  void blockUI(int count) {
    _isUIBlocked = true;
    _barcodesToProcess += count;
    notifyListeners();
  }

  /// Unblocks the UI after all barcodes have been processed.
  void unblockUI() {
    _isUIBlocked = false;
    notifyListeners();
  }

  /// Increments the processed-barcode counter and clears it when the batch is complete.
  void updateBarcodesProcessed() {
    _barcodesProcessed++;
    notifyListeners();

    if (_barcodesProcessed >= _barcodesToProcess) {
      clearBarcodesProcessed();
    }
  }

  /// Resets the barcode processing counters and unblocks the UI.
  void clearBarcodesProcessed() {
    _barcodesProcessed = 0;
    _barcodesToProcess = 0;
    unblockUI();
  }

  @override
  void dispose() {
    _bufferingTimer?.cancel();
    super.dispose();
  }

  /// Updates the [qty_producing] field for the manufacturing order [moid] and reloads its items.
  Future updateProduction({required int moid, required int quantity}) async {
    try {
      await _service.updateProduction(moid, quantity);
      load(moid);
    } catch (e) {
      rethrow;
    }
  }

  /// Reloads the manufacturing order [moid] after a production quantity change.
  Future AddProduction({
    required int moid,
    required int quantity,
    String? lotName,
  }) async {
    try {
      load(moid);
    } catch (e) {
      rethrow;
    }
  }

  /// Adds a new product line to the manufacturing order via [_service] and reloads.
  Future addProductManufacture({
    required int moveId,
    required int productId,
    required int quantity,
  }) async {
    try {
      final res = await _service.addProduct(
        moveId: moveId,
        productId: productId,
        quantity: quantity,
      );
      load(res);
    } catch (e) {
      rethrow;
    }
  }

  /// Adds a component to the manufacturing order [productionId] and reloads its items.
  Future addComponents({
    required int productionId,
    required int quantity,
    required int productId,
    required int locationId,
    String lotName = "",
  }) async {
    try {
      await _service.addComponentsManufacture(
        productionId: productionId,
        quantity: quantity,
        productId: productId,
        locationId: locationId,
      );

      load(productionId);
    } catch (e) {
      rethrow;
    }
  }
}
