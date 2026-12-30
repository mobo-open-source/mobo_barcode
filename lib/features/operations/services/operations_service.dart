import 'package:flutter/foundation.dart';

import 'package:odoo_rpc/odoo_rpc.dart';
import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../models/picking_type_model.dart';
import '../models/picking_model.dart';
import '../../../core/services/odoo_access.dart';
import '../../../core/exceptions/app_exceptions.dart';

/// One section of a grouped picking/manufacturing-order list.
///
/// [domain] is Odoo's own `__domain` for this specific group, carried straight
/// out of `read_group` rather than rebuilt from [key] by hand — the latter is
/// how a "group by date" section used to end up showing every record instead
/// of just that day's, since nothing translated the raw group key back into a
/// `scheduled_date` range.
class PickingGroup {
  const PickingGroup({
    required this.key,
    required this.label,
    required this.count,
    required this.domain,
  });

  /// The group's technical value, e.g. the raw selection key `'assigned'`.
  /// Stable identity for a section — used to key loaded records and loading
  /// state.
  final String key;

  /// What the section header shows, e.g. `'Ready'` for a humanized state.
  final String label;

  /// The group's full size, from the aggregate.
  final int count;

  /// The exact domain that selects this group's records.
  final List<dynamic> domain;
}

/// Friendly labels for `stock.picking` / `mrp.production` state values,
/// matching the labels `OperationPickingListTile` already shows on each
/// card, so a group header and the cards inside it never disagree.
String pickingStateLabel(String state) {
  switch (state) {
    case 'draft':
      return 'Draft';
    case 'waiting':
      return 'Waiting Another Operation';
    case 'confirmed':
      return 'Confirmed';
    case 'assigned':
      return 'Ready';
    case 'done':
      return 'Done';
    case 'progress':
      return 'In Progress';
    case 'to_close':
      return 'To Close';
    case 'cancel':
      return 'Cancelled';
    default:
      return state;
  }
}

/// Labels for `mrp.production.reservation_state` — Odoo's "MO Readiness" —
/// with the wording of the field's own selection (identical in 16 to 20).
String productionReadinessLabel(String value) {
  switch (value) {
    case 'assigned':
      return 'Ready';
    case 'confirmed':
      return 'Waiting';
    case 'waiting':
      return 'Waiting Another Operation';
    default:
      return value;
  }
}

/// Provides Odoo RPC calls for warehouse operations: fetching picking types,
/// stock pickings, manufacturing orders, and related utility methods.
class OperationsService {
  /// Sends the manufacturing-order list's reads (the list, its count and its
  /// group headers); replaced in tests. The default is the same
  /// [OdooSessionManager.safeCallKw] they always used.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) listCallKw =
      OdooSessionManager.safeCallKw;

