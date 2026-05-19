import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../operations/models/manufacturingItem.dart';

/// Provides all Odoo RPC calls required by inventory counting, picking, and
/// manufacturing workflows.
class CountInventoryService {

  /// Creates a new [mrp.production] record for [productId] and confirms it.
  ///
  /// Returns the ID of the newly created production order.
  Future addProduct({
    required int moveId,
    required int productId,
    required int quantity,
  }) async {
    try {
      final company = await OdooSessionManager.getSelectedCompanyId();

      final res = await OdooSessionManager.callKwWithCompany({
        "model": "mrp.production",
        "method": "create",
        "args": [
          {
            "picking_type_id": moveId,
            "product_id": productId,
            "product_qty": quantity,
            "company_id": company,
          }
        ]
      });
      await OdooSessionManager.callKwWithCompany({
        "model": "mrp.production",
        "method": "action_confirm",
        "args": [[res]]
      });

      return res;
    } catch (e) {
      rethrow;
    }
  }

  /// Updates the [qty_producing] field of the manufacturing order [id].
  Future updateProduction(int id, int quantity) async {
    try {
      await OdooSessionManager.callKwWithCompany({
        "model": "mrp.production",
        "method": "write",
        "args": [
          [id],
          {
            "qty_producing": quantity,
          }
        ]
      });
    } catch (e) {
      rethrow;
    }
  }

  /// Creates a new [stock.move.line] component entry for [productionId].
  Future addComponentsManufacture({
    required int productionId,
    required int quantity,
    required int productId,
    required int locationId,
    String lotName = "",
  }) async {
    try {
      final mo = await OdooSessionManager.callKwWithCompany({
        'model': 'mrp.production',
        'method': 'read',
        'args': [[productionId]],
        'kwargs': {
          'fields': ['location_src_id', 'location_dest_id'],
        },
      });

      final locationDestId = mo[0]['location_dest_id'][0];

      final company = await OdooSessionManager.getSelectedCompanyId();
      await OdooSessionManager.callKwWithCompany({
        "model": "stock.move.line",
        "method": "create",
        "args": [
          {
            "location_id": locationId,
            "production_id": productionId,
            "quantity": quantity,
            "product_id": productId,
            "company_id": company,
            "location_dest_id": locationDestId,
            "lot_name": lotName.isNotEmpty ? lotName : false
          }
        ]
      });
    } catch (e) {
      rethrow;
    }
  }

  /// Triggers the return-picking action on [stock.picking] record [id] and
  /// returns the [active_id] of the newly created return picking.
  Future returnOperation(int id) async {
    try {
      final res = await OdooSessionManager.callKwWithCompany({
        "model": "stock.picking",
        'method': "action_create_return_picking",
        "args": [
          [id]
        ],
        "kwargs": {}
      });

      if (res != null && res is Map) {
        final context = res['context'];
        if (context != null &&
            context is Map &&
            context.containsKey('active_id')) {
          return context['active_id'];
        }
      }
    } catch (e) {
      rethrow;
    }
  }

