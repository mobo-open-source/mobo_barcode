import '../model/validation_choice.dart';
import '../../../core/network/device_user_agent.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import '../../../core/exceptions/app_exceptions.dart';
import '../../../core/odoo/odoo_compat.dart';
import '../../../core/utils/base64_utils.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/manufacturing_scope.dart';
import '../../../core/services/odoo_access.dart';
import 'return_errors.dart';

/// Provides all Odoo RPC calls required by inventory counting, picking, and
/// manufacturing workflows.
class CountInventoryService {
  /// Sends the RPC calls of the Odoo 20 return flow ([returnOnPicking]);
  /// replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// [_returnOnPicking], reachable from tests.
  @visibleForTesting
  Future<int> returnOnPicking(int id) => _returnOnPicking(id);


  /// Creates a new [mrp.production] record for [productId] and confirms it.
  ///
  /// Returns the ID of the newly created production order.
  Future addProduct({
    required int moveId,
    required int productId,
    required double quantity,
  }) async {
    try {
      // `mrp.production.company_id` defaults to whatever company the app's
      // switcher currently has selected (`self.env.company`), not the
      // operation type's own company — `picking_type_id` is `check_company`,
      // so a mismatch fails immediately on create. [moveId] here is a
      // `stock.picking.type` id, so read its real company instead.
      final pickingTypeRows = await callKw({
        'model': 'stock.picking.type',
        'method': 'read',
        'args': [
          [moveId],
          ['company_id'],
        ],
        'kwargs': {},
      });
      final pickingTypeCompanyId = (pickingTypeRows is List &&
              pickingTypeRows.isNotEmpty &&
              (pickingTypeRows.first as Map)['company_id'] is List)
          ? ((pickingTypeRows.first as Map)['company_id'] as List).first as int
          : null;
      final company =
          pickingTypeCompanyId ?? await OdooSessionManager.getSelectedCompanyId();

      final res = await callKw({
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
      try {
        await callKw({
          "model": "mrp.production",
          "method": "action_confirm",
          "args": [[res]]
        });
      } catch (_) {
        // The order exists by now, so it is handed back as the draft it is:
        // reporting a failure would have the operator create it a second time.
      }

      return res;
    } catch (e) {
      rethrow;
    }
  }

  /// Updates the [qty_producing] field of the manufacturing order [id].
  Future updateProduction(int id, double quantity) async {
    try {
      await callKw({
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

  /// Sets the produced quantity of manufacturing order [moId] to [quantity] the
  /// way Odoo's own barcode form does: writes `qty_producing`, then carries it
  /// over to the component and by-product moves
  /// ([propagateProducingQuantity]) — a plain write alone leaves the moves
  /// untouched in every release, and the components then go unconsumed at
  /// validation (cancelled in 17 to 19, over-consumed in 20, refused in 16).
  ///
  /// On a done (or cancelled) order [state] there is nothing to carry over: the
  /// moves are finished, and `mrp.production.write` itself updates the finished
  /// move from the new quantity (16 to 20).
  Future<void> setProducingQuantity({
    required int moId,
    required double quantity,
    required String state,
  }) async {
    await callKw({
      'model': 'mrp.production',
      'method': 'write',
      'args': [
        [moId],
        {'qty_producing': quantity},
      ],
      'kwargs': const {},
    });
    if (state == 'done' || state == 'cancel') return;
    await propagateProducingQuantity(moId);
  }

  /// Carries `qty_producing` of [moId] over to its component and by-product
  /// moves: Odoo's `_set_qty_producing`.
  ///
  /// 17 to 20 expose it as the public `set_qty_producing()`, which the barcode
  /// form calls after saving. Odoo 16 only has the private method behind the
  /// form's onchange, which RPC cannot reach, so [_setQtyProducing16] does the
  /// same move by move.
  Future<void> propagateProducingQuantity(int moId) async {
    final compat = await OdooCompat.current();
    if (compat.hasPublicSetQtyProducing) {
      await callKw({
        'model': 'mrp.production',
        'method': 'set_qty_producing',
        'args': [
          [moId],
        ],
        'kwargs': const {},
      });
      return;
    }
    await _setQtyProducing16(moId);
  }

  /// Odoo 16's `mrp.production._set_qty_producing`, move by move.
  ///
  /// For every component and by-product move still open, the quantity done
  /// becomes `(qty_producing - qty_produced) * unit_factor` — rounded to the
  /// move's unit — after its open lines have been reset to zero. A move is left
  /// alone when it is flagged for manual consumption, or when its product is
  /// tracked and the operation type does not auto-consume lots; a tracked move
  /// that does is capped at what is reserved. Mirrors `mrp/models/
  /// mrp_production.py::_set_qty_producing` and `stock_move.py::
  /// _should_bypass_set_qty_producing` of 16.
  Future<void> _setQtyProducing16(int moId) async {
    final orders = await callKw({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [moId],
        [
          'qty_producing',
          'qty_produced',
          'product_id',
          'move_raw_ids',
          'move_finished_ids',
          'use_auto_consume_components_lots',
        ],
      ],
      'kwargs': const {},
    });
    if (orders is! List || orders.isEmpty) return;
    final order = orders.first as Map;

    int? relationId(dynamic value) =>
        (value is List && value.isNotEmpty && value.first is int)
            ? value.first as int
            : (value is int ? value : null);
    double number(dynamic value) => value is num ? value.toDouble() : 0;
    List<int> ids(dynamic value) => value is List
        ? [
            for (final id in value)
              if (id is int) id,
          ]
        : const [];

    final productId = relationId(order['product_id']);
    final rawIds = ids(order['move_raw_ids']);
    final moveIds = [...rawIds, ...ids(order['move_finished_ids'])];
    if (moveIds.isEmpty) return;

    final producing = number(order['qty_producing']);
    final produced = number(order['qty_produced']);
    final autoConsumeLots = order['use_auto_consume_components_lots'] == true;

    final moves = await callKw({
      'model': 'stock.move',
      'method': 'read',
      'args': [
        moveIds,
        [
          'product_id',
          'state',
          'product_uom',
          'product_uom_qty',
          'unit_factor',
          'has_tracking',
          'manual_consumption',
          'reserved_availability',
        ],
      ],
      'kwargs': const {},
    });
    if (moves is! List) return;

    final uomIds = {
      for (final m in moves.whereType<Map>()) relationId(m['product_uom']),
    }.whereType<int>().toList();
    final roundings = <int, double>{};
    if (uomIds.isNotEmpty) {
      final uoms = await callKw({
        'model': 'uom.uom',
        'method': 'read',
        'args': [
          uomIds,
          ['rounding'],
        ],
        'kwargs': const {},
      });
      if (uoms is List) {
        for (final u in uoms.whereType<Map>()) {
          roundings[u['id'] as int] = number(u['rounding']);
        }
      }
    }

    for (final raw in moves.whereType<Map>()) {
      final moveId = raw['id'] as int;
      // Components, and by-products — not the finished product's own move.
      final isRaw = rawIds.contains(moveId);
      if (!isRaw && relationId(raw['product_id']) == productId) continue;

      final state = raw['state'];
      if (state == 'done' || state == 'cancel') continue;
      final uomId = relationId(raw['product_uom']);
      if (uomId == null || number(raw['product_uom_qty']) == 0) continue;
      final tracking = raw['has_tracking'];
      final tracked = tracking is String && tracking != 'none';
      if ((!autoConsumeLots && tracked) || raw['manual_consumption'] == true) {
        continue;
      }

      final rounding = roundings[uomId] ?? 0.01;
      var newQty = number((producing - produced) * number(raw['unit_factor']));
      newQty = rounding > 0 ? (newQty / rounding).round() * rounding : newQty;
      if (autoConsumeLots && tracked) {
        final reserved = number(raw['reserved_availability']);
        if (reserved <= 0) continue;
        newQty = newQty < reserved ? newQty : reserved;
      }

      final openLines = await callKw({
        'model': 'stock.move.line',
        'method': 'search',
        'args': [
          [
            ['move_id', '=', moveId],
            ['state', 'not in', ['done', 'cancel']],
          ],
        ],
        'kwargs': const {},
      });
      if (openLines is List && openLines.isNotEmpty) {
        await callKw({
          'model': 'stock.move.line',
          'method': 'write',
          'args': [
            openLines,
            {'qty_done': 0},
          ],
          'kwargs': const {},
        });
      }
      await callKw({
        'model': 'stock.move',
        'method': 'write',
        'args': [
          [moveId],
          {'quantity_done': newQty},
        ],
        'kwargs': const {},
      });
    }
  }

  /// Sets the lot or serial being produced on [moId] to [lotId].
  ///
  /// [replace] drops any lot already set, as a scanned lot does for a
  /// lot-tracked order; a serial added to an order for several units (19 and
  /// 20 keep one per unit) is appended instead.
  Future<void> setProducingLot({
    required int moId,
    required int lotId,
    bool replace = true,
  }) async {
    final compat = await OdooCompat.current();
    await callKw({
      'model': 'mrp.production',
      'method': 'write',
      'args': [
        [moId],
        {
          compat.moLotProducingField: compat.moLotProducingIsMany
              ? (replace
                    ? [
                        [
                          6,
                          0,
                          [lotId],
                        ],
                      ]
                    : [
                        [4, lotId],
                      ])
              : lotId,
        },
      ],
      'kwargs': const {},
    });
  }

  /// Asks Odoo to generate the lot or serial number to produce
  /// (`action_generate_serial`, public in 16 to 20 — what the barcode "+" next to
  /// the lot calls, through `set_lot_producing` where that is installed).
  ///
  /// Throws when the answer is a window the app cannot show: from 19, a serial
  /// product ordered in more than one unit comes back with the "assign serial
  /// numbers" wizard.
  Future<void> generateProducingLot(int moId) async {
    final result = await callKw({
      'model': 'mrp.production',
      'method': 'action_generate_serial',
      'args': [
        [moId],
      ],
      'kwargs': const {},
    });
    if (result is Map && result['type'] == 'ir.actions.act_window') {
      throw Exception(
        'This order needs a serial number for each unit. Assign them from '
        'Odoo, or add them here one at a time.',
      );
    }
  }

  /// Creates a return for the done [stock.picking] [id] and returns the ID of
  /// the new return picking.
  ///
  /// Runs Odoo's own `stock.return.picking` wizard (see [_returnWithWizard]),
  /// which every server has. Enterprise `stock_barcode`'s
  /// `action_create_return_picking` is a thin wrapper around the same wizard,
  /// and a server without the module has no such method at all.
  ///
  /// Odoo 16's barcode app has no Return and the UI hides the button there, so
  /// this returns null on 16.
  ///
  /// Works the same on Enterprise and Community: nothing here is
  /// `stock_barcode`'s, only the standard Inventory return, which both editions
  /// have. Every failure is a [ReturnException] or a raw Odoo error, and
  /// [returnErrorMessage] words either for the operator.
  ///
  /// [reason] is the id of a return reason, as the text it was scanned as —
  /// Odoo 20's `OBTRETU:<id>` command. Odoo 20's `sale_stock` records it on the
  /// return, and `_create_return` calls `.isdigit()` on it, so it must stay
  /// text: a number would fail there. Earlier versions have no return reasons
  /// and ignore it.
  Future returnOperation(int id, {String? reason}) async {
    final compat = await OdooCompat.current();

    // The UI hides the Return button on 16, so this should be unreachable.
    if (!compat.hasBarcodeReturnPicking) return null;

    await _ensureDone(id);

    return compat.returnsOnPicking
        ? _returnOnPicking(id, reason: reason)
        : _returnWithWizard(id, compat);
  }

  /// Refuses a transfer that is not Done, as Odoo's barcode app does ("Returns
  /// can only be created for pickings that are done, please validate first").
  ///
  /// The 16-19 wizard would refuse it too, but Odoo 20 has no wizard:
  /// `action_return` would build a return out of a transfer that has not moved
  /// anything. Asked of the server rather than of the screen's copy of the
  /// state, which can be stale, and before anything is created.
  Future<void> _ensureDone(int id) async {
    final rows = await callKw({
      'model': 'stock.picking',
      'method': 'read',
      'args': [
        [id],
        ['state'],
      ],
      'kwargs': const {},
    });
    if (rows is! List || rows.isEmpty || rows.first is! Map) {
      throw const ReturnException(ReturnMessages.notFound);
    }
    if ((rows.first as Map)['state'] != 'done') {
      throw const ReturnException(ReturnMessages.notDone);
    }
  }

  /// Odoo 20 removed the return wizard: the return is made by the picking
  /// itself. This does what `stock_barcode`'s own
  /// `action_create_return_picking` does there — `action_return` creates the
  /// return in draft with nothing to return, `action_return_all` fills in every
  /// quantity still left, then it is confirmed and reserved so its lines exist
  /// — and returns the new picking's id.
  ///
  /// When nothing is left to return the empty draft is deleted again rather
  /// than left behind.
  Future<int> _returnOnPicking(int id, {String? reason}) async {
    final created = await callKw({
      'model': 'stock.picking',
      'method': 'action_return',
      'args': [
        [id],
      ],
      'kwargs': {
        if (reason != null) 'context': {'return_reason_id': reason},
      },
    });
    final newId = created is Map ? created['res_id'] : null;
    if (newId is! int) throw const ReturnException(ReturnMessages.notCreated);

    // The draft exists from here on. Anything that fails before it is
    // confirmed takes it down again rather than leaving an empty draft return
    // behind for every failed attempt.
    try {
      await callKw({
        'model': 'stock.picking',
        'method': 'action_return_all',
        'args': [
          [newId],
        ],
        'kwargs': const {},
      });

      final moves = await callKw({
        'model': 'stock.move',
        'method': 'search_read',
        'args': [
          [
            ['picking_id', '=', newId],
          ],
        ],
        'kwargs': {
          'fields': ['product_uom_qty'],
        },
      });
      final remaining = (moves as List).fold<double>(
        0,
        (sum, move) =>
            sum + ((move as Map)['product_uom_qty'] as num).toDouble(),
      );
      if (remaining <= 0) {
        throw const ReturnException(ReturnMessages.nothingLeft);
      }

      // A move left at zero demand would make `action_confirm` answer with the
      // Zero Demand wizard instead of confirming.
      await callKw({
        'model': 'stock.picking',
        'method': 'action_confirm',
        'args': [
          [newId],
        ],
        'kwargs': {
          'context': {'skip_zero_demand_check': true},
        },
      });
    } catch (_) {
      await _discardDraft(newId);
      rethrow;
    }

    await callKw({
      'model': 'stock.picking',
      'method': 'action_assign',
      'args': [
        [newId],
      ],
      'kwargs': const {},
    });
    return newId;
  }

  /// Deletes the draft return [id]. Best effort: a failed cleanup must not hide
  /// the error that made it necessary.
  Future<void> _discardDraft(int id) async {
    try {
      await callKw({
        'model': 'stock.picking',
        'method': 'unlink',
        'args': [
          [id],
        ],
        'kwargs': const {},
      });
    } catch (_) {
      // Clean-up only: the error that led here is the one to report.
    }
  }

  /// Runs the `stock.return.picking` wizard for [id] with every line at the
  /// quantity still left to return, and returns the new picking's id.
  ///
  /// The wizard's own methods differ by release. 17 starts every line at the
  /// remaining quantity, so `create_returns` is enough; 18 and 19 start every
  /// line at zero and have `action_create_returns_all` to fill them in. Both
  /// answer with an act_window whose `res_id` is the new picking — read in
  /// preference to `context.active_id`, which on 18 and 19 is the picking being
  /// returned.
  ///
  /// When there is nothing left to return, the wizard refuses with its own
  /// message ("Please specify at least one non-zero quantity."), which is
  /// passed on rather than guessed at here: the lines' starting quantities say
  /// nothing about it on 18 and 19.
  Future<int> _returnWithWizard(int id, OdooCompat compat) async {
    final context = {
      'active_model': 'stock.picking',
      'active_id': id,
      'active_ids': [id],
    };

    final created = await callKw({
      'model': 'stock.return.picking',
      'method': 'create',
      'args': [const {}],
      'kwargs': {'context': context},
    });
    final wizardId = created is List ? created.first : created;
    if (wizardId is! int) {
      throw const ReturnException(ReturnMessages.couldNotStart);
    }

    final res = await callKw({
      'model': 'stock.return.picking',
      'method': compat.major >= 18 ? 'action_create_returns_all' : 'create_returns',
      'args': [
        [wizardId],
      ],
      'kwargs': {'context': context},
    });
    final newId = res is Map ? res['res_id'] : null;
    if (newId is! int) throw const ReturnException(ReturnMessages.notCreated);
    return newId;
  }

  /// Reads the move ids Odoo counts as manufacturing order [moId]'s own — see
  /// [ManufacturingScope] for why the order is asked rather than the moves
  /// searched by `raw_material_production_id` — together with its state and
  /// quantities.
  Future<ManufacturingScope> fetchManufacturingScope(int moId) async {
    final compat = await OdooCompat.current();
    final rows = await callKw({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [moId],
        ManufacturingScope.readFields(compat.moLotProducingField),
      ],
      'kwargs': const {},
    });
    if (rows is! List || rows.isEmpty) {
      throw Exception('Manufacturing order $moId not found');
    }
    return ManufacturingScope.fromRead(
      Map<String, dynamic>.from(rows.first as Map),
    );
  }

  /// Returns the [stock.move.line] records of the manufacturing order [moId] —
  /// the lines of its components, by-products and finished product, and no
  /// others (in particular not the lines of scrap moves).
  ///
  /// Pass [scope] when the caller has just read it, to save the second read.
  Future<List<Map<String, dynamic>>> fetchItems(
    int moId, {
    ManufacturingScope? scope,
  }) async {
    try {
      final moveIds = (scope ?? await fetchManufacturingScope(moId)).allMoveIds;
      if (moveIds.isEmpty) return [];

      // Odoo 19's stock_barcode adds a compute-only `electronic_product_code`
      // field to stock.move.line. Reading it (which happens automatically
      // whenever a search_read requests no explicit field list, as this one
      // did) triggers `_compute_electronic_product_code`, which for an
      // untracked product calls `ir.sequence.write()` — an operation
      // restricted to the Administrator role. A regular stock/barcode user
      // then gets an AccessError just from reading move lines. Fetching the
      // field list dynamically and excluding it (a no-op on 16/17/18, where
      // the field doesn't exist) avoids ever triggering that compute —
      // mirrors the same fix already applied to fetchPickingMoveLines below.
      final fields = await callKw({
        'model': 'stock.move.line',
        'method': 'fields_get',
        'args': [],
      });
      final List<String> allFields = fields.keys.toList();
      allFields.remove('electronic_product_code');

      final result = await callKw({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [
          [
            ['move_id', 'in', moveIds],
          ],
        ],
        'kwargs': {'fields': allFields},
      });

      return _withProductFields(
        (result as List).cast<Map<String, dynamic>>(),
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Reads what the finished-product card needs about [productId]: name,
  /// tracking, unit of measure and picture. Null when the product cannot be
  /// read — the card is then simply not drawn.
  Future<Map<String, dynamic>?> fetchProductionProduct(int productId) async {
    try {
      final rows = await callKw({
        'model': 'product.product',
        'method': 'read',
        'args': [
          [productId],
          ['display_name', 'tracking', 'uom_id', 'image_1920', 'barcode'],
        ],
        'kwargs': const {},
      });
      if (rows is! List || rows.isEmpty) return null;
      return Map<String, dynamic>.from(rows.first as Map);
    } catch (_) {
      return null;
    }
  }

  /// Returns the open moves among [moveIds] that have no move line yet.
  ///
  /// A manufacturing order has a move for every component its BoM asks for from
  /// the moment it exists, but move lines only appear once it is confirmed *and*
  /// stock has been reserved — so a draft order, or a confirmed one waiting for
  /// stock, has demand and nothing to list. The Odoo form shows that demand as
  /// the component list; this is what lets the app show the same rows.
  Future<List<Map<String, dynamic>>> fetchManufacturingDemandMoves(
    List<int> moveIds,
  ) async {
    if (moveIds.isEmpty) return [];
    final compat = await OdooCompat.current();
    final result = await callKw({
      'model': 'stock.move',
      'method': 'search_read',
      'args': [
        [
          ['id', 'in', moveIds],
          ['move_line_ids', '=', false],
          ['state', 'not in', ['done', 'cancel']],
        ],
      ],
      'kwargs': {
        'fields': [
          'id',
          'product_id',
          'product_uom_qty',
          compat.moveUomField,
          'location_id',
          'location_dest_id',
          'has_tracking',
        ],
      },
    });
    return (result as List).cast<Map<String, dynamic>>();
  }

  /// Confirms the manufacturing order [moId] (`action_confirm`): its moves are
  /// confirmed and stock is reserved, which is what creates the move lines.
  ///
  /// Odoo's own barcode screen does this for a draft order the first time
  /// anything is saved (`stock_barcode_mrp/controllers/stock_barcode.py`,
  /// `if target_record.state == 'draft': target_record.action_confirm()`, the
  /// same on 17, 18, 19 and 20), and for a new order straight after creating it.
  Future<void> confirmProduction(int moId) async {
    await callKw({
      'model': 'mrp.production',
      'method': 'action_confirm',
      'args': [
        [moId],
      ],
      'kwargs': const {},
    });
  }

  /// Writes [qty] to the processed-quantity field of `stock.move` [moveId].
  ///
  /// The field is `quantity_done` on Odoo 16 and `quantity` from 17 onward.
  /// From 17 the move must also be flagged `picked` — `_action_done` skips
  /// (and cancels) unpicked moves outright and unlinks their unpicked lines,
  /// so a quantity written without it would silently never be consumed at
  /// validation (verified in `stock/models/stock_move.py` on 17, 18 and 19;
  /// `picked` on the move is stored/writable and its inverse flags the
  /// lines).
  Future<void> updateQty(int moveId, double qty) async {
    final compat = await OdooCompat.current();
    await callKw({
      'model': 'stock.move',
      'method': 'write',
      'args': [
        [moveId],
        {
          compat.moveQty: qty,
          if (compat.hasPicked) 'picked': true,
        },
      ],
    });
  }

  /// Creates a new [stock.move.line] with a processed quantity of 1 and the
  /// given [serial] number.
  Future<void> createMoveLine({
    required int moveId,
    required int productId,
    required String serial,
  }) async {
    final compat = await OdooCompat.current();
    await callKw({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'move_id': moveId,
          'product_id': productId,
          compat.moveLineQty: 1,
          if (compat.hasPicked) 'picked': true,
          'lot_name': serial,
        },
      ],
    });
  }

  /// Calls [button_mark_done] on the [mrp.production] record [moId].
  Future<void> validate(int moId) async {
    await callKw({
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
      final result = await callKw({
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
        // Nested inside `kwargs`: a sibling `context` key is silently
        // dropped by Odoo, so none of these defaults ever reached
        // `default_get`.
        'kwargs': {
          'context': {
            'default_location_id': ?locationId,
            'default_inventory_quantity': 1,
            'inventory_mode': true,
          },
        },
      });

      return result as Map<String, dynamic>;
    } catch (e) {
      rethrow;
    }
  }

  /// Applies the inventory count entered on the [stock.quant] identified by
  /// [quantId], equivalent to clicking Apply on the Physical Inventory screen
  /// in the Odoo backend.
  ///
  /// Calls `action_apply_inventory`, which every release has in Community and
  /// which is where Enterprise's `action_validate` ends up — that method, from
  /// `stock_barcode`, only adds the check below, so it is not needed and a
  /// server without the module has no such method at all.
  Future<dynamic> validateQuant({
    required int quantId,
    required int companyId,
  }) async {
    const context = {'inventory_mode': true};

    // Only a quant whose count was actually entered may be applied:
    // `action_apply_inventory` on one without it would set its stock to the
    // blank count, i.e. zero.
    final rows = await callKw({
      'model': 'stock.quant',
      'method': 'read',
      'args': [
        [quantId],
        ['inventory_quantity_set'],
      ],
      'kwargs': {'context': context},
    });
    final isSet = rows is List &&
        rows.isNotEmpty &&
        (rows.first as Map)['inventory_quantity_set'] == true;
    if (!isSet) return true;

    // May answer with a wizard action (a conflict, or a tracked product with
    // no lot), which the caller handles.
    final result = await callKw({
      'model': 'stock.quant',
      'method': 'action_apply_inventory',
      'args': [
        [quantId],
      ],
      'kwargs': {'context': context},
    });
    return result ?? true;
  }

  /// Handles the [stock.track.confirmation] flow by creating a wizard record
  /// and immediately confirming it.
  ///
  /// Odoo 19 removed the wizard entirely, so this is a no-op there. Odoo 16 has
  /// no `web_save`, so the record is created with plain `create`.
  Future<void> confirmTracking({
    required List<int> quantIds,
    required List<int> productIds,
    required int companyId,
  }) async {
    final compat = await OdooCompat.current();
    if (!compat.hasTrackConfirmation) return;

    try {
      final context = {
        'inventory_mode': true,
        'default_quant_ids': quantIds,
        'default_product_ids': productIds,
      };
      final values = {
        'product_ids': productIds.map((id) => [4, id]).toList(),
        'quant_ids': quantIds.map((id) => [4, id]).toList(),
      };

      final saveResult = compat.hasWebSave
          ? await callKw({
              'model': 'stock.track.confirmation',
              'method': 'web_save',
              'args': [[], values],
              'kwargs': {
                'specification': {
                  'product_ids': {},
                  'quant_ids': {},
                  'tracking_line_ids': {
                    'fields': {'product_display_name': {}, 'tracking': {}},
                  },
                },
                // Nested inside `kwargs`: a sibling `context` key is
                // silently dropped by Odoo, so `inventory_mode` and the
                // `default_*` values never reached the wizard.
                'context': context,
              },
            })
          : await callKw({
              'model': 'stock.track.confirmation',
              'method': 'create',
              'args': [values],
              'kwargs': {'context': context},
            });

      int? wizardId;
      if (saveResult is int) {
        // Odoo 16 `create` returns the bare id.
        wizardId = saveResult;
      } else if (saveResult is List && saveResult.isNotEmpty) {
        final first = saveResult.first;
        wizardId = first is Map ? first['id'] as int? : first as int?;
      } else if (saveResult is Map) {
        wizardId = saveResult['id'] as int?;
      }

      if (wizardId != null) {
        await callKw({
          'model': 'stock.track.confirmation',
          'method': 'action_confirm',
          'args': [
            [wizardId],
          ],
          'kwargs': {
            'context': {
              'inventory_mode': true,
              'default_quant_ids': quantIds,
              'default_product_ids': productIds,
            },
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
        headers: {
          "Cookie": "session_id=${session.sessionId}",
          "User-Agent": DeviceUserAgent.value,
          ...OdooSessionManager.skipSessionRotationHeader,
        },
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
        headers: {
          "Cookie": "session_id=${session.sessionId}",
          "User-Agent": DeviceUserAgent.value,
          ...OdooSessionManager.skipSessionRotationHeader,
        },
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
      final result = await callKw({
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

  /// Cancels the batch transfer identified by [batchId].
  Future<bool> cancelPickingBatch({required int batchId}) async {
    try {
      final result = await callKw({
        "model": "stock.picking.batch",
        "method": "action_cancel",
        "args": [
          [batchId]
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
      final result = await callKw({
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
  /// searches storable products — `type='product'` on Odoo 16/17 and
  /// `is_storable=True` from 18 on, see [OdooCompat.storableLeaf]. Applies a
  /// name, internal reference, and barcode filter when [query] is non-empty.
  Future<List<Map<String, dynamic>>> searchProducts(
    String query, {
    bool isPickingMode = false,
  }) async {
    try {
      final List<dynamic> domain = [];
      final compat = await OdooCompat.current();

      if (isPickingMode) {
        // Not a hard-coded `type = 'consu'`: on 16/17 the `stock` module adds
        // a THIRD selection value, `'product'`, for storable items — `'consu'`
        // there means the opposite, a non-tracked consumable. Odoo 18 dropped
        // that third value and reused `'consu'` for storable products too,
        // gated by the separate `is_storable` flag ([OdooCompat.storableLeaf]
        // already encodes both). Filtering on the literal `'consu'` excluded
        // every genuinely stock-tracked product from this search on 16/17 —
        // exactly the ones a picking is built from — while doing nothing to
        // exclude a non-storable item on 18/19, since 'consu' alone doesn't
        // mean storable there either.
        final List<dynamic> typeFilter = [
          '&',
          compat.storableLeaf,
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
          '&',
          compat.storableLeaf,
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

      final result = await callKw({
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
          // Nested inside `kwargs`: a sibling `context` key is silently
          // dropped by Odoo.
          'context': {
            'inventory_mode': !isPickingMode,
            ...compat.storableDefaultsContext,
          },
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
      final result = await callKw({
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

      final result = await callKw({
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
    int? lotId,
    int? packageId,
    int? ownerId,
  }) async {
    try {
      final result = await callKw({
        'model': 'stock.quant',
        'method': 'search',
        'args': [
          [
            ['product_id', '=', productId],
            ['location_id', '=', locationId],
            ['company_id', '=', companyId],
            // A tracked product holds one quant per lot at the same location.
            // Without this leaf the search returns whichever quant comes
            // first, so counting lot B would overwrite lot A's count — or
            // land on the lot-less quant. `false` deliberately selects the
            // lot-less quant when no lot was scanned, rather than any lot's.
            ['lot_id', '=', lotId ?? false],
            // The same goes for the package and the owner: a quant is one
            // product at one place in one lot, in one package, for one owner.
            ['package_id', '=', packageId ?? false],
            ['owner_id', '=', ownerId ?? false],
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
      final compat = await OdooCompat.current();

      // Odoo 17 changed onchange from (values, field_name, field_onchange) with
      // a flat {field: ''} spec to (values, field_names, fields_spec) with this
      // nested shape. Build the nested form, then flatten it for Odoo 16.
      const Map<String, dynamic> nestedSpec = {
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
      };

      final result = await callKw({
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
          compat.usesNestedOnchangeSpec
              ? nestedSpec
              : OdooCompat.flattenOnchangeSpec(nestedSpec),
        ],
        // Nested inside `kwargs`: a sibling `context` key is silently dropped
        // by Odoo, so `onchange` ran without inventory_mode or the location
        // default it is meant to resolve against.
        'kwargs': {
          'context': {
            'inventory_mode': true,
            'default_location_id': locationId,
            'company_id': companyId,
            'allowed_company_ids': [companyId],
          },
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
      final compat = await OdooCompat.current();
      final result = await callKw({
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
            // moveQty and moveReservedQty collapse to the same field on 17+,
            // so de-duplicate before sending.
            ...{compat.moveQty, compat.moveReservedQty},
            'state',
          ],
        },
      });

      return (result as List).cast<Map<String, dynamic>>();
    } catch (e) {
      rethrow;
    }
  }

  /// Calls [button_validate] on the picking, then handles any [stock.backorder.confirmation]
  /// wizard that Odoo returns, either skipping or processing the backorder.
  ///
  /// Leave [skipBackorder] out when the operator has not been asked: if Odoo
  /// finds quantities missing, [BackorderChoiceNeeded] is thrown and nothing is
  /// validated, instead of dropping the remainder unasked.
  Future<void> validatePicking({
    required int pickingId,
    required int companyId,
    bool? skipBackorder,
    bool barcodeTrigger = true,
  }) async {
    try {
      final compat = await OdooCompat.current();
      final baseContext = <String, dynamic>{
        'skip_sms': true,
        'barcode_trigger': barcodeTrigger,
        'active_id': pickingId,
        'active_model': 'stock.picking',
        'active_ids': [pickingId],
        if (compat.hasZeroDemandWizard) 'skip_zero_demand_check': true,
      };

      final response = await callKw({
        'model': 'stock.picking',
        'method': 'button_validate',
        'args': [
          [pickingId],
        ],
        'kwargs': {'context': baseContext},
      });

      await _resolveValidationWizard(
        response,
        validated: (model: 'stock.picking', id: pickingId),
        baseContext: baseContext,
        skipBackorder: skipBackorder,
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Calls [action_done] on the batch, then handles any wizard it raises —
  /// same resolution as [validatePicking], since `action_done` internally
  /// calls `button_validate` on the batch's own pickings and can raise the
  /// same [stock.backorder.confirmation] / [stock.immediate.transfer] wizards,
  /// only now possibly covering several pickings at once.
  Future<void> validateBatch({
    required int batchId,
    required int companyId,
    bool? skipBackorder,
    bool barcodeTrigger = true,
  }) async {
    try {
      final compat = await OdooCompat.current();
      final baseContext = <String, dynamic>{
        'skip_sms': true,
        'barcode_trigger': barcodeTrigger,
        'active_id': batchId,
        'active_model': 'stock.picking.batch',
        'active_ids': [batchId],
        if (compat.hasZeroDemandWizard) 'skip_zero_demand_check': true,
      };

      final response = await callKw({
        'model': 'stock.picking.batch',
        'method': 'action_done',
        'args': [
          [batchId],
        ],
        'kwargs': {'context': baseContext},
      });

      await _resolveValidationWizard(
        response,
        validated: (model: 'stock.picking.batch', id: batchId),
        baseContext: baseContext,
        skipBackorder: skipBackorder,
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Walks the wizard chain a `button_validate`/`action_done` response can
  /// raise, answering each step until validation actually completes.
  ///
  /// Resolving one wizard can surface another — on Odoo 16 the
  /// immediate-transfer wizard re-validates and may then ask about a
  /// backorder — so the chain is followed rather than handling one step.
  ///
  /// An action this method has no answer for is either something Odoo shows
  /// after validating (the reception report) or a question that stopped it (an
  /// expired lot, for example). Only the state of the [validated] record tells
  /// the two apart, so it is read before the validation counts as done.
  Future<void> _resolveValidationWizard(
    dynamic response, {
    required ({String model, int id}) validated,
    required Map<String, dynamic> baseContext,
    required bool? skipBackorder,
  }) async {
    for (var step = 0; step < 3; step++) {
      if (response is! Map) break;
      final model = response['res_model'];
      if (model is! String) break;

      // The action's context carries button_validate_picking_ids — the
      // pickings the wizard actually needs an answer for. That is not
      // necessarily just the id validation was called with: a batch names
      // several, and even for a single picking it is the authoritative set.
      final wizardContext = <String, dynamic>{
        ...baseContext,
        ...?(response['context'] as Map?)?.cast<String, dynamic>(),
      };
      // `default_picking_ids` is what Odoo 20's Zero Demand wizard carries —
      // it is raised before `button_validate` has set its own list.
      final pickingIds =
          (wizardContext['button_validate_picking_ids'] as List?)
                  ?.cast<int>() ??
              (wizardContext['default_picking_ids'] as List?)?.cast<int>() ??
              const <int>[];
      if (pickingIds.isEmpty) break;

      if (skipBackorder == null &&
          (model == 'stock.backorder.confirmation' ||
              model == 'stock.immediate.transfer')) {
        throw const BackorderChoiceNeeded();
      }

      if (model == 'stock.backorder.confirmation') {
        response = await _processBackorderWizard(
          pickingIds: pickingIds,
          context: wizardContext,
          createBackorder: skipBackorder == false,
        );
      } else if (model == 'stock.immediate.transfer') {
        // Odoo 16 only; removed in 17. Raised when nothing has been picked
        // at all. Answering "yes" completes the whole picking using the
        // reserved quantities and skips the backorder question entirely
        // (there is nothing left undone once every move is set to its
        // reservation) — which is what "Validate Anyway" asked for, but is
        // not what "Create Backorder" meant. There is no server-side
        // operation that "backorders" a transfer nothing was done on, so
        // that choice has to decline the wizard instead, and the caller
        // must not be told validation succeeded when it didn't.
        response = await _processImmediateTransferWizard(
          pickingIds: pickingIds,
          context: wizardContext,
          proceedImmediately: skipBackorder != false,
        );
        if (skipBackorder == false) {
          // Declined: the wizard leaves the picking(s) exactly as they were
          // and returns `true`, which the loop would otherwise mistake for
          // "nothing more to do, validation succeeded".
          throw Exception(
            'Nothing has been scanned for this transfer yet. Scan at '
            'least one item, or choose "Validate Anyway" to complete it '
            'using the reserved quantities.',
          );
        }
      } else if (model == 'stock.zero.demand.confirmation') {
        // Odoo 20 only, and normally avoided by `skip_zero_demand_check`.
        // Answering "confirm anyway" re-runs the validation, which may then
        // ask about a backorder.
        response = await _processZeroDemandWizard(
          pickingIds: pickingIds,
          context: wizardContext,
        );
      } else {
        break;
      }
    }

    if (response is Map && response['res_model'] is String) {
      await _ensureValidated(validated.model, validated.id);
    }
  }

  /// Throws unless record [id] of [model] has reached the `done` state.
  Future<void> _ensureValidated(String model, int id) async {
    final rows = await callKw({
      'model': model,
      'method': 'read',
      'args': [
        [id],
        ['state'],
      ],
      'kwargs': {},
    });
    // A record that can no longer be read says nothing about the validation.
    if (rows is! List || rows.isEmpty) return;
    if ((rows.first as Map)['state'] == 'done') return;
    throw ValidationException(
      'Odoo asks for a confirmation this app cannot give, so nothing was '
      'validated. Validate this transfer in Odoo.',
    );
  }

  /// Answers Odoo 20's `stock.zero.demand.confirmation` wizard by confirming
  /// the pickings as they are. `process` re-runs `button_validate` when the
  /// wizard was raised from it (`to_validate` in the context), and returns that
  /// call's answer.
  Future<dynamic> _processZeroDemandWizard({
    required List<int> pickingIds,
    required Map<String, dynamic> context,
  }) async {
    final created = await callKw({
      'model': 'stock.zero.demand.confirmation',
      'method': 'create',
      'args': [
        {
          'picking_ids': [
            [6, 0, pickingIds],
          ],
        },
      ],
      'kwargs': {'context': context},
    });
    final wizardId = created is List ? created.first : created;

    return callKw({
      'model': 'stock.zero.demand.confirmation',
      'method': 'process',
      'args': [
        [wizardId],
      ],
      'kwargs': {'context': context},
    });
  }

  /// Answers the backorder wizard for [pickingIds].
  ///
  /// The wizard record is created explicitly rather than relying on
  /// `default_get`, so the to_backorder flag is set deliberately instead of
  /// depending on the default. `process` covers both answers: a line with
  /// to_backorder false routes the picking through
  /// `picking_ids_not_to_backorder`, which is what "validate anyway" means.
  /// One line is created per id — a batch validate can name several pickings
  /// at once, and the wizard requires a decision for every one of them.
  Future<dynamic> _processBackorderWizard({
    required List<int> pickingIds,
    required Map<String, dynamic> context,
    required bool createBackorder,
  }) async {
    final wizardId = await callKw({
      'model': 'stock.backorder.confirmation',
      'method': 'create',
      'args': [
        {
          'pick_ids': [
            [6, 0, pickingIds],
          ],
          'backorder_confirmation_line_ids': [
            for (final pickingId in pickingIds)
              [
                0,
                0,
                {'to_backorder': createBackorder, 'picking_id': pickingId},
              ],
          ],
        },
      ],
      // The context belongs inside `kwargs` — `/web/dataset/call_kw` only
      // accepts (model, method, args, kwargs), and Odoo's `route_wrapper`
      // silently drops any other top-level key (logging "call_kw called
      // ignoring args {'context'}" server-side and nothing the client can
      // see). `callKwWithCompany` reads `kwargs['context']` too, so a
      // top-level key never reached the server at all.
      'kwargs': {'context': context},
    });

    final resolvedId = wizardId is List ? wizardId.first as int : wizardId as int;

    return await callKw({
      'model': 'stock.backorder.confirmation',
      'method': 'process',
      'args': [
        [resolvedId],
      ],
      // Critical: `process()` reads `button_validate_picking_ids` straight
      // off the context and, when it is missing, returns True having
      // validated nothing at all — identical on Odoo 16/17/18/19. Losing the
      // context here is what made a batch validate report success while
      // leaving every picking untouched.
      'kwargs': {'context': context},
    });
  }

  /// Answers Odoo 16's immediate-transfer wizard for [pickingIds].
  ///
  /// [proceedImmediately] true sets every move's done quantity to what was
  /// reserved and re-runs validation ("Validate Anyway"); false declines,
  /// which leaves the picking(s) untouched and returns `true` with nothing
  /// further to do — the caller is responsible for not reporting that as a
  /// successful validation. One line per id, same reasoning as
  /// [_processBackorderWizard].
  Future<dynamic> _processImmediateTransferWizard({
    required List<int> pickingIds,
    required Map<String, dynamic> context,
    required bool proceedImmediately,
  }) async {
    final wizardId = await callKw({
      'model': 'stock.immediate.transfer',
      'method': 'create',
      'args': [
        {
          'pick_ids': [
            [6, 0, pickingIds],
          ],
          'immediate_transfer_line_ids': [
            for (final pickingId in pickingIds)
              [
                0,
                0,
                {'to_immediate': proceedImmediately, 'picking_id': pickingId},
              ],
          ],
        },
      ],
      // Inside `kwargs` for the same reason as the backorder wizard above:
      // a top-level `context` key is silently discarded by Odoo.
      'kwargs': {'context': context},
    });

    final resolvedId = wizardId is List ? wizardId.first as int : wizardId as int;

    return await callKw({
      'model': 'stock.immediate.transfer',
      'method': 'process',
      'args': [
        [resolvedId],
      ],
      // Same as the backorder wizard: `process()` reads
      // `button_validate_picking_ids` from the context and does nothing
      // without it.
      'kwargs': {'context': context},
    });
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

      final compat = await OdooCompat.current();
      for (final line in moveLines) {
        final demand = (line['product_uom_qty'] as num?)?.toDouble() ?? 0.0;
        final scanned = (line[compat.moveLineQty] as num?)?.toDouble() ?? 0.0;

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
      await callKw({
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
      final compat = await OdooCompat.current();
      final moveLine = await callKw({
        'model': 'stock.move.line',
        'method': 'read',
        'args': [
          [moveLineId],
          ['id', 'product_id', compat.moveLineQty, 'lot_id', 'lot_name'],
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

      values[compat.moveLineQty] = qty;
      if (compat.hasPicked) values['picked'] = true;

      await callKw({
        'model': 'stock.move.line',
        'method': 'write',
        'args': [
          [moveLineId],
          values,
        ],
      });

      final updated = await callKw({
        'model': 'stock.move.line',
        'method': 'read',
        'args': [
          [moveLineId],
          [
            compat.moveLineQty,
            'lot_id',
            'lot_name',
            'location_id',
            'location_dest_id',
            // quantity_product_uom only exists from Odoo 17 on.
            if (compat.moveLineQtyProductUom != null)
              compat.moveLineQtyProductUom!,
          ],
        ],
      });

      return updated[0];
    } catch (e) {
      rethrow;
    }
  }

  /// The move-line values for the fields a form changed — where this release names
  /// them, and what clearing one means (`false`). The one place that is decided,
  /// for [updateMoveLineFields] and for a numbering of serial numbers.
  ///
  /// A place cannot be cleared; the container package is Odoo 19's.
  static Map<String, dynamic> lineFieldValues(
    OdooCompat compat, {
    LineChange<int>? source,
    LineChange<int>? destination,
    LineChange<int>? package,
    LineChange<int>? resultPackage,
    LineChange<int>? outermostPackage,
    LineChange<int>? owner,
    LineChange<int>? unit,
  }) => {
    if (source?.value != null) 'location_id': source!.value,
    if (destination?.value != null) 'location_dest_id': destination!.value,
    if (package != null) 'package_id': package.value ?? false,
    if (resultPackage != null) 'result_package_id': resultPackage.value ?? false,
    if (outermostPackage != null && compat.hasOutermostPackage)
      'outermost_result_package_id': outermostPackage.value ?? false,
    if (owner != null) 'owner_id': owner.value ?? false,
    if (unit?.value != null) compat.lineUomField: unit!.value,
  };

  /// Writes the fields of a transfer's move line the line form changed. Anything
  /// left null is left alone; a [LineChange] with no value clears the field.
  ///
  /// [quantity] goes to this release's quantity field and marks the line picked
  /// (17 and later), as the barcode client does. A lot chosen ([lot]) wins over a
  /// lot name ([lotName]); the container package is Odoo 19's.
  Future<void> updateMoveLineFields({
    required int moveLineId,
    double? quantity,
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
    final compat = await OdooCompat.current();
    final values = <String, dynamic>{
      compat.moveLineQty: ?quantity,
      if (quantity != null && compat.hasPicked) 'picked': true,
      ...lineFieldValues(
        compat,
        source: source,
        destination: destination,
        package: package,
        resultPackage: resultPackage,
        outermostPackage: outermostPackage,
        owner: owner,
        unit: unit,
      ),
      if (lot != null) 'lot_id': lot.value ?? false,
      if (lotName != null && lot?.value == null) 'lot_name': lotName.value ?? false,
    };
    if (values.isEmpty) return;

    await callKw({
      'model': 'stock.move.line',
      'method': 'write',
      'args': [
        [moveLineId],
        values,
      ],
      'kwargs': const {},
    });
  }

  /// Saves an inventory count, creating or updating the quant identified by
  /// [quantId] and returning the saved record.
  ///
  /// Odoo 17+ does this in one `web_save` round trip. Odoo 16 has no
  /// `web_save`, so the record is created or written and then read back — the
  /// returned map has the same keys either way, with many2one values as
  /// `[id, name]` pairs instead of nested maps. [InventoryItem.fromOdoo]
  /// accepts both shapes.
  Future<Map<String, dynamic>> saveInventoryCount({
    required int productId,
    required int locationId,
    required double quantity,
    int? lotId,
    int? quantId,
    required int companyId,
    required String inventoryDate,
    int? packageId,
    int? ownerId,
  }) async {
    try {
      final compat = await OdooCompat.current();
      final userId = await OdooSessionManager.getCurrentSession().then(
        (s) => s!.userId,
      );

      // `product_id`, `location_id` and `lot_id` identify *which* quant this
      // is — they are exactly what `_get_forbidden_fields_write` refuses to
      // touch on an existing one ("Quant's editing is restricted, you can't
      // do this operation"), verified byte-identical in `stock_quant.py` on
      // 16 through 19. They belong only on `create`; updating an existing
      // quant (`quantId != null`) must send `inventory_quantity` (plus the
      // bookkeeping fields Odoo's own client also writes) and nothing that
      // could be mistaken for moving the count to a different quant.
      final values = quantId != null
          ? {
              'inventory_date': inventoryDate,
              'user_id': userId,
              'inventory_quantity': quantity,
            }
          : {
              'inventory_date': inventoryDate,
              'location_id': locationId,
              'user_id': userId,
              'product_id': productId,
              'inventory_quantity': quantity,
              'lot_id': lotId ?? false,
              // Which package and whose stock identify the quant too; like the
              // lot, they belong on `create` only.
              'package_id': ?packageId,
              'owner_id': ?ownerId,
            };
      final context = {
        'inventory_mode': true,
        'default_location_id': locationId,
      };

      // product_reference_code and image_1920 come from the enterprise
      // stock_barcode module, which only adds them to stock.quant on 17+.
      final specification = <String, dynamic>{
        'inventory_date': {},
        'location_id': {'fields': {}},
        'inventory_quantity': {},
        'quantity': {},
        'user_id': {'fields': {}},
        'product_id': {
          'fields': {'display_name': {}},
        },
        // `product_uom_id` before Odoo 20, `uom_id` from it.
        compat.lineUomField: {
          'fields': {'display_name': {}},
        },
        'lot_id': {
          'fields': {'display_name': {}},
        },
        'tracking': {},
        'company_id': {'fields': {}},
        if (compat.hasQuantBarcodeFields) ...{
          'product_reference_code': {},
          // Odoo 20's `web_save` sends a binary field as `{size, checksum}`
          // with no data, so there is no point asking for it — the image is
          // read separately below.
          if (compat.major < 20) 'image_1920': {},
        },
      };

      if (compat.hasWebSave) {
        final result = await callKw({
          'model': 'stock.quant',
          'method': 'web_save',
          'args': [
            quantId != null ? [quantId] : [],
            values,
          ],
          // `inventory_mode` has to be inside `kwargs` to reach the server —
          // a sibling `context` key is silently dropped. It is what makes
          // stock.quant treat this as an inventory adjustment (writing as
          // sudo and applying the count); without it Odoo just sets
          // `inventory_quantity` as a plain field and on-hand `quantity`
          // never moves.
          'kwargs': {
            'specification': specification,
            'context': context,
          },
        });

        final saved = (result is List && result.isNotEmpty)
            ? result[0] as Map<String, dynamic>
            : result as Map<String, dynamic>;
        // `web_save` is 17+, so a missing quant field here means no
        // stock_barcode rather than an old release. Odoo 20 never sends the
        // image from `web_save`, with or without the module.
        if (!compat.hasQuantBarcodeFields || compat.major >= 20) {
          await _attachProductFields(
            [saved],
            image: true,
            referenceCode: !compat.hasQuantBarcodeFields,
          );
        }
        return saved;
      }

      // ---- Odoo 16: create/write, then read the same fields back ----
      int savedId;
      if (quantId != null) {
        await callKw({
          'model': 'stock.quant',
          'method': 'write',
          'args': [
            [quantId],
            values,
          ],
          'kwargs': {'context': context},
        });
        savedId = quantId;
      } else {
        final created = await callKw({
          'model': 'stock.quant',
          'method': 'create',
          'args': [values],
          'kwargs': {'context': context},
        });
        savedId = created is List ? created.first as int : created as int;
      }

      final rows = await callKw({
        'model': 'stock.quant',
        'method': 'read',
        'args': [
          [savedId],
          specification.keys.toList(),
        ],
        'kwargs': {'context': context},
      });

      if (rows is List && rows.isNotEmpty) {
        return rows.first as Map<String, dynamic>;
      }
      return <String, dynamic>{'id': savedId};
    } catch (e) {
      rethrow;
    }
  }

  /// Fills the fields Enterprise `stock_barcode` adds to a row as related
  /// fields of its product — `image_1920` and `product_reference_code` on
  /// quants, `product_barcode` and `product_reference_code` on move lines — by
  /// reading them from `product.product` in a single batched call.
  ///
  /// Used wherever the server does not supply them: Odoo 16's `stock.quant`
  /// has no image field, and a Community server has none of these. A product
  /// without a code or barcode is left without the key, not given `false`.
  /// Failures are swallowed — a missing image, code or barcode must not break
  /// the list.
  Future<void> _attachProductFields(
    List<Map<String, dynamic>> rows, {
    bool image = false,
    bool referenceCode = false,
    bool barcode = false,
  }) async {
    if (!image && !referenceCode && !barcode) return;
    try {
      int? productIdOf(Map<String, dynamic> row) {
        final p = row['product_id'];
        if (p is List && p.isNotEmpty && p.first is int) return p.first as int;
        if (p is Map && p['id'] is int) return p['id'] as int;
        return null;
      }

      final productIds = {
        for (final row in rows) productIdOf(row),
      }.whereType<int>().toList();
      if (productIds.isEmpty) return;

      final products = await callKw({
        'model': 'product.product',
        'method': 'read',
        'args': [
          productIds,
          [
            if (image) 'image_1920',
            if (referenceCode) 'code',
            if (barcode) 'barcode',
          ],
        ],
        'kwargs': {},
      });

      final byId = <int, Map>{
        for (final p in (products as List)) (p as Map)['id'] as int: p,
      };

      for (final row in rows) {
        final id = productIdOf(row);
        final product = id == null ? null : byId[id];
        if (product == null) continue;
        final productImage = binaryFieldBase64(product['image_1920']);
        if (image && productImage != null) {
          row['image_1920'] = productImage;
        }
        if (referenceCode && product['code'] is String) {
          row['product_reference_code'] = product['code'];
        }
        if (barcode && product['barcode'] is String) {
          row['product_barcode'] = product['barcode'];
        }
      }
    } catch (_) {
      // leave the rows without the extra fields
    }
  }

  /// Gives move-line [rows] the product fields `stock_barcode` would have put
  /// on them, when it is not installed. `product_reference_code` only exists
  /// on 17 and later, so 16 is not given one.
  Future<List<Map<String, dynamic>>> _withProductFields(
    List<Map<String, dynamic>> rows,
  ) async {
    final compat = await OdooCompat.current();
    if (!compat.hasStockBarcode) {
      await _attachProductFields(
        rows,
        barcode: true,
        referenceCode: compat.major >= 17,
      );
    }
    return rows;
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

      // image_1920 is added to stock.quant by the enterprise stock_barcode
      // module, but only from Odoo 17 on.
      final compat = await OdooCompat.current();
      final result = await callKw({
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
            if (compat.hasQuantBarcodeFields) 'image_1920',
          ],
          // Nested inside `kwargs`: a sibling `context` key is silently
          // dropped by Odoo.
          'context': {
            'inventory_mode': true,
          },
        },
      });

      final rows = List<Map<String, dynamic>>.from(result as List);
      if (!compat.hasQuantBarcodeFields) {
        await _attachProductFields(
          rows,
          image: true,
          referenceCode: compat.major >= 17,
        );
      }
      return rows;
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
      final fields = await callKw({
        'model': 'stock.move.line',
        'method': 'fields_get',
        'args': [],
      });

      List<String> allFields = fields.keys.toList();
      allFields.remove('electronic_product_code');

      final result = await callKw({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [],
        'kwargs': {
          "domain": domain,
          "fields": allFields,
        },
      });

      return _withProductFields(
        (result as List).cast<Map<String, dynamic>>(),
      );
    } catch (e) {
      rethrow;
    }
  }

  /// Returns all [stock.move.line] records for a single picking [pickingId],
  /// or for every picking in the batch transfer [pickingId] identifies when
  /// [isBatch] is true.
  ///
  /// Fetches the full field list dynamically, excluding [electronic_product_code].
  Future<List<Map<String, dynamic>>> fetchPickingMoveLines({
    required int pickingId,
    bool isBatch = false,
  }) async {
    try {
      final List<dynamic> domain = [
        isBatch
            ? ['picking_id.batch_id', '=', pickingId]
            : ['picking_id', '=', pickingId],
      ];
      final fields = await callKw({
        'model': 'stock.move.line',
        'method': 'fields_get',
        'args': [],
      });
      List<String> allFields = fields.keys.toList();
      allFields.remove('electronic_product_code');

      final result = await callKw({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {'fields': allFields},
      });

      return _withProductFields(
        (result as List).cast<Map<String, dynamic>>(),
      );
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
      final result = await callKw({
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

  /// Returns the header details for the batch transfer [batchId]: name,
  /// state, operation type, and assigned user.
  ///
  /// Unlike [fetchPickingDetails], carries no `location_id`/`location_dest_id`
  /// — a batch can group pickings across several locations, so there is no
  /// single source/destination pair to read.
  Future<Map<String, dynamic>> fetchBatchDetails({
    required int batchId,
  }) async {
    try {
      final result = await callKw({
        'model': 'stock.picking.batch',
        'method': 'read',
        'args': [
          [batchId],
        ],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'state',
            'picking_type_code',
            'user_id',
            'picking_ids',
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

      final result = await callKw({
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

  /// Writes [quantity] to the processed-quantity field of move line
  /// [moveLineId] and returns a success indicator map.
  Future<Map<String, dynamic>> updateMoveLineQuantity({
    required int moveLineId,
    required double quantity,
    required int companyId,
  }) async {
    try {
      final compat = await OdooCompat.current();
      final result = await callKw({
        'model': 'stock.move.line',
        'method': 'write',
        'args': [
          [moveLineId],
          {
            compat.moveLineQty: quantity,
            if (compat.hasPicked) 'picked': true,
          },
        ],
        'kwargs': {},
      });

      return {'success': result == true};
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
      return await OdooAccess.hasGroup(uid, 'stock.group_tracking_lot') == true;
    } catch (e) {
      return false;
    }
  }

  /// Returns the open [stock.move] records of the picking [pickingId] — of
  /// every picking in batch [pickingId] when [isBatch] — that have no
  /// [stock.move.line] yet.
  ///
  /// Those are demands Odoo shows as product lines on the transfer but that
  /// the move-line fetches above cannot see: a draft transfer has none at all,
  /// and a confirmed one only gets them once stock is reserved.
  Future<List<Map<String, dynamic>>> fetchMovesWithoutLines({
    required int pickingId,
    bool isBatch = false,
  }) async {
    final compat = await OdooCompat.current();
    final result = await callKw({
      'model': 'stock.move',
      'method': 'search_read',
      'args': [
        [
          isBatch
              ? ['picking_id.batch_id', '=', pickingId]
              : ['picking_id', '=', pickingId],
          ['move_line_ids', '=', false],
          ['state', 'not in', ['done', 'cancel']],
        ],
      ],
      'kwargs': {
        'fields': [
          'id',
          'product_id',
          'product_uom_qty',
          compat.moveUomField,
          'location_id',
          'location_dest_id',
          'picking_id',
          'has_tracking',
        ],
      },
    });
    return (result as List).cast<Map<String, dynamic>>();
  }

  /// Creates the [stock.move.line] for [moveId], processed at [qtyDone], and
  /// returns its id. Locations, product and company come from the move itself,
  /// so the line belongs to exactly that move even when the picking has
  /// several moves of the same product.
  Future<int> createMoveLineForMove({
    required int moveId,
    required double qtyDone,
  }) async {
    final compat = await OdooCompat.current();
    final moves = await callKw({
      'model': 'stock.move',
      'method': 'read',
      'args': [
        [moveId],
        ['product_id', 'picking_id', 'company_id', 'location_id', 'location_dest_id'],
      ],
      'kwargs': const {},
    });
    if (moves is! List || moves.isEmpty) {
      throw Exception('Move $moveId not found');
    }
    final move = moves.first as Map;

    int? relationId(dynamic value) =>
        (value is List && value.isNotEmpty && value.first is int)
            ? value.first as int
            : null;

    final created = await callKw({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'move_id': moveId,
          'picking_id': relationId(move['picking_id']),
          'company_id': relationId(move['company_id']),
          'product_id': relationId(move['product_id']),
          'location_id': relationId(move['location_id']),
          'location_dest_id': relationId(move['location_dest_id']),
          compat.moveLineQty: qtyDone,
          if (compat.hasPicked) 'picked': true,
        },
      ],
      'kwargs': const {},
    });
    final id = created is List ? created.first : created;
    if (id is! int) throw Exception('Could not create the move line');
    return id;
  }

  /// Creates the [stock.move.line] for [moveId] of manufacturing order
  /// [productionId], processed at [qtyDone], and returns its id. The line is
  /// for that exact move, so an order with the same component on two moves
  /// still counts each against its own demand.
  ///
  /// The counterpart of [createMoveLineForMove] for an order: its moves have no
  /// picking, and the order is tied to the line through `production_id`, as the
  /// barcode client does (`default_production_id`).
  Future<int> createManufacturingMoveLine({
    required int moveId,
    required int productionId,
    required double qtyDone,
  }) async {
    final compat = await OdooCompat.current();
    final moves = await callKw({
      'model': 'stock.move',
      'method': 'read',
      'args': [
        [moveId],
        ['product_id', 'company_id', 'location_id', 'location_dest_id'],
      ],
      'kwargs': const {},
    });
    if (moves is! List || moves.isEmpty) {
      throw Exception('Move $moveId not found');
    }
    final move = moves.first as Map;

    int? relationId(dynamic value) =>
        (value is List && value.isNotEmpty && value.first is int)
            ? value.first as int
            : null;

    final created = await callKw({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'move_id': moveId,
          'production_id': productionId,
          'company_id': relationId(move['company_id']),
          'product_id': relationId(move['product_id']),
          'location_id': relationId(move['location_id']),
          'location_dest_id': relationId(move['location_dest_id']),
          compat.moveLineQty: qtyDone,
          if (compat.hasPicked) 'picked': true,
        },
      ],
      'kwargs': const {},
    });
    final id = created is List ? created.first : created;
    if (id is! int) throw Exception('Could not create the move line');
    return id;
  }

  /// Deletes the move line [moveLineId] — the trash button of a line in Odoo's
  /// barcode screen, and the Delete button of its form: `unlink`, which also
  /// releases what was reserved for it (`stock.move.line.unlink`, on every release).
  ///
  /// With [moveId], and [dropEmptyMove], the move the line was made for goes too
  /// when it was only there for this line: no demand and no other line left. That
  /// is what a component or by-product added to an order by hand leaves behind, and
  /// without it the order would list it again as a row with nothing to do. (Only
  /// a draft or cancelled move can be: that is Odoo's own rule.)
  Future<void> deleteMoveLine(
    int moveLineId, {
    int? moveId,
    bool dropEmptyMove = false,
  }) async {
    await callKw({
      'model': 'stock.move.line',
      'method': 'unlink',
      'args': [
        [moveLineId],
      ],
      'kwargs': const {},
    });
    if (!dropEmptyMove || moveId == null) return;

    try {
      final moves = await callKw({
        'model': 'stock.move',
        'method': 'read',
        'args': [
          [moveId],
          ['product_uom_qty', 'move_line_ids', 'state'],
        ],
        'kwargs': const {},
      });
      if (moves is! List || moves.isEmpty) return;
      final move = moves.first as Map;
      final demand = (move['product_uom_qty'] as num?) ?? 0;
      final lines = move['move_line_ids'];
      if (demand != 0 || (lines is List && lines.isNotEmpty)) return;
      // Odoo only deletes a draft or cancelled move; one that is further along is
      // left as it is.
      if (move['state'] != 'draft' && move['state'] != 'cancel') return;
      await callKw({
        'model': 'stock.move',
        'method': 'unlink',
        'args': [
          [moveId],
        ],
        'kwargs': const {},
      });
    } catch (_) {
      // The line is gone, which is what was asked; a move that cannot be removed
      // is left as it is.
    }
  }

  /// Takes the line [quantId] out of the inventory count: the counted quantity is
  /// cleared and the line is no longer "set" (see [OdooCompat.clearCountMethod]).
  /// Nothing is applied to the stock.
  Future<void> clearInventoryCount(int quantId) async {
    final compat = await OdooCompat.current();
    await callKw({
      'model': 'stock.quant',
      'method': compat.clearCountMethod,
      'args': [
        [quantId],
      ],
      'kwargs': {
        'context': {'inventory_mode': true},
      },
    });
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
    int? lotId,
    String? lotName,
    int? packageId,
    int? resultPackageId,
    int? outermostPackageId,
    int? ownerId,
    int? uomId,
  }) async {
    try {
      final compat = await OdooCompat.current();
      final name = lotName?.trim() ?? '';
      final result = await callKw({
        'model': 'stock.move.line',
        'method': 'create',
        'args': [
          {
            'company_id': companyId,
            'picking_id': pickingId,
            'product_id': productId,
            compat.moveLineQty: qtyDone,
            if (compat.hasPicked) 'picked': true,
            'location_id': locationId,
            'location_dest_id': locationDestId,
            // Sent as an id, never as a name: the caller resolves (or
            // creates) the `stock.lot` under the move's own company first, so
            // the line can never end up pointing at a same-named lot from a
            // different company and failing `check_company` at validation.
            'lot_id': ?lotId,
            // A receipt that creates its lots takes the name on the line itself,
            // as Odoo's form does (`lot_name`); the lot is made when it is done.
            if (lotId == null && name.isNotEmpty) 'lot_name': name,
            'package_id': ?packageId,
            'result_package_id': ?resultPackageId,
            // The container package is Odoo 19's (a compute with an inverse).
            if (outermostPackageId != null && compat.hasOutermostPackage)
              'outermost_result_package_id': outermostPackageId,
            'owner_id': ?ownerId,
            compat.lineUomField: ?uomId,
          },
        ],
        'kwargs': {},
      });

      return {'id': result};
    } catch (e) {
      rethrow;
    }
  }

  /// The most serial numbers one assignment makes. Odoo sets no limit, but a
  /// count typed with a digit too many would otherwise make that many lines.
  static const maxSerialNumbersAtOnce = 1000;

  /// Refuses a request for serial numbers that cannot be made, before Odoo is asked.
  void _checkSerialRequest(String first, int count) {
    if (first.isEmpty) {
      throw ValidationException('Enter the first serial number.');
    }
    if (count < 1) {
      throw ValidationException('Enter how many serial numbers to assign.');
    }
    if (count > maxSerialNumbersAtOnce) {
      throw ValidationException(
        'At most $maxSerialNumbersAtOnce serial numbers can be assigned at once.',
      );
    }
  }

  /// [count] serial numbers counted up from [first] — Odoo's own counting — checked
  /// to be free for [productId], with the lots they stand for where the operation
  /// type uses [useExisting] lots (found, and the missing ones made, together).
  ///
  /// Refused, in words, before anything is written: a serial number already on the
  /// transfer [pickingId] or, where lots are only created, already a lot of the
  /// product — which Odoo would refuse only when the transfer is validated.
  Future<({List<String> names, Map<String, int> lotIds})> _numberedSerials({
    required String first,
    required int count,
    required int productId,
    required int? pickingId,
    required int? companyId,
    required bool useExisting,
  }) async {
    // The counting is Odoo's: the last number in the name goes up, zeros kept.
    final generated = await callKw({
      'model': 'stock.lot',
      'method': 'generate_lot_names',
      'args': [first, count],
      'kwargs': const {},
    });
    // Odoo 16 answers the names themselves; 17 and later `{'lot_name': name}`.
    final names = [
      if (generated is List)
        for (final entry in generated)
          if (entry is String && entry.isNotEmpty)
            entry
          else if (entry is Map && '${entry['lot_name'] ?? ''}'.isNotEmpty)
            '${entry['lot_name']}',
    ];
    if (names.length != count) {
      throw ValidationException(
        'Odoo could not number "$first". Try another first serial number.',
      );
    }

    if (pickingId != null) {
      final taken = await callKw({
        'model': 'stock.move.line',
        'method': 'search_read',
        'args': [
          [
            ['picking_id', '=', pickingId],
            ['product_id', '=', productId],
            '|',
            ['lot_name', 'in', names],
            ['lot_id.name', 'in', names],
          ],
        ],
        'kwargs': {
          'fields': ['lot_name', 'lot_id'],
          'limit': 1,
        },
      });
      if (taken is List && taken.isNotEmpty) {
        final row = taken.first as Map;
        final lot = row['lot_id'];
        final name = (row['lot_name'] is String && (row['lot_name'] as String).isNotEmpty)
            ? row['lot_name']
            : (lot is List && lot.length > 1 ? lot[1] : names.first);
        throw ValidationException('Serial number $name is already on this transfer.');
      }
    }

    final lots = await callKw({
      'model': 'stock.lot',
      'method': 'search_read',
      'args': [
        [
          ['product_id', '=', productId],
          if (companyId != null) '|',
          if (companyId != null) ['company_id', '=', companyId],
          if (companyId != null) ['company_id', '=', false],
          ['name', 'in', names],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name'],
      },
    });
    final lotIds = <String, int>{
      if (lots is List)
        for (final lot in lots)
          if (lot is Map && lot['id'] is int) '${lot['name']}': lot['id'] as int,
    };
    if (!useExisting && lotIds.isNotEmpty) {
      throw ValidationException(
        'Serial number ${lotIds.keys.first} already exists for this product.',
      );
    }
    if (useExisting) {
      final missing = [for (final name in names) if (!lotIds.containsKey(name)) name];
      if (missing.isNotEmpty) {
        final created = await callKw({
          'model': 'stock.lot',
          'method': 'create',
          'args': [
            [
              for (final name in missing)
                {
                  'name': name,
                  'product_id': productId,
                  'company_id': ?companyId,
                },
            ],
          ],
          'kwargs': const {},
        });
        final createdIds = created is List ? created : [created];
        for (var i = 0; i < missing.length && i < createdIds.length; i++) {
          if (createdIds[i] is int) lotIds[missing[i]] = createdIds[i] as int;
        }
      }
    }

    return (names: names, lotIds: lotIds);
  }

  /// Odoo's **Assign Serial Numbers** for the move [moveId]: [count] serial
  /// numbers counted up from [firstSerial], one line each with a quantity of one —
  /// `A001`, `A002`, … — in place of typing or scanning every one.
  ///
  /// Odoo's own button does this in a different place on every release (a wizard
  /// on 16 and 17, the move's form from 18), and only 17 and later have a method
  /// to ask for the lines, so it cannot be called the same way everywhere. What
  /// every release shares is `stock.lot.generate_lot_names`, which does the
  /// counting — the last number in the name goes up and keeps its zeros — and
  /// `display_assign_serial`, which says whether the move may have it. Those are
  /// used, and the lines are made here, as the form does for a single one.
  ///
  /// What it does with the lines follows what Odoo does with them (`stock.move`
  /// `_generate_serial_move_line_commands`, the same on 16 and 18):
  ///
  /// * a line the move already has with no serial number yet — the reserved one
  ///   of a receipt, say — takes the first serial number, and its quantity drops
  ///   to one; the rest are lines of their own, from the same places;
  /// * [preferredLineId], the line being edited, is the first of those to be
  ///   numbered, and the new lines start from it;
  /// * [changes], what the operator changed in the same form, goes on every line
  ///   written or made;
  /// * a serial number is a lot name, or a lot when the operation type uses
  ///   existing lots (`use_existing_lots`, as Odoo 17 and later do: the lots are
  ///   found, and the missing ones made, in one go).
  ///
  /// Refused, in words for the operator, before anything is written: a move Odoo
  /// does not offer this for, and a serial number that is already on the
  /// transfer — or, where the operation type only creates serial numbers, already
  /// a lot of the product, which Odoo would refuse only when the transfer is
  /// validated.
  ///
  /// Returns how many serial numbers were assigned.
  Future<int> assignSerialNumbers({
    required int moveId,
    required String firstSerial,
    required int count,
    int? preferredLineId,
    LineFieldChanges? changes,
  }) async {
    final first = firstSerial.trim();
    _checkSerialRequest(first, count);

    final compat = await OdooCompat.current();
    int? id(Object? value) => value is int
        ? value
        : (value is List && value.isNotEmpty && value.first is int)
        ? value.first as int
        : null;

    final moves = await callKw({
      'model': 'stock.move',
      'method': 'read',
      'args': [
        [moveId],
        [
          'display_assign_serial',
          'product_id',
          'picking_id',
          'picking_type_id',
          'location_id',
          'location_dest_id',
          'company_id',
        ],
      ],
      'kwargs': const {},
    });
    if (moves is! List || moves.isEmpty || moves.first is! Map) {
      throw ValidationException('This line could not be found. It may have been deleted.');
    }
    final move = Map<String, dynamic>.from(moves.first as Map);
    if (move['display_assign_serial'] != true) {
      throw ValidationException(
        'Serial numbers cannot be assigned to this line. Its operation does not '
        'create serial numbers, or it is a return or already done.',
      );
    }
    final productId = id(move['product_id']);
    if (productId == null) {
      throw ValidationException('This line has no product.');
    }
    final pickingId = id(move['picking_id']);
    final companyId = id(move['company_id']);
    final typeId = id(move['picking_type_id']);

    var useExisting = false;
    if (typeId != null) {
      final types = await callKw({
        'model': 'stock.picking.type',
        'method': 'read',
        'args': [
          [typeId],
          ['use_existing_lots'],
        ],
        'kwargs': const {},
      });
      useExisting =
          types is List &&
          types.isNotEmpty &&
          (types.first as Map)['use_existing_lots'] == true;
    }

    final numbered = await _numberedSerials(
      first: first,
      count: count,
      productId: productId,
      pickingId: pickingId,
      companyId: companyId,
      useExisting: useExisting,
    );
    final names = numbered.names;
    final lotIds = numbered.lotIds;

    Map<String, dynamic> serial(String name) =>
        useExisting ? {'lot_id': lotIds[name]} : {'lot_name': name};
    final picked = compat.hasPicked;
    final qty = compat.moveLineQty;

    // The lines the move has with no serial number yet are the first to get one.
    final empty = await callKw({
      'model': 'stock.move.line',
      'method': 'search_read',
      'args': [
        [
          ['move_id', '=', moveId],
          ['lot_id', '=', false],
          ['lot_name', '=', false],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'location_id', 'location_dest_id', 'owner_id', 'package_id'],
        'order': 'id asc',
      },
    });
    final reusable = [
      if (empty is List)
        for (final line in empty)
          if (line is Map) Map<String, dynamic>.from(line),
    ];

    // The line being edited, when it is one of them, is the first to be numbered —
    // and the one the new lines start from.
    if (preferredLineId != null) {
      final at = reusable.indexWhere((line) => line['id'] == preferredLineId);
      if (at > 0) reusable.insert(0, reusable.removeAt(at));
    }

    // What the operator changed in the same form goes on every line numbered.
    final overrides = changes == null
        ? const <String, dynamic>{}
        : lineFieldValues(
            compat,
            source: changes.source,
            destination: changes.destination,
            package: changes.package,
            resultPackage: changes.resultPackage,
            outermostPackage: changes.outermostPackage,
            owner: changes.owner,
            unit: changes.unit,
          );

    final reused = reusable.length < names.length ? reusable.length : names.length;
    for (var i = 0; i < reused; i++) {
      await callKw({
        'model': 'stock.move.line',
        'method': 'write',
        'args': [
          [reusable[i]['id']],
          {qty: 1, if (picked) 'picked': true, ...serial(names[i]), ...overrides},
        ],
        'kwargs': const {},
      });
    }

    if (reused < names.length) {
      // New lines start where the first line did, with its owner and package, as
      // Odoo copies them; with no line to copy, from the move's own places.
      final origin = reusable.isEmpty ? null : reusable.first;
      final from = id(origin?['location_id']) ?? id(move['location_id']);
      final to = id(origin?['location_dest_id']) ?? id(move['location_dest_id']);
      final owner = id(origin?['owner_id']);
      final package = id(origin?['package_id']);
      await callKw({
        'model': 'stock.move.line',
        'method': 'create',
        'args': [
          [
            for (final name in names.skip(reused))
              {
                'move_id': moveId,
                'picking_id': ?pickingId,
                'company_id': ?companyId,
                'product_id': productId,
                qty: 1,
                if (picked) 'picked': true,
                'location_id': ?from,
                'location_dest_id': ?to,
                'owner_id': ?owner,
                'package_id': ?package,
                ...serial(name),
                ...overrides,
              },
          ],
        ],
        'kwargs': const {},
      });
    }

    return names.length;
  }

  /// What the Add Product form does for a serial-numbered product with a quantity
  /// above one and a first serial number: [count] serial numbers, counted up from
  /// [firstSerial], as lines of one on the transfer [pickingId] — the same
  /// numbering as [assignSerialNumbers], for a product the transfer may not have a
  /// move for yet.
  ///
  /// The lines carry the transfer and no move, as a single added line does: Odoo
  /// finds the transfer's move for the product, or makes one, and links each line
  /// to it (`stock.move.line.create`, on every release). They are made in one
  /// request. Where the transfer already has an open move for the product with
  /// lines that have no serial number yet, those lines are numbered first, exactly
  /// as [assignSerialNumbers] does for a line being edited.
  ///
  /// Only where Odoo offers **Assign Serial Numbers** for the operation — its type
  /// creates serial numbers, and on 16 does not also use existing lots — and
  /// refused, in words, before anything is written when it does not, or when a
  /// serial number is already on the transfer or already a lot of the product.
  ///
  /// Returns how many serial numbers were added.
  Future<int> addSerialLinesToPicking({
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
  }) async {
    final first = firstSerial.trim();
    _checkSerialRequest(first, count);

    final compat = await OdooCompat.current();
    int? id(Object? value) => value is int
        ? value
        : (value is List && value.isNotEmpty && value.first is int)
        ? value.first as int
        : null;

    final pickings = await callKw({
      'model': 'stock.picking',
      'method': 'read',
      'args': [
        [pickingId],
        ['picking_type_id', 'company_id'],
      ],
      'kwargs': const {},
    });
    if (pickings is! List || pickings.isEmpty || pickings.first is! Map) {
      throw ValidationException('This transfer could not be found. It may have been deleted.');
    }
    final picking = Map<String, dynamic>.from(pickings.first as Map);
    final typeId = id(picking['picking_type_id']);

    var createsLots = false;
    var useExisting = false;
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
      if (types is List && types.isNotEmpty && types.first is Map) {
        final type = types.first as Map;
        createsLots = type['use_create_lots'] == true;
        useExisting = type['use_existing_lots'] == true;
      }
    }
    // Odoo's own rule for offering Assign Serial Numbers (`display_assign_serial`).
    if (!createsLots || (compat.major == 16 && useExisting)) {
      throw ValidationException(
        'Serial numbers cannot be numbered on this operation. Add each serial '
        'number on its own, with a quantity of one.',
      );
    }

    // A transfer that already has the product — a receipt of serial-numbered units
    // is reserved as a line for each, with no serial number yet — numbers those
    // lines, as Odoo's Assign Serial Numbers does, instead of adding more beside
    // them.
    final open = await callKw({
      'model': 'stock.move',
      'method': 'search_read',
      'args': [
        [
          ['picking_id', '=', pickingId],
          ['product_id', '=', productId],
          ['state', 'not in', ['done', 'cancel']],
        ],
      ],
      'kwargs': {
        'fields': ['id'],
        'order': 'id asc',
      },
    });
    if (open is List) {
      for (final move in open) {
        final moveId = move is Map ? id(move['id']) : null;
        if (moveId == null) continue;
        final unnumbered = await callKw({
          'model': 'stock.move.line',
          'method': 'search_count',
          'args': [
            [
              ['move_id', '=', moveId],
              ['lot_id', '=', false],
              ['lot_name', '=', false],
            ],
          ],
          'kwargs': const {},
        });
        if (unnumbered is int && unnumbered > 0) {
          return assignSerialNumbers(
            moveId: moveId,
            firstSerial: first,
            count: count,
            // What the form chose goes on the lines it numbers.
            changes: LineFieldChanges(
              source: LineChange(locationId),
              destination: LineChange(locationDestId),
              package: packageId == null ? null : LineChange(packageId),
              resultPackage: resultPackageId == null ? null : LineChange(resultPackageId),
              outermostPackage: outermostPackageId == null ? null : LineChange(outermostPackageId),
              owner: ownerId == null ? null : LineChange(ownerId),
              unit: uomId == null ? null : LineChange(uomId),
            ),
          );
        }
      }
    }

    final numbered = await _numberedSerials(
      first: first,
      count: count,
      productId: productId,
      pickingId: pickingId,
      companyId: id(picking['company_id']) ?? companyId,
      useExisting: useExisting,
    );

    await callKw({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        [
          for (final name in numbered.names)
            {
              'company_id': companyId,
              'picking_id': pickingId,
              'product_id': productId,
              compat.moveLineQty: 1,
              if (compat.hasPicked) 'picked': true,
              'location_id': locationId,
              'location_dest_id': locationDestId,
              if (useExisting) 'lot_id': numbered.lotIds[name] else 'lot_name': name,
              'package_id': ?packageId,
              'result_package_id': ?resultPackageId,
              if (outermostPackageId != null && compat.hasOutermostPackage)
                'outermost_result_package_id': outermostPackageId,
              'owner_id': ?ownerId,
              compat.lineUomField: ?uomId,
            },
        ],
      ],
      'kwargs': const {},
    });

    return numbered.names.length;
  }
}


/// A field the line form changed: [value] is the new value, or null to clear the
/// field. (A field it left alone is not given at all.)
class LineChange<T> {
  final T? value;
  const LineChange(this.value);
}

/// The fields of a line the form changed other than its quantity and its serial or
/// lot: where it goes, its packages, its owner and its unit. Anything left null is
/// left alone.
///
/// What a numbering of serial numbers carries onto every line it writes or makes,
/// so that nothing the operator changed in the same form is lost to it.
class LineFieldChanges {
  const LineFieldChanges({
    this.source,
    this.destination,
    this.package,
    this.resultPackage,
    this.outermostPackage,
    this.owner,
    this.unit,
  });

  final LineChange<int>? source;
  final LineChange<int>? destination;
  final LineChange<int>? package;
  final LineChange<int>? resultPackage;
  final LineChange<int>? outermostPackage;
  final LineChange<int>? owner;
  final LineChange<int>? unit;
}