  /// Sends the RPC calls of the Odoo 20 scrap flow ([scrapOnMove],
  /// [finishInsufficientScrap]); replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// Updates the processed-quantity field on a `stock.move` record.
  ///
  /// The field is `quantity_done` on Odoo 16 and `quantity` from 17 onward.
  Future<void> updateQty(int moveId, double qty) async {
    final compat = await OdooCompat.current();
    await OdooSessionManager.callKwWithCompany({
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

  /// Searches for internal stock locations whose names match [query].
  /// [companyId] scopes the search to a specific company — pass the
  /// document's own company (e.g. an MO's `company_id`) rather than
  /// whatever the app's company switcher currently has selected, which can
  /// differ and would let the operator pick a location `stock.scrap`'s
  /// `check_company` then rejects. Defaults to the selected company when
  /// omitted.
  Future<List<Map<String, dynamic>>> fetchLocations(String query, {int? companyId}) async {
    final selected = companyId ?? await OdooSessionManager.getSelectedCompanyId();
    final result = await callKw({
      'model': 'stock.location',
      'method': 'search_read',
      'args': [
        [
          ['usage', 'in', ['internal']],
          ['company_id', 'in', [selected, false]],
          if (query.isNotEmpty) ['complete_name', 'ilike', query],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'complete_name'],
        'limit': 20,
      },
    });

    return List<Map<String, dynamic>>.from(result);
  }

  /// Searches for scrap locations whose names match [query].
  ///
  /// The domain follows [OdooCompat.scrapLocationLeaf] — 16/17/18 flag a
  /// scrap location with `stock.location.scrap_location`, not
  /// `usage == 'inventory'` (plenty of `inventory`-usage locations, e.g. an
  /// "Inventory adjustment" virtual location, are not scrap locations at
  /// all); Odoo 19 removed that field and reverted to `usage == 'inventory'`.
  /// This is the exact domain `stock.scrap.scrap_location_id` itself uses
  /// per version (`addons/stock/models/stock_scrap.py`).
  ///
  /// See [fetchLocations] for what [companyId] is for.
  Future<List<Map<String, dynamic>>> fetchScrapLocations(String query, {int? companyId}) async {
    final selected = companyId ?? await OdooSessionManager.getSelectedCompanyId();
    final compat = await OdooCompat.current();
    final result = await callKw({
      'model': 'stock.location',
      'method': 'search_read',
      'args': [
        [
          compat.scrapLocationLeaf,
          ['company_id', 'in', [selected, false]],
          if (query.isNotEmpty) ['complete_name', 'ilike', query],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'complete_name'],
        'limit': 20,
      },
    });

    return List<Map<String, dynamic>>.from(result);
  }

  /// The products the Scrap screen offers: those among [ids] — what Odoo's own
  /// screen hands the form as `product_ids` and restricts `product_id` to — that
  /// match [query] by name, internal reference or barcode, as a many2one search
  /// does. With no [ids] there is nothing to offer, as with Odoo's
  /// `[('id', 'in', [])]`.
  ///
  /// Each row carries what the form needs next: `tracking` (whether a lot field
  /// follows) and `uom_id` (the unit shown by the quantity).
  Future<List<Map<String, dynamic>>> fetchMOComponents(String query, List<int> ids) async {
    if (ids.isEmpty) return [];
    final result = await callKw({
      'model': 'product.product',
      'method': 'search_read',
      'args': [
        [
          ['id', 'in', ids],
          if (query.isNotEmpty) ...[
            '|',
            '|',
            ['name', 'ilike', query],
            ['default_code', 'ilike', query],
            ['barcode', 'ilike', query],
          ],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'display_name', 'default_code', 'barcode', 'tracking', 'uom_id'],
        'limit': 20,
      },
    });

    return List<Map<String, dynamic>>.from(result);
  }

  /// The group that makes Odoo's barcode Scrap screen show a block of its form
  /// (`groups=` on the `scrap_product_selector` view, identical on 17 to 20):
  /// Storage Locations for the location fields,
  static const _locationsGroup = 'stock.group_stock_multi_locations';

  /// Lots & Serial Numbers for the lot field,
  static const _lotsGroup = 'stock.group_production_lot';

  /// and Units of Measure for the unit beside the quantity.
  static const _uomGroup = 'uom.group_uom';

  /// Packages (`stock.group_tracking_lot`) for the package fields of a line form,
  static const _packagesGroup = 'stock.group_tracking_lot';

  /// and Consignment (`stock.group_tracking_owner`) for its owner.
  static const _ownersGroup = 'stock.group_tracking_owner';

  /// Finds the signed-in user's id; replaced in tests.
  @visibleForTesting
  static Future<int?> Function() sessionUserId = () async {
    final session = await OdooSessionManager.getCurrentSession();
    return session?.userId;
  };

  /// Whether the current user is in [group], or [orElse] when it cannot be told —
  /// no session, or a server that did not answer.
  Future<bool> _inGroup(String group, {required bool orElse}) async {
    try {
      final userId = await sessionUserId();
      if (userId == null) return orElse;
      // The release is known already; `has_group` takes its shape from it.
      final compat = await OdooCompat.current();
      return await OdooAccess.hasGroup(userId, group, major: compat.major) ?? orElse;
    } catch (_) {
      return orElse;
    }
  }

  /// Whether the current user can see storage-location fields at all.
  ///
  /// Confirmed against a live Odoo 19 server: with "Storage Locations"
  /// (`stock.group_stock_multi_locations`) off — the default for a simple,
  /// single-warehouse setup — the barcode Scrap screen shows no location
  /// field whatsoever, not even the destination. Every version's
  /// `scrap_product_selector` view wraps the location fields in this group.
  /// `has_group` on the caller's own user id is unaffected by Odoo 18's added
  /// self-only guard (see [OdooCompat] class doc).
  ///
  /// Fails open (returns `true`) on error — a lookup failure should not
  /// hide functionality the operator may actually need.
  Future<bool> hasMultiLocationAccess() => _inGroup(_locationsGroup, orElse: true);

  /// Whether the Scrap screen shows the lot field: "Lots & Serial Numbers"
  /// (`stock.group_production_lot`). Fails open, like [hasMultiLocationAccess]: a
  /// tracked product cannot be scrapped without it.
  Future<bool> hasLotAccess() => _inGroup(_lotsGroup, orElse: true);

  /// Whether the Scrap screen shows the unit beside the quantity: "Units of
  /// Measure" (`uom.group_uom`). Fails closed — the unit is only a label.
  Future<bool> hasUomAccess() => _inGroup(_uomGroup, orElse: false);

  /// Whether the line forms show the package fields: Packages
  /// (`stock.group_tracking_lot`). Fails closed.
  Future<bool> hasPackageAccess() => _inGroup(_packagesGroup, orElse: false);

  /// Whether the line forms show the owner field: Consignment
  /// (`stock.group_tracking_owner`). Fails closed.
  Future<bool> hasOwnerAccess() => _inGroup(_ownersGroup, orElse: false);

  /// Searches for lots/serials of [productId] whose names match [query].
  ///
  /// Model name `stock.lot` is unchanged across 16 to 20. A [companyId] limits
  /// them to that company's lots (and the shared ones), as the field's
  /// `check_company` does.
  Future<List<Map<String, dynamic>>> fetchLots(String query, int productId, {int? companyId}) async {
    final result = await callKw({
      'model': 'stock.lot',
      'method': 'search_read',
      'args': [
        [
          ['product_id', '=', productId],
          if (companyId != null) ['company_id', 'in', [companyId, false]],
          if (query.isNotEmpty) ['name', 'ilike', query],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name'],
        'limit': 20,
      },
    });

    return List<Map<String, dynamic>>.from(result);
  }

  /// Reads a barcode scanned on the Scrap screen the way `stock.scrap`'s own
  /// `on_barcode_scanned` does (`stock_barcode/models/stock_scrap.py`, identical on
  /// 16 to 19): a product's barcode names the product; otherwise the code is
  /// looked for as a lot or serial number, which names its product too.
  ///
  /// Odoo searches every product; the form then refuses one outside `product_ids`.
  /// This looks only among [allowedProductIds], and tells the two failures apart:
  ///
  /// * `{kind: 'product', product: row}` — a product's barcode.
  /// * `{kind: 'lot', product: row, lot: row}` — a lot or serial number.
  /// * `{kind: 'notAllowed'}` — the code is a product or lot, but not one of this
  ///   order's.
  /// * `{kind: 'unknown'}` — the code is neither.
  Future<Map<String, dynamic>> resolveScrapScan(
    String code,
    List<int> allowedProductIds,
  ) async {
    final barcode = code.trim();
    if (barcode.isEmpty) return {'kind': 'unknown'};

    Future<List<Map<String, dynamic>>> products(List domain) async {
      final rows = await callKw({
        'model': 'product.product',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': ['id', 'name', 'display_name', 'default_code', 'barcode', 'tracking', 'uom_id'],
          'limit': 1,
        },
      });
      return List<Map<String, dynamic>>.from(rows as List);
    }

    final byBarcode = await products([
      ['barcode', '=', barcode],
    ]);
    if (byBarcode.isNotEmpty) {
      return allowedProductIds.contains(byBarcode.first['id'])
          ? {'kind': 'product', 'product': byBarcode.first}
          : {'kind': 'notAllowed'};
    }

    final lots = await callKw({
      'model': 'stock.lot',
      'method': 'search_read',
      'args': [
        [
          ['name', '=', barcode],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name', 'product_id'],
        'limit': 5,
      },
    });
    for (final lot in (lots as List).cast<Map>()) {
      final productId = _relationId(lot['product_id']);
      if (productId == null || !allowedProductIds.contains(productId)) continue;
      final rows = await products([
        ['id', '=', productId],
      ]);
      if (rows.isEmpty) continue;
      return {
        'kind': 'lot',
        'product': rows.first,
        'lot': Map<String, dynamic>.from(lot),
      };
    }
    return {'kind': (lots).isNotEmpty ? 'notAllowed' : 'unknown'};
  }

  /// Default source/destination locations for scrapping from manufacturing
  /// order [productionId], mirroring `stock.scrap`'s own onchange/compute
  /// logic (`addons/mrp/models/stock_scrap.py`,
  /// `addons/stock/models/stock_scrap.py` `_compute_scrap_location_id`).
  ///
  /// Source — where Odoo starts the scrap's source location (see
  /// [OdooCompat.scrapSourceFollowsOrderState]): on 16 and 17 the order's source
  /// location while raw materials are still pending consumption, otherwise its
  /// destination; on 18 and later its source location until the order is done,
  /// its destination after. In both, scrapping a component still comes from
  /// stock, and scrapping what the order made comes from where it was put.
  /// Destination: the company's scrap location, following
  /// [OdooCompat.scrapLocationLeaf] (16/17/18 vs. 19's reverted domain).
  ///
  /// Also returns the MO's own `companyId` — `stock.scrap.company_id`
  /// defaults to whatever company the app's switcher currently has
  /// selected (`self.env.company`, driven by `callKwWithCompany`'s
  /// context), which is not necessarily the company the MO itself belongs
  /// to. `check_company` then rejects the record ("'New' belongs to
  /// company X while 'Manufacturing Order'/'Source Location' belongs to
  /// another company") the moment that differs. The scrap-location search
  /// below is scoped to the MO's company for the same reason, so the
  /// auto-picked destination can't hit the same mismatch.
  Future<Map<String, dynamic>> fetchScrapDefaultLocations(
      int productionId) async {
    final compat = await OdooCompat.current();
    final moRows = await callKw({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [productionId],
        ['location_src_id', 'location_dest_id', 'company_id', 'state'],
      ],
      'kwargs': {},
    });
    if (moRows is! List || moRows.isEmpty) {
      return {'source': null, 'destination': null, 'companyId': null};
    }
    final mo = moRows.first as Map;
    final locationSrc = _relationLocation(mo['location_src_id']);
    final locationDest = _relationLocation(mo['location_dest_id']);
    final companyId = _relationId(mo['company_id']);

    final bool fromSource;
    if (compat.scrapSourceFollowsOrderState) {
      fromSource = mo['state'] != 'done';
    } else {
      final pendingRawCount = await callKw({
        'model': 'stock.move',
        'method': 'search_count',
        'args': [
          [
            ['raw_material_production_id', '=', productionId],
            ['state', 'not in', ['done', 'cancel']],
          ],
        ],
        'kwargs': {},
      });
      fromSource = pendingRawCount is int && pendingRawCount > 0;
    }
    final source = fromSource ? locationSrc : (locationDest ?? locationSrc);

    final selected = companyId ?? await OdooSessionManager.getSelectedCompanyId();
    final scrapLocationRows = await callKw({
      'model': 'stock.location',
      'method': 'search_read',
      'args': [
        [
          compat.scrapLocationLeaf,
          ['company_id', 'in', [selected, false]],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'complete_name'],
        // Matches `_compute_scrap_location_id`'s `['id:min']` aggregate —
        // `stock.location`'s default order is `complete_name, id`, so
        // without this a company with more than one scrap location would
        // get the alphabetically-first one instead of the lowest-id one
        // Odoo itself picks.
        'order': 'id asc',
        'limit': 1,
      },
    });
    var destination = (scrapLocationRows is List && scrapLocationRows.isNotEmpty)
        ? Map<String, dynamic>.from(scrapLocationRows.first as Map)
        : null;

    // Odoo 20's scrap move defaults its destination to the company's own
    // `scrap_location_id` (`stock.move._compute_location_dest_id`), which need
    // not be the lowest-id inventory location picked above.
    if (compat.scrapIsMove) {
      final company = await callKw({
        'model': 'res.company',
        'method': 'read',
        'args': [
          [selected],
          ['scrap_location_id'],
        ],
        'kwargs': {},
      });
      final scrapLocationId = (company is List && company.isNotEmpty)
          ? _relationId((company.first as Map)['scrap_location_id'])
          : null;
      if (scrapLocationId != null) {
        final rows = await callKw({
          'model': 'stock.location',
          'method': 'read',
          'args': [
            [scrapLocationId],
            ['id', 'name', 'complete_name'],
          ],
          'kwargs': {},
        });
        if (rows is List && rows.isNotEmpty) {
          destination = Map<String, dynamic>.from(rows.first as Map);
        }
      }
    }

    return {'source': source, 'destination': destination, 'companyId': companyId};
  }

  /// Scraps [quantity] of [productId] from manufacturing order [productionId], as
  /// the Scrap screen of Odoo's barcode app does, on every release.
  ///
  /// Up to Odoo 19 that is a `stock.scrap` — created with what the form holds and
  /// validated with `action_validate`; on Odoo 20, which no longer has
  /// `stock.scrap`, a flagged `stock.move` (see [scrapOnMove]). [lotIds] is the one
  /// lot the older form takes, or the lots of Odoo 20's many2many.
  ///
  /// Returns `{done: true}` when the scrap went through. When there is less in
  /// stock than is being scrapped Odoo answers with its Insufficient Quantity
  /// wizard instead; this returns `{done: false, wizardContext: ...}` for
  /// [finishInsufficientScrap], and the scrap stays pending until that is
  /// answered.
  Future<Map<String, dynamic>> scrapProduction({
    required int productionId,
    required int productId,
    required double quantity,
    int? sourceLocationId,
    int? scrapLocationId,
    List<int> lotIds = const [],
    int? companyId,
    bool replenish = false,
  }) async {
    final compat = await OdooCompat.current();
    if (compat.scrapIsMove) {
      return scrapOnMove(
        productionId: productionId,
        productId: productId,
        quantity: quantity,
        sourceLocationId: sourceLocationId,
        scrapLocationId: scrapLocationId,
        lotIds: lotIds,
        companyId: companyId,
        replenish: replenish,
      );
    }

    final created = await callKw({
      'model': 'stock.scrap',
      'method': 'create',
      'args': [
        {
          'product_id': productId,
          'scrap_qty': quantity,
          'location_id': ?sourceLocationId,
          'scrap_location_id': ?scrapLocationId,
          'production_id': productionId,
          // Without this, `company_id` defaults from whichever company the app's
          // switcher has selected (`self.env.company`), not the MO's own company —
          // `check_company` then rejects the record against `location_id`/
          // `production_id`, which are always the MO's real company since they're
          // read from the MO itself.
          'company_id': ?companyId,
          if (lotIds.isNotEmpty) 'lot_id': lotIds.first,
          // `should_replenish` was added to stock.scrap in Odoo 17.
          if (compat.hasScrapShouldReplenish) 'should_replenish': replenish,
        },
      ],
      'kwargs': {},
    });
    final scrapId = created is List ? created.first : created;
    if (scrapId is! int) throw Exception('The scrap was not created');

    final dynamic response;
    try {
      response = await callKw({
        'model': 'stock.scrap',
        'method': 'action_validate',
        'args': [
          [scrapId],
        ],
        'kwargs': {},
      });
    } catch (e) {
      if (await settleFailedScrap(e, scrapId: scrapId)) {
        return {'done': true, 'scrapId': scrapId};
      }
      rethrow;
    }
    if (response is Map && response['res_model'] == 'stock.warn.insufficient.qty.scrap') {
      return {
        'done': false,
        'scrapId': scrapId,
        'wizardContext': Map<String, dynamic>.from((response['context'] as Map?) ?? const {}),
      };
    }
    return {'done': true, 'scrapId': scrapId};
  }

  /// Scraps [quantity] of [productId] from manufacturing order [productionId]
  /// on Odoo 20, which no longer has `stock.scrap`: a scrap is a `stock.move`
  /// flagged `is_scrap`, created the way the Scrap form creates it and
  /// finished with `action_scrap`.
  ///
  /// Returns `{done: true}` when the scrap went through. When there is less in
  /// stock than is being scrapped Odoo answers with a confirmation wizard
  /// instead; this returns `{done: false, wizardContext: ...}` for
  /// [finishInsufficientScrap], and the move stays pending until that is
  /// answered.
  Future<Map<String, dynamic>> scrapOnMove({
    required int productionId,
    required int productId,
    required double quantity,
    int? sourceLocationId,
    int? scrapLocationId,
    List<int> lotIds = const [],
    int? companyId,
    bool replenish = false,
  }) async {
    // What `mrp.production.action_scrap` hands the Scrap form.
    final context = <String, dynamic>{
      'from_order': true,
      'default_is_scrap': true,
      'default_production_id': productionId,
      'default_company_id': ?companyId,
    };

    final created = await callKw({
      'model': 'stock.move',
      'method': 'create',
      'args': [
        {
          'is_scrap': true,
          'product_id': productId,
          'quantity': quantity,
          'production_id': productionId,
          'company_id': ?companyId,
          'location_id': ?sourceLocationId,
          'location_dest_id': ?scrapLocationId,
          if (lotIds.isNotEmpty)
            'lot_ids': [
              [6, 0, lotIds],
            ],
          'should_replenish_scrapped': replenish,
        },
      ],
      'kwargs': {'context': context},
    });
    final moveId = created is List ? created.first : created;
    if (moveId is! int) throw Exception('The scrap was not created');

    final dynamic result;
    try {
      result = await callKw({
        'model': 'stock.move',
        'method': 'action_scrap',
        'args': [
          [moveId],
        ],
        'kwargs': {'context': context},
      });
    } catch (e) {
      if (await settleFailedScrap(e, moveId: moveId)) {
        return {'done': true, 'moveId': moveId};
      }
      rethrow;
    }

    if (result is Map && result['res_model'] == 'stock.warn.insufficient.qty.scrap') {
      return {
        'done': false,
        'moveId': moveId,
        'wizardContext': Map<String, dynamic>.from((result['context'] as Map?) ?? const {}),
      };
    }
    return {'done': true, 'moveId': moveId};
  }

  /// Clears up after a scrap that was created but whose completion failed with
  /// [error], so that trying again cannot scrap twice.
  ///
  /// Returns true when it went through after all and only the answer was lost.
  /// Otherwise the draft is deleted — or left, where the user may not delete
  /// it: a draft moves no stock. When Odoo cannot be asked which of the two it
  /// is, this throws, telling the operator to look before trying again.
  Future<bool> settleFailedScrap(
    Object error, {
    int? scrapId,
    int? moveId,
  }) async {
    final model = scrapId != null ? 'stock.scrap' : 'stock.move';
    final id = scrapId ?? moveId;
    if (id == null) return false;

    // A refusal by Odoo undoes the whole call: nothing was scrapped.
    if (error is! OdooException) {
      final dynamic rows;
      try {
        rows = await callKw({
          'model': model,
          'method': 'read',
          'args': [
            [id],
            ['state'],
          ],
          'kwargs': const {},
        });
      } catch (_) {
        throw ValidationException(
          'The connection was lost while scrapping, so it may have gone '
          'through. Please check the scrap in Odoo before trying again.',
        );
      }
      if (rows is List &&
          rows.isNotEmpty &&
          (rows.first as Map)['state'] == 'done') {
        return true;
      }
    }

    try {
      await callKw({
        'model': model,
        'method': 'unlink',
        'args': [
          [id],
        ],
        'kwargs': const {},
      });
    } catch (_) {
      // Left as a draft, see above.
    }
    return false;
  }

  /// Answers the Insufficient Quantity wizard [scrapProduction] raised: scrap
  /// anyway when [confirm] is true, otherwise discard the pending scrap.
  /// [wizardContext] is the action's own context, which carries the defaults
  /// (`default_scrap_id` — `default_scrap_move_id` on Odoo 20 — and the rest)
  /// the wizard record is built from.
  ///
  /// The action Odoo answers with names no record, only a context to build one
  /// from, on every release: the wizard is created with it and then answered with
  /// `action_done` (scrap anyway) or `action_cancel` (which deletes the scrap that
  /// was created for the check).
  Future<void> finishInsufficientScrap({
    required Map<String, dynamic> wizardContext,
    required bool confirm,
  }) async {
    final created = await callKw({
      'model': 'stock.warn.insufficient.qty.scrap',
      'method': 'create',
      'args': [const {}],
      'kwargs': {'context': wizardContext},
    });
    final wizardId = created is List ? created.first : created;

    await callKw({
      'model': 'stock.warn.insufficient.qty.scrap',
      'method': confirm ? 'action_done' : 'action_cancel',
      'args': [
        [wizardId],
      ],
      'kwargs': {'context': wizardContext},
    });
  }

  /// The company that owns record [id] of [model].
  ///
  /// Every `check_company` field on a document has to agree with that
  /// document's own `company_id`, so anything scoped for it — the locations
  /// offered for a component line, the company written onto a new record —
  /// must be anchored here rather than on whichever company the app's
  /// switcher happens to have selected. Returns null when the record cannot
  /// be read, leaving the caller to fall back.
  Future<int?> fetchRecordCompanyId(String model, int id) async {
    try {
      final rows = await callKw({
        'model': model,
        'method': 'read',
        'args': [
          [id],
          ['company_id'],
        ],
        'kwargs': {},
      });
      if (rows is! List || rows.isEmpty) return null;
      return _relationId((rows.first as Map)['company_id']);
    } catch (_) {
      return null;
    }
  }

  /// Reads an `[id, ...]` many2one tuple into its id, or `null` if unset.
  int? _relationId(dynamic value) {
    if (value is List && value.isNotEmpty) {
      final head = value.first;
      return head is int ? head : int.tryParse('$head');
    }
    if (value is int) return value;
    return null;
  }

  /// Reads an `[id, display_name]` many2one tuple into a location map, or
  /// `null` when unset.
  Map<String, dynamic>? _relationLocation(dynamic value) {
    if (value is List && value.length >= 2) {
      return {
        'id': value.first is int ? value.first : int.tryParse('${value.first}'),
        'complete_name': '${value[1]}',
      };
    }
    return null;
  }

  /// Creates a new `stock.move.line` with the given [serial] lot name.
  Future<void> createMoveLine({
    required int moveId,
    required int productId,
    required String serial,
  }) async {
    final compat = await OdooCompat.current();
    await OdooSessionManager.callKwWithCompany({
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

  /// Marks a manufacturing order as done via `button_mark_done`.
  Future<void> validate(int moId) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'mrp.production',
      'method': 'button_mark_done',
      'args': [
        [moId],
      ],
    });
  }

  /// Fetches the list of [PickingType] records available to the current user,
  /// enriched with the count of ready/assigned operations for each type.
  Future<List<PickingType>> fetchPickingTypes() async {
    try {
      final domain = [
        [
          'code',
          'in',
          [
            'incoming',
            'outgoing',
            'internal',
            // Odoo's own Barcode app has no Manufacturing screen before 17,
            // but this app's needs only core `mrp` — plain RPC on the order,
            // its moves and its lines — so the tile is offered on every
            // release, 16 included.
            'mrp_operation',
          ],
        ],
      ];

      final pickingTypes = await callKw({
        'model': 'stock.picking.type',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'display_name',
            'code',
            'sequence',
            'warehouse_id',
            'color',
            'default_location_src_id',
            'default_location_dest_id',
          ],
          'order': 'sequence, id',
        },
      });

      if (pickingTypes is List) {
        final typesWithCounts = await _enrichWithCounts(
          pickingTypes.cast<Map<String, dynamic>>(),
        );

        return typesWithCounts
            .map((json) => PickingType.fromJson(json))
            .toList();
      }

      return [];
    } catch (e) {
      rethrow;
    }
  }

  /// Calls `button_mark_done` on a manufacturing order and returns true when
  /// the server response is non-null.
  Future<bool> produceAction(int moid) async {
    await validateProduction(moId: moid);
    return true;
  }

  /// Whether producing [moId] right now would leave some of the ordered
  /// quantity un-produced.
  ///
  /// Mirrors `mrp.production._get_quantity_to_backorder`: a shortfall here is
  /// exactly what makes `button_mark_done` raise the backorder wizard, so
  /// checking it first lets the app ask the operator up front instead of
  /// reacting to the wizard after the fact.
  /// The order's reference (`WH/MO/00011`), or null when it cannot be read.
  Future<String?> productionName(int moId) async {
    try {
      final read = await callKw({
        'model': 'mrp.production',
        'method': 'read',
        'args': [
          [moId],
          ['name'],
        ],
        'kwargs': const {},
      });
      if (read is! List || read.isEmpty) return null;
      final name = (read.first as Map)['name'];
      return name is String && name.isNotEmpty ? name : null;
    } catch (_) {
      return null;
    }
  }

  /// Whether less is being produced on the order [moId] than was ordered, which
  /// is when the operator is asked about a backorder.
  ///
  /// Throws when it cannot be read: validating without asking would close the
  /// order and drop the rest for good.
  Future<bool> isProductionUnderProduced(int moId) async {
    final read = await callKw({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [moId],
        ['product_qty', 'qty_producing'],
      ],
      'kwargs': const {},
    });
    if (read is! List || read.isEmpty) return false;
    final row = read.first as Map;
    final ordered = (row['product_qty'] as num?)?.toDouble() ?? 0;
    final producing = (row['qty_producing'] as num?)?.toDouble() ?? 0;
    // Nothing declared yet is not a shortfall: validating then produces the
    // whole order (17 to 20 fill `qty_producing` in `pre_button_mark_done`;
    // 16 asks the immediate-production question, answered in
    // [_processImmediateWizard]), exactly as Odoo's "Produce All".
    if (producing <= 0) return false;
    return producing < ordered;
  }