  /// Returns all [stock.move.line] records linked to the manufacturing order [moId].
  Future<List<Map<String, dynamic>>> fetchItems(int moId) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [
          [
            '|',
            ['move_id.raw_material_production_id', '=', moId],
            ['move_id.production_id', '=', moId],
          ],
        ],
      });

      return (result as List).cast<Map<String, dynamic>>();
    } catch (e) {
      rethrow;
    }
  }

  /// Writes [qty] to [quantity_done] on the [stock.move] record identified by [moveId].
  Future<void> updateQty(int moveId, double qty) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'stock.move',
      'method': 'write',
      'args': [
        [moveId],
        {'quantity_done': qty},
      ],
    });
  }

  /// Creates a new [stock.move.line] with [qty_done] = 1 and the given [serial] number.
  Future<void> createMoveLine({
    required int moveId,
    required int productId,
    required String serial,
  }) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'move_id': moveId,
          'product_id': productId,
          'qty_done': 1,
          'lot_name': serial,
        },
      ],
    });
  }

  /// Calls [button_mark_done] on the [mrp.production] record [moId].
  Future<void> validate(int moId) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'mrp.production',
      'method': 'button_mark_done',
      'args': [
        [moId],
      ],
    });
  }

  /// Returns the server-side default field values for a new [stock.quant] record.
  Future<Map<String, dynamic>> getOnchangeDefaults({
    int? locationId,
    required int companyId,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': 'default_get',
        'args': [
          [
            'inventory_date',
            'location_id',
            'quantity',
            'user_id',
            'product_id',
            'inventory_quantity',
            'lot_id',
            'company_id',
            'tracking',
          ],
        ],
        'kwargs': {},
        'context': {
          if (locationId != null) 'default_location_id': locationId,
          'default_inventory_quantity': 1,
          'inventory_mode': true,
        },
      });

      return result as Map<String, dynamic>;
    } catch (e) {
      rethrow;
    }
  }

  /// Calls [action_validate] on the [stock.quant] identified by [quantId],
  /// equivalent to clicking the Validate button in the Odoo backend.
  Future<dynamic> validateQuant({
    required int quantId,
    required int companyId,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': 'action_validate',
        'args': [
          [quantId],
        ],
        'kwargs': {},
      });

      return result;
    } catch (e) {
      rethrow;
    }
  }

  /// Handles the [stock.track.confirmation] flow by creating a wizard record
  /// and immediately confirming it.
  Future<void> confirmTracking({
    required List<int> quantIds,
    required List<int> productIds,
    required int companyId,
  }) async {
    try {
      final saveResult = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.track.confirmation',
        'method': 'web_save',
        'args': [
          [],
          {
            'product_ids': productIds.map((id) => [4, id]).toList(),
            'quant_ids': quantIds.map((id) => [4, id]).toList(),
          },
        ],
        'kwargs': {
          'specification': {
            'product_ids': {},
            'quant_ids': {},
            'tracking_line_ids': {
              'fields': {'product_display_name': {}, 'tracking': {}},
            },
          },
        },
        'context': {
          'inventory_mode': true,
          'default_quant_ids': quantIds,
          'default_product_ids': productIds,
        },
      });

      int? wizardId;
      if (saveResult is List && saveResult.isNotEmpty) {
        wizardId = saveResult[0]['id'] as int?;
      } else if (saveResult is Map) {
        wizardId = saveResult['id'] as int?;
      }

      if (wizardId != null) {
        await OdooSessionManager.callKwWithCompany({
          'model': 'stock.track.confirmation',
          'method': 'action_confirm',
          'args': [
            [wizardId],
          ],
          'kwargs': {},
          'context': {
            'inventory_mode': true,
            'default_quant_ids': quantIds,
            'default_product_ids': productIds,
          },
        });
      }
    } catch (e) {
      rethrow;
    }
  }

  /// Downloads the picking PDF report for [pickingId] and returns a [File] handle,
  /// or null if the download fails.
  Future<File?> downloadPickingPDF(int pickingId) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final url =
          "${session!.serverUrl}/report/pdf/stock.report_picking/$pickingId";

      final response = await http.get(
        Uri.parse(url),
        headers: {"Cookie": "session_id=${session.sessionId}"},
      );

      if (response.statusCode == 200) {
        final bytes = response.bodyBytes;
        final dir = await getApplicationDocumentsDirectory();
        final filePath = "${dir.path}/picking_${pickingId}_$timestamp.pdf";
        final file = File(filePath);
        await file.writeAsBytes(bytes);
        return file;
      } else {
        return null;
      }
    } catch (e) {
      return null;
    }
  }

  /// Downloads the delivery slip PDF for [pickingId] and returns a [File] handle,
  /// or null if the download fails.
  Future<File?> downloadDeliveryPDF(int pickingId) async {
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      final session = await OdooSessionManager.getCurrentSession();
      final url =
          "${session!.serverUrl}/report/pdf/stock.report_deliveryslip/$pickingId";

      final response = await http.get(
        Uri.parse(url),
        headers: {"Cookie": "session_id=${session.sessionId}"},
      );

      if (response.statusCode == 200) {
        final bytes = response.bodyBytes;
        final dir = await getApplicationDocumentsDirectory();
        final filePath = "${dir.path}/delivery_${pickingId}_$timestamp.pdf";
        final file = File(filePath);
        await file.writeAsBytes(bytes);
        return file;
      } else {
        return null;
      }
    } catch (e) {
      return null;
    }
  }

  /// Cancels the manufacturing order identified by [pickingId].
  Future<bool> cancelPickingManufacture({required int pickingId}) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        "model": "mrp.production",
        "method": "action_cancel",
        "args": [
          [pickingId]
        ],
      });

      if (result) {
        return true;
      }
      return false;
    } catch (e) {
      rethrow;
    }
  }

  /// Cancels the stock picking identified by [pickingId].
  Future<bool> cancelPicking({required int pickingId}) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        "model": "stock.picking",
        "method": "action_cancel",
        'args': [
          [pickingId],
        ],
        'kwargs': {},
      });

      if (result) {
        return true;
      }
      return false;
    } catch (e) {
      rethrow;
    }
  }

  /// Searches for [product.product] records matching [query].
  ///
  /// In picking mode, searches consumable products ([type=consu]); otherwise
  /// searches storable products ([is_storable=True]). Applies a name, internal
  /// reference, and barcode filter when [query] is non-empty.
  Future<List<Map<String, dynamic>>> searchProducts(
    String query, {
    bool isPickingMode = false,
  }) async {
    try {
      final List<dynamic> domain = [];

      final client = await OdooSessionManager.getClient();
      final version = client!.sessionId!.serverVersion;

      if (isPickingMode) {
        final List<dynamic> typeFilter = [
          '&',
          ['type', '=', 'consu'],
          '|',
          ['company_id', '=', false],
          [
            'company_id',
            'parent_of',
            await OdooSessionManager.getCurrentSession().then(
              (s) => s!.companyId,
            ),
          ],
        ];

        if (query.isNotEmpty) {
          final List<dynamic> searchFilter = [
            '|',
            '|',
            ['name', 'ilike', query],
            ['default_code', 'ilike', query],
            ['barcode', 'ilike', query],
          ];
          domain.addAll(['&', ...typeFilter, ...searchFilter]);
        } else {
          domain.addAll(typeFilter);
        }
      } else {
        final List<dynamic> typeFilter = [
          if (!version.contains("17")) ...[
            '&',
            ['is_storable', '=', true],
          ],
          '|',
          ['company_id', '=', false],
          [
            'company_id',
            'parent_of',
            await OdooSessionManager.getCurrentSession().then(
              (s) => s!.companyId,
            ),
          ],
        ];

        if (query.isNotEmpty) {
          final List<dynamic> searchFilter = [
            '|',
            '|',
            ['name', 'ilike', query],
            ['default_code', 'ilike', query],
            ['barcode', 'ilike', query],
          ];
          domain.addAll(['&', ...typeFilter, ...searchFilter]);
        } else {
          domain.addAll(typeFilter);
        }
      }

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'product.product',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': [
            'id',
            'display_name',
            'default_code',
            'barcode',
            'location_id',
          ],
          'limit': 40,
        },
        'context': {
          'inventory_mode': !isPickingMode,
          'default_type': isPickingMode ? 'consu' : 'product',
          'default_is_storable': !isPickingMode,
        },
      });

      return (result as List).cast<Map<String, dynamic>>();
    } catch (e) {
      rethrow;
    }
  }

  /// Returns product details (display name, internal reference, barcode, tracking)
  /// for the given [productId].
  Future<Map<String, dynamic>> getProductOnchangeDetails({
    required int productId,
    required int locationId,
    required int companyId,
    required String inventoryDate,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'product.product',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', productId],
          ],
        ],
        'kwargs': {
          'fields': ['display_name', 'default_code', 'barcode', 'tracking'],
        },
      });

      return (result as List).isNotEmpty ? result[0] : {};
    } catch (e) {
      rethrow;
    }
  }

  /// Searches for a [product.product] by exact [barcode] match and returns its
  /// record map, or null if not found.
  Future<Map<String, dynamic>?> searchProductByBarcode({
    required String barcode,
    required int companyId,
    bool isPickingMode = false,
  }) async {
    try {
      final List<dynamic> domain = [
        '&',
        ['barcode', '=', barcode],
        '|',
        ['company_id', '=', false],
        ['company_id', 'parent_of', companyId],
      ];

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'product.product',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': [
            'id',
            'display_name',
            'default_code',
            'barcode',
            'tracking',
            'type',
          ],
          'limit': 1,
        },
      });

      if (result is List && result.isNotEmpty) {
        return result[0] as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Returns the ID of an existing [stock.quant] for [productId] at [locationId],
  /// or null if none exists.
  Future<int?> findQuantId({
    required int productId,
    required int locationId,
    required int companyId,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': 'search',
        'args': [
          [
            ['product_id', '=', productId],
            ['location_id', '=', locationId],
            ['company_id', '=', companyId],
          ],
        ],
        'kwargs': {'limit': 1},
      });
      if (result is List && result.isNotEmpty) {
        return result[0] as int;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Returns real-time inventory details for [productId] at [locationId] via
  /// the [stock.quant] onchange RPC.
  Future<Map<String, dynamic>> getQuantOnchange({
    required int productId,
    required int locationId,
    required int companyId,
    String? inventoryDate,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': 'onchange',
        'args': [
          false,
          {
            'inventory_date': inventoryDate,
            'location_id': locationId,
            'product_id': productId,
            'company_id': companyId,
            'inventory_quantity': 1.0,
          },
          ['product_id'],
          {
            'inventory_date': {},
            'location_id': {'fields': {}},
            'quantity': {},
            'user_id': {'fields': {}},
            'product_id': {
              'fields': {'display_name': {}},
            },
            'inventory_quantity': {},
            'lot_id': {
              'fields': {'display_name': {}},
            },
            'company_id': {'fields': {}},
            'tracking': {},
          },
        ],
        'kwargs': {},
        'context': {
          'inventory_mode': true,
          'default_location_id': locationId,
          'company_id': companyId,
          'allowed_company_ids': [companyId],
        },
      });

      if (result is Map && result.containsKey('value')) {
        return result['value'] as Map<String, dynamic>;
      }
      return {};
    } catch (e) {
      rethrow;
    }
  }

  /// Returns [stock.move] records for all moves in the picking [pickingId].
  Future<List<Map<String, dynamic>>> fetchPickingMoves({
    required int pickingId,
    required int companyId,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move',
        'method': 'search_read',
        'args': [
          [
            ['picking_id', '=', pickingId],
          ],
        ],
        'kwargs': {
          'fields': [
            'id',
            'product_id',
            'product_uom_qty',
            'quantity',
            'reserved_availability',
            'state',
          ],
        },
      });

      return (result as List).cast<Map<String, dynamic>>();
    } catch (e) {
      rethrow;
    }
  }

  /// Calls [post_barcode_process] on the [stock.move] record to finalise
  /// barcode-driven quantity updates before validation.
  Future<void> postBarcodeProcess({
    required int moveId,
    required Map<String, dynamic> moveData,
    required int companyId,
  }) async {
    try {
      await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move',
        'method': 'post_barcode_process',
        'args': [
          [moveId],
          {moveId.toString(): moveData},
        ],
        'kwargs': {},
      });
    } catch (e) {
      rethrow;
    }
  }

  /// Calls [button_validate] on the picking, then handles any [stock.backorder.confirmation]
  /// wizard that Odoo returns, either skipping or processing the backorder.
  Future<void> validatePicking({
    required int pickingId,
    required int companyId,
    bool skipBackorder = true,
    bool barcodeTrigger = true,
  }) async {
    try {
      final response = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.picking',
        'method': 'button_validate',
        'args': [[pickingId]],
        'kwargs': {
          'context': {
            'skip_sms': true,
            'skip_backorder': true,
            'barcode_trigger': true,
            'active_id': pickingId,
            'active_model': 'stock.picking',
            'active_ids': [pickingId],
          },
        },
      });

      if (response is Map &&
          response['res_model'] == 'stock.backorder.confirmation') {
        final wizardContext = response['context'] ?? {};
        final resId = response['res_id'];
        await OdooSessionManager.callKwWithCompany({
          'model': 'stock.backorder.confirmation',
          'method': skipBackorder ? 'process_cancel_backorder' : 'process',
          'args': resId != null ? [[resId]] : [],
          'kwargs': {
            'context': wizardContext,
          },
        });
      }
    } catch (e) {
      rethrow;
    }
  }

  /// Returns a fulfillment summary for the picking, including totals and a percentage.
  Future<Map<String, dynamic>> checkPickingFulfillment({
    required int pickingId,
    required int companyId,
  }) async {
    try {
      final moveLines = await fetchPickingMoveLines(pickingId: pickingId);

      int totalLines = moveLines.length;
      int fulfilledLines = 0;
      double totalDemand = 0;
      double totalScanned = 0;

      for (final line in moveLines) {
        final demand = (line['product_uom_qty'] as num?)?.toDouble() ?? 0.0;
        final scanned = (line['qty_done'] as num?)?.toDouble() ?? 0.0;

        totalDemand += demand;
        totalScanned += scanned;

        if (scanned >= demand) {
          fulfilledLines++;
        }
      }

      return {
        'allFulfilled': fulfilledLines == totalLines && totalLines > 0,
        'fulfilledLines': fulfilledLines,
        'totalLines': totalLines,
        'totalDemand': totalDemand,
        'totalScanned': totalScanned,
        'fulfillmentPercentage': totalDemand > 0
            ? (totalScanned / totalDemand * 100).clamp(0.0, 100.0)
            : 0.0,
      };
    } catch (e) {
      rethrow;
    }
  }

  /// Creates a new [stock.quant] inventory adjustment record in Odoo.
  Future<void> createInventoryAdjustment({
    required int productId,
    required int locationId,
    required double quantity,
    int? lotId,
    int? quantId,
  }) async {
    try {
      await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': 'create',
        'args': [
          {
            'product_id': productId,
            'location_id': locationId,
            'inventory_quantity': quantity,
            'lot_id': lotId ?? false,
          },
        ],
        'kwargs': {},
      });
    } catch (e) {
      rethrow;
    }
  }

  /// Reads the move line, applies [qty], optional lot information, and location,
  /// then re-reads and returns the updated move line record.
  Future<Map<String, dynamic>?> updateMoveLine({
    required int moveLineId,
    required int locationId,
    required double qty,
    String? lotName,
    int? lotId,
  }) async {
    try {
      final moveLine = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'read',
        'args': [
          [moveLineId],
          ['id', 'product_id', 'qty_done', 'lot_id', 'lot_name'],
        ],
      });

      if (moveLine.isEmpty) {
        throw Exception("Move line not found");
      }

      Map<String, dynamic> values = {'location_id': locationId};

      if (lotId != null) {
        values['lot_id'] = lotId;
      } else if (lotName != null && lotName.isNotEmpty) {
        values['lot_name'] = lotName;
      }

      values['qty_done'] = qty;

      await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'write',
        'args': [
          [moveLineId],
          values,
        ],
      });

      final updated = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'read',
        'args': [
          [moveLineId],
          [
            'qty_done',
            'lot_id',
            'lot_name',
            'location_id',
            'location_dest_id',
            "quantity_product_uom",
          ],
        ],
      });

      return updated[0];
    } catch (e) {
      rethrow;
    }
  }

  /// Saves an inventory count using [stock.quant] [web_save], creating or updating
  /// the quant identified by [quantId].
  Future<Map<String, dynamic>> saveInventoryCount({
    required int productId,
    required int locationId,
    required double quantity,
    int? lotId,
    int? quantId,
    required int companyId,
    required String inventoryDate,
    String? lotName,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': 'web_save',
        'args': [
          quantId != null ? [quantId] : [],
          {
            'inventory_date': inventoryDate,
            'location_id': locationId,
            'user_id': await OdooSessionManager.getCurrentSession().then(
              (s) => s!.userId,
            ),
            'product_id': productId,
            'inventory_quantity': quantity,
            'lot_id': lotId ?? false,
          },
        ],
        'kwargs': {
          'specification': {
            'inventory_date': {},
            'location_id': {'fields': {}},
            'inventory_quantity': {},
            'quantity': {},
            'user_id': {'fields': {}},
            'product_id': {
              'fields': {'display_name': {}},
            },
            'product_reference_code': {},
            'product_uom_id': {
              'fields': {'display_name': {}},
            },
            'lot_id': {
              'fields': {'display_name': {}},
            },
            'tracking': {},
            'image_1920': {},
            'company_id': {'fields': {}},
          },
        },
        'context': {'inventory_mode': true, 'default_location_id': locationId},
      });

      if (result is List && result.isNotEmpty) {
        return result[0] as Map<String, dynamic>;
      }
      return result as Map<String, dynamic>;
    } catch (e) {
      rethrow;
    }
  }

  /// Fetches [stock.quant] records that have been set for inventory counting by the
  /// current user on or before today, filtered to [companyId].
  Future<List<Map<String, dynamic>>> fetchInventoryCounts({
    required int companyId,
  }) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final userId = session?.userId ?? 0;
      final today = DateTime.now().toIso8601String().split('T')[0];

      final List<dynamic> domain = [
        ['inventory_date', '<=', today],
        ['inventory_quantity_set', '=', true],
        ['user_id', '=', userId],
        ['company_id', '=', companyId],
      ];

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': [
            'id',
            'display_name',
            'product_id',
            'location_id',
            'inventory_quantity',
            'inventory_date',
            'user_id',
            'lot_id',
            'tracking',
            'quantity',
            'image_1920',
          ],
        },
        'context': {
          'inventory_mode': true,
        },
      });

      return List<Map<String, dynamic>>.from(result as List);
    } catch (e) {
      rethrow;
    }
  }

  /// Returns all [stock.move.line] records for the pickings whose IDs are in [pickingId].
  ///
  /// Fetches the full field list from [fields_get] and removes the
  /// [electronic_product_code] field which is not always present.
  Future<List<Map<String, dynamic>>> fetchPickingMoveLinesBatch({
    required List<int> pickingId,
  }) async {
    try {
      final List<dynamic> domain = [
        ['picking_id', "in", pickingId],
      ];
      final fields = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'fields_get',
        'args': [],
      });

      List<String> allFields = fields.keys.toList();
      allFields.remove('electronic_product_code');

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [],
        'kwargs': {
          "domain": domain,
        },
      });

      return (result as List).cast<Map<String, dynamic>>();
    } catch (e) {
      rethrow;
    }
  }

  /// Returns all [stock.move.line] records for a single picking [pickingId].
  ///
  /// Fetches the full field list dynamically, excluding [electronic_product_code].
  Future<List<Map<String, dynamic>>> fetchPickingMoveLines({
    required int pickingId,
  }) async {
    try {
      final List<dynamic> domain = [
        ['picking_id', '=', pickingId],
      ];
      final fields = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'fields_get',
        'args': [],
      });
      List<String> allFields = fields.keys.toList();
      allFields.remove('electronic_product_code');

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {'fields': allFields},
      });

      return (result as List).cast<Map<String, dynamic>>();
    } catch (e) {
      rethrow;
    }
  }

  /// Returns the header details for the picking [pickingId], including location IDs,
  /// picking type, state, and assigned user.
  Future<Map<String, dynamic>> fetchPickingDetails({
    required int pickingId,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.picking',
        'method': 'read',
        'args': [
          [pickingId],
        ],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'location_id',
            'location_dest_id',
            'picking_type_id',
            'picking_type_code',
            'state',
            'user_id',
          ],
        },
      });
      if (result is List && result.isNotEmpty) {
        return result[0] as Map<String, dynamic>;
      }
      return {};
    } catch (e) {
      rethrow;
    }
  }

  /// Writes the current user's ID to [user_id] on the picking and returns
  /// true if the write succeeded.
  Future<bool> assignUserToPicking({
    required int pickingId,
    required int companyId,
  }) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final userId = session?.userId ?? 2;

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.picking',
        'method': 'write',
        'args': [
          [pickingId],
          {'user_id': userId},
        ],
        'kwargs': {},
      });

      return result == true;
    } catch (e) {
      rethrow;
    }
  }

  /// Writes [quantity] to [qty_done] on the move line [moveLineId] and returns a
  /// success indicator map.
  Future<Map<String, dynamic>> updateMoveLineQuantity({
    required int moveLineId,
    required double quantity,
    required int companyId,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'write',
        'args': [
          [moveLineId],
          {'qty_done': quantity},
        ],
        'kwargs': {},
      });

      return {'success': result == true};
    } catch (e) {
      rethrow;
    }
  }

  /// Triggers the [action_put_in_pack] method on [stock.picking] for [moveLineId]
  /// and returns the server response.
  Future actionPutInPack({required int moveLineId}) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': "stock.picking",
        'method': 'action_put_in_pack',
        'args': [
          [moveLineId],
        ],
      });

      return result;
    } catch (e) {
      rethrow;
    }
  }

  /// Returns true if the current user belongs to the [stock.group_tracking_lot] group,
  /// which enables the Put in Pack feature.
  Future<bool> isPackingEnabled() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final uid = session!.userId;
      final result = await OdooSessionManager.callKwWithCompany({
        "model": "res.users",
        "method": "has_group",
        "args": [
          [uid],
          "stock.group_tracking_lot",
        ],
      });
      return result;
    } catch (e) {
      return false;
    }
  }

  /// Creates a new [stock.move.line] for the given picking and returns a map
  /// containing the new record's [id].
  Future<Map<String, dynamic>> createMoveLineForPicking({
    required int pickingId,
    required int productId,
    required int locationId,
    required int locationDestId,
    required double qtyDone,
    required int companyId,
  }) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.move.line',
        'method': 'create',
        'args': [
          {
            'company_id': companyId,
            'picking_id': pickingId,
            'product_id': productId,
            'qty_done': qtyDone,
            'location_id': locationId,
            'location_dest_id': locationDestId,
          },
        ],
        'kwargs': {},
      });

      return {'id': result};
    } catch (e) {
      rethrow;
    }
  }
}