  /// Calls `button_mark_done` on the manufacturing order [moId] and answers
  /// whichever pre-validation wizard Odoo raises.
  ///
  /// Mirrors [CountInventoryService.validatePicking]'s wizard chain, for the
  /// manufacturing equivalents:
  /// * `mrp.production.backorder` — raised when less was produced than
  ///   ordered. [skipBackorder] true closes the order as-is (the remaining
  ///   quantity is dropped); false creates a backorder for it.
  /// * `mrp.consumption.warning` — raised when component consumption
  ///   differs from the BOM. There is no way to review it from a scanning
  ///   screen, so it is always confirmed as scanned.
  /// * `mrp.production.serials` — raised when a serial-tracked finished
  ///   product needs more than one serial number assigned. Assigning them
  ///   requires a form this app does not have, so this throws a clear error
  ///   instead of silently reporting success while the order stays open.
  Future<void> validateProduction({
    required int moId,
    bool skipBackorder = true,
  }) async {
    final baseContext = <String, dynamic>{
      'active_id': moId,
      'active_model': 'mrp.production',
      'active_ids': [moId],
    };

    dynamic response = await callKw({
      'model': 'mrp.production',
      'method': 'button_mark_done',
      'args': [
        [moId],
      ],
      'kwargs': {'context': baseContext},
    });

    for (var step = 0; step < 5; step++) {
      if (response is! Map) break;
      final model = response['res_model'];
      if (model is! String) break;

      final wizardContext = <String, dynamic>{
        ...baseContext,
        ...?(response['context'] as Map?)?.cast<String, dynamic>(),
      };

      if (model == 'mrp.immediate.production') {
        response = await _processImmediateWizard(
          moId: moId,
          context: wizardContext,
        );
      } else if (model == 'mrp.production.backorder') {
        response = await _processMrpBackorderWizard(
          moId: moId,
          context: wizardContext,
          createBackorder: !skipBackorder,
        );
      } else if (model == 'mrp.consumption.warning') {
        response = await _processConsumptionWarningWizard(
          moId: moId,
          context: wizardContext,
        );
      } else if (model == 'mrp.production.serials') {
        throw Exception(
          'This product needs its serial numbers assigned before it can be '
          'marked done. Please assign them from the desktop app.',
        );
      } else {
        break;
      }
    }

    // A report or a list to show afterwards is fine; a question left
    // unanswered (an expired lot, a quality check) means nothing was posted.
    if (response is Map && response['res_model'] is String) {
      await _ensureProduced(moId);
    }
  }

  /// Throws when the order [moId] is still open after validating it.
  Future<void> _ensureProduced(int moId) async {
    final rows = await callKw({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [moId],
        ['state'],
      ],
      'kwargs': const {},
    });
    final state =
        rows is List && rows.isNotEmpty ? (rows.first as Map)['state'] : null;
    if (state != 'done') {
      throw ValidationException(
        'Odoo asked for a confirmation this app cannot show, for example '
        'about an expired lot or a quality check. The order is still open: '
        'please finish it in Odoo.',
      );
    }
  }

  /// Answers Odoo 16's `mrp.immediate.production` wizard for [moId] — "you have
  /// not recorded any quantity; produce everything?" — with yes.
  ///
  /// 16 asks it when neither `qty_producing` nor any component quantity has been
  /// entered. Confirming generates the lot if one is missing, sets
  /// `qty_producing` to what is left to produce, carries it over to the
  /// components, and finishes the order itself — or hands back the next wizard.
  /// 17 and later have no such wizard: `pre_button_mark_done` fills the quantity
  /// in on its own.
  Future<dynamic> _processImmediateWizard({
    required int moId,
    required Map<String, dynamic> context,
  }) async {
    final wizardId = await callKw({
      'model': 'mrp.immediate.production',
      'method': 'create',
      'args': [
        {
          'mo_ids': [
            [6, 0, [moId]],
          ],
          'immediate_production_line_ids': [
            [
              0,
              0,
              {'to_immediate': true, 'production_id': moId},
            ],
          ],
        },
      ],
      // Inside `kwargs`, like the other wizards: a sibling `context` is dropped.
      'kwargs': {'context': context},
    });
    final resolvedId =
        wizardId is List ? wizardId.first as int : wizardId as int;

    return await callKw({
      'model': 'mrp.immediate.production',
      'method': 'process',
      'args': [
        [resolvedId],
      ],
      'kwargs': {'context': context},
    });
  }

  /// Answers the `mrp.production.backorder` wizard for [moId].
  ///
  /// The wizard record is created explicitly, mirroring
  /// [CountInventoryService._processBackorderWizard]: `action_close_mo`
  /// closes the order without a backorder ("validate anyway"), while
  /// `action_backorder` reads `to_backorder` off the lines created here to
  /// decide which orders get one — with a single order and
  /// [createBackorder] true, that is always this one.
  Future<dynamic> _processMrpBackorderWizard({
    required int moId,
    required Map<String, dynamic> context,
    required bool createBackorder,
  }) async {
    final wizardId = await callKw({
      'model': 'mrp.production.backorder',
      'method': 'create',
      'args': [
        {
          'mrp_production_ids': [
            [6, 0, [moId]],
          ],
          'mrp_production_backorder_line_ids': [
            [
              0,
              0,
              {'to_backorder': createBackorder, 'mrp_production_id': moId},
            ],
          ],
        },
      ],
      // The context belongs inside `kwargs` — `/web/dataset/call_kw` only
      // accepts (model, method, args, kwargs), and Odoo silently drops any
      // other top-level key, so a sibling `context` never reached the server.
      'kwargs': {'context': context},
    });

    final resolvedId =
        wizardId is List ? wizardId.first as int : wizardId as int;

    return await callKw({
      'model': 'mrp.production.backorder',
      'method': createBackorder ? 'action_backorder' : 'action_close_mo',
      'args': [
        [resolvedId],
      ],
      // Both actions do `ctx = dict(self.env.context)` and forward it into
      // `button_mark_done()`, so anything dropped here (always_backorder_mo_ids,
      // barcode_trigger, skip_sms) never reaches the MO validation itself.
      'kwargs': {'context': context},
    });
  }

  /// Answers the `mrp.consumption.warning` wizard for [moId] by confirming
  /// the consumption as scanned.
  Future<dynamic> _processConsumptionWarningWizard({
    required int moId,
    required Map<String, dynamic> context,
  }) async {
    final wizardId = await callKw({
      'model': 'mrp.consumption.warning',
      'method': 'create',
      'args': [
        {
          'mrp_production_ids': [
            [6, 0, [moId]],
          ],
        },
      ],
      // Inside `kwargs` for the same reason as the backorder wizard above.
      'kwargs': {'context': context},
    });

    final resolvedId =
        wizardId is List ? wizardId.first as int : wizardId as int;

    return await callKw({
      'model': 'mrp.consumption.warning',
      'method': 'action_confirm',
      'args': [
        [resolvedId],
      ],
      // `action_confirm` forwards `self.env.context` into `button_mark_done()`
      // with skip_consumption=True, so the context has to survive the call.
      'kwargs': {'context': context},
    });
  }

  /// A moment as the string Odoo expects in a datetime domain: UTC, without
  /// the `T` or fractions. The date pickers hand over local time, and Odoo
  /// stores UTC, so the local value has to be converted rather than sent as-is.
  static String _odooDateTime(DateTime value) {
    String two(int v) => v.toString().padLeft(2, '0');
    final utc = value.toUtc();
    return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
        '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}';
  }

  /// The domain leaves that keep [field] from [startDate] up to and including
  /// the whole of [endDate]; none for a null end.
  static List<List<dynamic>> _dateRange(
    String field,
    DateTime? startDate,
    DateTime? endDate,
  ) => [
    if (startDate != null) [field, '>=', _odooDateTime(startDate)],
    if (endDate != null)
      [
        field,
        '<=',
        _odooDateTime(
          DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59),
        ),
      ],
  ];

  /// The domain of the manufacturing-order list for the given filters.
  ///
  /// One definition for the list, its count and its group headers, so the three
  /// cannot disagree about which orders are in the list.
  ///
  /// * [states] and [moState] are the status and readiness (`reservation_state`)
  ///   filters; the readiness filter is what hides draft orders from Odoo's own
  ///   barcode list, since a draft order has no readiness.
  /// * [startDate] / [endDate] bound the order's scheduled start, on the field
  ///   the release keeps it in (`OdooCompat.moScheduledDateField`). The end is
  ///   taken to the close of that day, so one day picked as both bounds shows
  ///   that day's orders. The list used to bound the start on `date_start` and
  ///   the end on `date_finished`, which is not the "scheduled date" its sheet
  ///   names, and the group headers used `scheduled_date`, which no release
  ///   has on `mrp.production`.
  /// * [searchQuery] matches the name, the source document or the product, as
  ///   the order search view's own search box does (name or origin) plus the
  ///   product, which is what a scan filters by.
  /// * With no [states] chosen, [defaultStates] (when given) apply.
  Future<List<dynamic>> _manufacturingDomain({
    required int pickingTypeId,
    String? searchQuery,
    List<String>? states,
    List<String>? moState,
    DateTime? startDate,
    DateTime? endDate,
    List<String>? defaultStates,
  }) async {
    final compat = await OdooCompat.current();
    final dateField = compat.moScheduledDateField;

    final domain = <dynamic>[
      ['picking_type_id', '=', pickingTypeId],
    ];

    if (states != null && states.isNotEmpty) {
      domain.add(['state', 'in', states]);
    } else if (defaultStates != null) {
      domain.add(['state', 'in', defaultStates]);
    }

    if (moState != null && moState.isNotEmpty) {
      domain.add(['reservation_state', 'in', moState]);
    }

    domain.addAll(_dateRange(dateField, startDate, endDate));

    final query = searchQuery?.trim() ?? '';
    if (query.isNotEmpty) {
      domain.addAll([
        '|',
        '|',
        ['name', 'ilike', query],
        ['origin', 'ilike', query],
        ['product_id', 'ilike', query],
      ]);
    }

    return domain;
  }

  /// The statuses the manufacturing list shows when none is chosen: everything
  /// but cancelled.
  static const _manufacturingDefaultStates = [
    'draft',
    'confirmed',
    'progress',
    'to_close',
    'done',
  ];

  /// Returns the total count of `mrp.production` records matching the given
  /// filters, used for pagination display.
  Future<int> fetchPickingsManuCount({
    required int pickingTypeId,
    String? searchQuery,
    List<String>? states,
    List<String>? moState,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final domain = await _manufacturingDomain(
        pickingTypeId: pickingTypeId,
        searchQuery: searchQuery,
        states: states,
        moState: moState,
        startDate: startDate,
        endDate: endDate,
        defaultStates: _manufacturingDefaultStates,
      );

      final count = await listCallKw({
        'model': 'mrp.production',
        'method': 'search_count',
        'args': [domain],
        'kwargs': {},
      });

      return (count is int) ? count : 0;
    } catch (e) {
      return 0;
    }
  }

  /// Returns the total count of `stock.picking` records matching the given
  /// filters, used for pagination display.
  Future<int> fetchPickingsCount({
    required int pickingTypeId,
    String? searchQuery,
    List<String>? states,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final List<dynamic> domain = [
        ['picking_type_id', '=', pickingTypeId],
      ];

      if (states != null && states.isNotEmpty) {
        if (states.length == 1) {
          domain.add(['state', '=', states.first]);
        } else {
          for (int i = 0; i < states.length - 1; i++) {
            domain.add('|');
          }
          for (final state in states) {
            domain.add(['state', '=', state]);
          }
        }
      } else {
        domain.add([
          'state',
          'in',
          ['assigned', 'confirmed', 'waiting', 'done', 'draft'],
        ]);
      }

      domain.addAll(_dateRange('scheduled_date', startDate, endDate));

      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        domain.add(['name', 'ilike', searchQuery.trim()]);
      }
      final count = await OdooSessionManager.safeCallKw({
        'model': 'stock.picking',
        'method': 'search_count',
        'args': [domain],
        'kwargs': {},
      });

      return (count is int) ? count : 0;
    } catch (e) {
      return 0;
    }
  }

  /// Fetches a paginated list of manufacturing orders matching the given
  /// filters, returned as lightweight [Picking] objects.
  ///
  /// Ordered as Odoo orders them (`priority desc, <scheduled date> asc, id`:
  /// starred orders first), and asks for the fields the card shows rather than
  /// every stored and computed field of every order.
  Future<List<Picking>> fetchPickingsManufact({
    required int pickingTypeId,
    int limit = 40,
    int offset = 0,
    String? searchQuery,
    List<String>? states,
    List<String>? moState,
    DateTime? startDate,
    DateTime? endDate,
    // A specific group's own `__domain` (see [PickingGroup]), used verbatim
    // in place of the state/date filters below. Rebuilding a group's filter
    // from its key instead of reusing this is what let a "group by date"
    // section quietly show every record rather than just that day's.
    List<dynamic>? domainOverride,
  }) async {
    try {
      final compat = await OdooCompat.current();
      final dateField = compat.moScheduledDateField;
      final uomField = compat.moUomField;

      final List<dynamic> domain;
      if (domainOverride != null) {
        domain = List<dynamic>.from(domainOverride);
        final query = searchQuery?.trim() ?? '';
        if (query.isNotEmpty) {
          domain.addAll([
            '|',
            '|',
            ['name', 'ilike', query],
            ['origin', 'ilike', query],
            ['product_id', 'ilike', query],
          ]);
        }
      } else {
        domain = await _manufacturingDomain(
          pickingTypeId: pickingTypeId,
          searchQuery: searchQuery,
          states: states,
          moState: moState,
          startDate: startDate,
          endDate: endDate,
          defaultStates: _manufacturingDefaultStates,
        );
      }

      final result = await listCallKw({
        'model': 'mrp.production',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'display_name',
            'state',
            'origin',
            'picking_type_id',
            'product_id',
            'product_qty',
            uomField,
            'priority',
            'user_id',
            dateField,
          ],
          'limit': limit,
          'offset': offset,
          'order': 'priority desc, $dateField asc, id asc',
        },
      });

      if (result is List) {
        return [
          for (final row in result.cast<Map<String, dynamic>>())
            Picking.fromProduction(
              row,
              dateField: dateField,
              uomField: uomField,
            ),
        ];
      }
      return [];
    } catch (e) {
      rethrow;
    }
  }

  /// Fetches a paginated list of `stock.picking` records for the given
  /// [pickingTypeId], applying optional state, date, and search filters.
  Future<List<Picking>> fetchPickings({
    required int pickingTypeId,
    int limit = 40,
    int offset = 0,
    String? searchQuery,
    List<String>? states,
    DateTime? startDate,
    DateTime? endDate,
    // See [fetchPickingsManufact]'s parameter of the same name.
    List<dynamic>? domainOverride,
  }) async {
    try {
      final List<dynamic> domain;
      if (domainOverride != null) {
        domain = List<dynamic>.from(domainOverride);
      } else {
        domain = [
          ['picking_type_id', '=', pickingTypeId],
        ];

        if (states != null && states.isNotEmpty) {
          if (states.length == 1) {
            domain.add(['state', '=', states.first]);
          } else {
            for (int i = 0; i < states.length - 1; i++) {
              domain.add('|');
            }
            for (final state in states) {
              domain.add(['state', '=', state]);
            }
          }
        } else {
          domain.add([
            'state',
            'in',
            ['assigned', 'confirmed', 'waiting', 'done', 'draft'],
          ]);
        }

        domain.addAll(_dateRange('scheduled_date', startDate, endDate));
      }

      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        domain.add(['name', 'ilike', searchQuery.trim()]);
      }

      final result = await OdooSessionManager.safeCallKw({
        'model': 'stock.picking',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'origin',
            'location_id',
            'location_dest_id',
            'partner_id',
            'picking_type_id',
            'state',
            'scheduled_date',
          ],
          'limit': limit,
          'offset': offset,
          'order': 'scheduled_date desc, id desc',
        },
      });

      if (result is List) {
        return result
            .cast<Map<String, dynamic>>()
            .map((e) => Picking.fromOdoo(e))
            .toList();
      }
      return [];
    } catch (e) {
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> _enrichWithCounts(
    List<Map<String, dynamic>> pickingTypes,
  ) async {
    try {
      // One count per type, asked for all at once rather than one after another:
      // the Operations screen is a loading state until the last is in, so waiting
      // for each round trip in turn only made it longer.
      return await Future.wait([
        for (final type in pickingTypes)
          () async {
            final typeId = type['id'] as int;
            final isManufacturing = type['code'] == 'mrp_operation';

            final result = await callKw(
              isManufacturing
                  ? {
                      'model': 'mrp.production',
                      'method': 'search_count',
                      'args': [
                        [
                          ['picking_type_id', '=', typeId],
                          [
                            'state',
                            'in',
                            ['draft', 'confirmed', 'progress', 'to_close'],
                          ],
                          ['reservation_state', '=', 'assigned'],
                        ],
                      ],
                    }
                  : {
                      'model': 'stock.picking',
                      'method': 'search_count',
                      'args': [
                        [
                          ['picking_type_id', '=', typeId],
                          ['state', '=', 'assigned'],
                        ],
                      ],
                    },
            );

            return <String, dynamic>{
              ...type,
              'count': result is int ? result : 0,
            };
          }(),
      ]);
    } catch (e) {
      return pickingTypes;
    }
  }

  /// The Odoo field a UI group-by choice actually groups on.
  ///
  /// The filter sheet's "Date" option is `'date'`, but neither
  /// `stock.picking` nor `mrp.production` has a field by that name — passing
  /// it straight to `read_group` raised for an unknown field, which the
  /// `catch` below turned into a silently empty group list. The real field is
  /// `scheduled_date`, grouped at day granularity via Odoo's `field:day`
  /// groupby syntax.
  String _odooGroupByField(String uiField) =>
      uiField == 'date' ? 'scheduled_date:day' : uiField;

  /// Returns a `read_group` summary of manufacturing order counts grouped by
  /// [groupByField], applying optional state and date filters.
  ///
  /// [groupByField] is `state`, `reservation_state`, `product_id`, or `date` —
  /// the order's scheduled start, by day, on whichever field this release keeps
  /// it in.
  Future<List<PickingGroup>> fetchGroupSummaryManu({
    required int pickingTypeId,
    required String groupByField,
    String? searchQuery,
    List<String>? states,
    List<String>? moState,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final compat = await OdooCompat.current();
    final domain = await _manufacturingDomain(
      pickingTypeId: pickingTypeId,
      searchQuery: searchQuery,
      states: states,
      moState: moState,
      startDate: startDate,
      endDate: endDate,
    );

    final odooField = groupByField == 'date'
        ? '${compat.moScheduledDateField}:day'
        : groupByField;
    final result = await listCallKw(
      _readGroupCall('mrp.production', domain, odooField, compat),
    );

    return _parseGroups(
      result,
      odooField: odooField,
      uiField: groupByField,
      fallbackDomain: domain,
    );
  }

  /// Returns a `read_group` summary of `stock.picking` counts grouped by
  /// [groupByField], applying optional state and date filters.
  Future<List<PickingGroup>> fetchGroupSummary({
    required int pickingTypeId,
    required String groupByField,
    String? searchQuery,
    List<String>? states,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final List<dynamic> domain = [
      ['picking_type_id', '=', pickingTypeId],
    ];

    if (states != null && states.isNotEmpty) {
      if (states.length == 1) {
        domain.add(['state', '=', states.first]);
      } else {
        for (int i = 0; i < states.length - 1; i++) {
          domain.add('|');
        }
        for (final state in states) {
          domain.add(['state', '=', state]);
        }
      }
    } else {
      domain.add([
        'state',
        'in',
        ['assigned', 'confirmed', 'waiting', 'done', 'draft'],
      ]);
    }

    domain.addAll(_dateRange('scheduled_date', startDate, endDate));

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      domain.add(['name', 'ilike', searchQuery.trim()]);
    }

    final odooField = _odooGroupByField(groupByField);
    final compat = await OdooCompat.current();
    final result = await OdooSessionManager.safeCallKw(
      _readGroupCall('stock.picking', domain, odooField, compat),
    );

    return _parseGroups(
      result,
      odooField: odooField,
      uiField: groupByField,
      fallbackDomain: domain,
    );
  }

  /// The call that counts [model]'s records per [odooField] under [domain] —
  /// `read_group` up to Odoo 19, `formatted_read_group` from 20 (see
  /// [OdooCompat.groupsViaFormattedReadGroup]).
  Map<String, dynamic> _readGroupCall(
    String model,
    List<dynamic> domain,
    String odooField,
    OdooCompat compat,
  ) {
    if (compat.groupsViaFormattedReadGroup) {
      return {
        'model': model,
        'method': 'formatted_read_group',
        'args': [domain],
        'kwargs': {
          'groupby': [odooField],
          'aggregates': ['__count'],
        },
      };
    }
    return {
      'model': model,
      'method': 'read_group',
      'args': [domain],
      'kwargs': {
        'fields': ['id'],
        'groupby': [odooField],
        // See [_parseGroups] for why this has to be false.
        'lazy': false,
      },
    };
  }

  /// Turns a `read_group` response into [PickingGroup]s.
  ///
  /// Each row's own `__domain` is kept and reused when the section is
  /// expanded, rather than rebuilt from the group's key — the latter is only
  /// straightforward for a `state` groupby, and silently wrong for anything
  /// else (see [_odooGroupByField]).
  List<PickingGroup> _parseGroups(
    dynamic result, {
    required String odooField,
    required String uiField,
    required List<dynamic> fallbackDomain,
  }) {
    final groups = <PickingGroup>[];
    if (result is! List) return groups;

    // Odoo 17/18/19's `read_group` only uses the literal key `__count` when
    // `lazy` is false or there is more than one groupby field
    // (`odoo/models.py`/`orm/models.py`: `f"{field}_count" if lazy and
    // len(groupby) == 1 else '__count'`) — with `lazy: true` and this call's
    // single groupby field it instead comes back as `<field>_count`, which
    // silently read as 0 here and showed every section with real records
    // under a "0 Items" header. Odoo 16 never uses `__count` at all: its
    // `read_group` always names the column `<field>_count`
    // (`odoo/models.py`'s `count_field = groupby_fields[0] + '_count'`,
    // unconditional on `lazy`). `<field>_count` uses the bare field name —
    // `scheduled_date`, not `scheduled_date:day` — so the granularity suffix
    // has to be stripped before building the fallback key.
    final bareField = odooField.split(':').first;
    final countField = '${bareField}_count';

    for (final group in result) {
      if (group is! Map) continue;
      final raw = _rawGroupValue(group, odooField);
      final count = (group['__count'] ?? group[countField] ?? 0) as int;
      // Up to 19 a row carries the whole domain (`__domain`); 20 only the
      // group's own part (`__extra_domain`), to be added to the search's.
      final extra = group['__extra_domain'];
      final domain =
          (group['__domain'] as List?)?.cast<dynamic>() ??
          (extra is List ? [...fallbackDomain, ...extra] : fallbackDomain);
      groups.add(
        PickingGroup(
          key: raw,
          label: switch (uiField) {
            'state' => pickingStateLabel(raw),
            'reservation_state' => productionReadinessLabel(raw),
            _ => raw,
          },
          count: count,
          domain: domain,
        ),
      );
    }
    return groups;
  }

  String _rawGroupValue(Map group, String odooField) {
    final value = group[odooField];
    if (value == null || value == false) {
      return 'Undefined';
    }
    if (value is List && value.length > 1) {
      return value[1].toString();
    }
    return value.toString();
  }

  /// Reads a single [PickingType] by its [id], or returns null on failure.
  Future<PickingType?> getPickingTypeById(int id) async {
    try {
      final result = await OdooSessionManager.safeCallKw({
        'model': 'stock.picking.type',
        'method': 'read',
        'args': [
          [id],
          [
            'id',
            'name',
            'display_name',
            'code',
            'sequence',
            'warehouse_id',
            'color',
            'default_location_src_id',
            'default_location_dest_id',
          ],
        ],
        'kwargs': {},
      });

      if (result is List && result.isNotEmpty) {
        final json = result[0] as Map<String, dynamic>;
        return PickingType.fromJson(json);
      }

      return null;
    } catch (e) {
      return null;
    }
  }

  /// Creates a new `stock.picking` for [pickingTypeId] and returns a map with
  /// `id` and `name`.
  ///
  /// Goes through the server's `action_open_new_picking` method when
  /// Enterprise `stock_barcode` provides it, and creates the record directly
  /// otherwise (see [_createPickingFromType]).
  Future<Map<String, dynamic>> createPickingViaAction({
    required int pickingTypeId,
  }) async {
    try {
      final compat = await OdooCompat.current();
      if (!compat.hasStockBarcode) {
        return await _createPickingFromType(pickingTypeId, compat);
      }

      final session = await OdooSessionManager.getCurrentSession();
      final userId = session?.userId ?? 2;

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.picking',
        'method': 'action_open_new_picking',
        'args': [],
        'kwargs': {
          'context': {
            'lang': 'en_US',
            'tz': 'UTC',
            'uid': userId,
            'active_model': 'stock.picking.type',
            'active_id': pickingTypeId,
            'active_ids': [pickingTypeId],
            'contact_display': 'partner_address',
            // No `default_company_id`: the transfer belongs to the company of
            // its operation type, which need not be the one selected here.
            'default_picking_type_id': pickingTypeId,
          },
        },
      });

      int? pickingId;

      if (result is Map) {
        final context = result['context'];
        if (context is Map && context.containsKey('active_id')) {
          final activeId = context['active_id'];
          if (activeId is int) {
            pickingId = activeId;
          } else if (activeId is String) {
            pickingId = int.tryParse(activeId);
          }
        }

        if (pickingId == null && result.containsKey('res_id')) {
          final resId = result['res_id'];
          if (resId is int) {
            pickingId = resId;
          } else if (resId is String) {
            pickingId = int.tryParse(resId);
          }
        }
      } else if (result is int) {
        pickingId = result;
      } else if (result is String) {
        pickingId = int.tryParse(result);
      } else if (result == false || result == null) {
        throw Exception(
          'Failed to create picking: action_open_new_picking returned false. '
          'This usually means required context parameters are missing.',
        );
      }

      if (pickingId == null) {
        throw Exception(
          'Failed to create picking: Invalid response from server',
        );
      }

      return {'id': pickingId, 'name': await _newPickingName(pickingId)};
    } catch (e) {
      rethrow;
    }
  }

  /// Community replacement for `action_open_new_picking`.
  ///
  /// Does what `stock_barcode`'s `_create_new_picking` does, identically on
  /// 16 through 19: an unassigned picking of [pickingTypeId] at the type's
  /// default locations. Where the type names none, Odoo's own
  /// `_compute_location_id` fills them in. Odoo 16 alone also marks the
  /// picking `immediate_transfer`, a field later releases dropped.
  Future<Map<String, dynamic>> _createPickingFromType(
    int pickingTypeId,
    OdooCompat compat,
  ) async {
    final types = await OdooSessionManager.callKwWithCompany({
      'model': 'stock.picking.type',
      'method': 'read',
      'args': [
        [pickingTypeId],
        ['default_location_src_id', 'default_location_dest_id'],
      ],
      'kwargs': const {},
    });
    final type = (types is List && types.isNotEmpty && types.first is Map)
        ? types.first as Map
        : const {};

    int? relationId(dynamic value) =>
        (value is List && value.isNotEmpty && value.first is int)
            ? value.first as int
            : null;
    final sourceId = relationId(type['default_location_src_id']);
    final destId = relationId(type['default_location_dest_id']);

    final created = await OdooSessionManager.callKwWithCompany({
      'model': 'stock.picking',
      'method': 'create',
      'args': [
        {
          'picking_type_id': pickingTypeId,
          'user_id': false,
          'location_id': ?sourceId,
          'location_dest_id': ?destId,
          if (compat.major < 17) 'immediate_transfer': true,
        },
      ],
      'kwargs': const {},
    });
    final pickingId = created is List ? created.first : created;
    if (pickingId is! int) {
      throw Exception('Failed to create picking: Invalid response from server');
    }

    return {'id': pickingId, 'name': await _newPickingName(pickingId)};
  }

  /// The reference of the transfer [pickingId], which was just created. It
  /// exists whether or not this can be read, so a failure only loses the name:
  /// reported as an error, it would have the operator create a second one.
  Future<String> _newPickingName(int pickingId) async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.picking',
        'method': 'read',
        'args': [
          [pickingId],
          ['name'],
        ],
        'kwargs': const {},
      });
      final name = rows is List && rows.isNotEmpty && rows.first is Map
          ? (rows.first as Map)['name']
          : null;
      if (name is String && name.isNotEmpty) return name;
    } catch (_) {
      // Shown under the placeholder until the transfer's screen has loaded.
    }
    return 'New Picking';
  }
}
