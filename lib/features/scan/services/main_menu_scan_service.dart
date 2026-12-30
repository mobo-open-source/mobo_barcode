import 'package:flutter/foundation.dart';

import '../../../core/odoo/barcode_nomenclature.dart';
import '../../../core/odoo/barcode_parser.dart';
import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../count/services/barcode_scan_resolver.dart';
import '../../operations/services/operations_service.dart';
import '../../../core/services/odoo_access.dart';

/// Decides what a barcode scanned on the main scan screen opens, without
/// Enterprise `stock_barcode`.
///
/// Stands in for the module's `/stock_barcode/scan_from_main_menu` controller,
/// and answers in the same shape — `{'action': {...}}` or `{'warning': '...'}`
/// — so the screen that reads the answer is the same whichever edition
/// produced it. It tries the same things in the same order as the controller
/// (`main_menu`, identical on 16 through 19):
///
///  0. a batch transfer, by its name — opened;
///  1. a transfer, by its reference — opened;
///  2. an operation type, by barcode — a new transfer of that type, opened;
///  3. a location, by barcode, on a multi-location database — a new internal
///     transfer out of it, opened;
///  4. a product, by barcode — its stock;
///  5. a lot, by name — Odoo's own form or list of lots, which the scan screen
///     opens as the lot's details;
///  6. a package, by name, when packages are enabled — Odoo's package form,
///     which the scan screen opens as the package's details.
///
/// The controller also recognises (on 20) contacts, but only to open Odoo's own
/// list of their transfers, which this app has no screen for; those fall
/// through to the "nothing found" warning instead.
///
/// Where the controller compares the raw scan, this runs the barcode through
/// the company's nomenclature first (alias, weighted products, GS1), the same
/// way every scan inside a transfer already does. That is a superset: a plain
/// barcode behaves exactly as it does there.
class MainMenuScanService {
  MainMenuScanService._();

  /// Sends every RPC; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// Answers "is the user in this group?" instead of asking the server; set by
  /// tests that run the scan against a fake one.
  @visibleForTesting
  static Future<bool> Function(String group)? groupOverride;

  /// GS1 element types that say what a label identifies. `dest_location` is
  /// Odoo's name for what the parser calls `location_dest`.
  static const _identifying = {
    'product',
    'package',
    'location',
    'location_dest',
    'dest_location',
  };

  /// Resolves [barcode] to an Odoo-shaped `{'action': ...}` / `{'warning': ...}`
  /// map. Throws only for a failed RPC the caller should report.
  static Future<Map<String, dynamic>> resolve(String barcode) async {
    final nomenclature = await BarcodeNomenclatureService.current();
    final parser = BarcodeParser(nomenclature: nomenclature);

    List<ParsedBarcodeElement> elements;
    try {
      elements = parser.parse(barcode);
    } catch (_) {
      elements = const [];
    }

    // What the label says it is, if it says. `lookup` is the value to search
    // for: the decoded element for GS1, the rewritten code for an alias.
    var lookup = barcode;
    String? type;
    if (parser.isGs1) {
      for (final element in elements.reversed) {
        if (_identifying.contains(element.type)) {
          type = element.type == 'dest_location'
              ? 'location_dest'
              : element.type;
          lookup = element.stringValue;
          break;
        }
      }
    } else if (elements.length == 1) {
      final only = elements.first;
      if (only.type == 'alias') {
        lookup = only.code;
      } else if (only.type == 'weight' || only.type == 'price') {
        type = 'product';
      }
    }

    if (type == null) {
      final batchId = await _batchId(lookup);
      if (batchId != null) return batchAction(batchId);

      final pickingId = await _firstId('stock.picking', [
        ['name', '=', lookup],
      ]);
      if (pickingId != null) return pickingAction(pickingId);

      // A manufacturing order, by its reference — and the Manufacturing
      // operation's own barcode, which starts a new one. `stock_barcode_mrp`
      // asks for both ahead of everything else; they have to be told apart from
      // a transfer here, or the operation type below would make a transfer out
      // of a manufacturing type.
      final productionId = await _productionId(lookup);
      if (productionId != null) return productionAction(productionId);

      final allowedCompanies =
          await OdooSessionManager.getSelectedAllowedCompanyIds();
      final productionTypeId = await _productionTypeId(
        lookup,
        allowedCompanies,
      );
      if (productionTypeId != null) {
        return newProductionAction(productionTypeId);
      }

      final pickingTypeId = await _firstId('stock.picking.type', [
        ['barcode', '=', lookup],
        [
          'company_id',
          'in',
          [false, ...allowedCompanies],
        ],
      ]);
      if (pickingTypeId != null) {
        final created = await OperationsService().createPickingViaAction(
          pickingTypeId: pickingTypeId,
        );
        return pickingAction(created['id'] as int);
      }
    }

    final multiLocations = await _hasGroup('stock.group_stock_multi_locations');
    if (multiLocations &&
        (type == null || type == 'location' || type == 'location_dest')) {
      final internal = await _newInternalPicking(lookup);
      if (internal != null) return internal;
    }

    if (type == null || type == 'product') {
      final scan = await BarcodeScanResolver.resolve(barcode);
      final productId = scan.product?['id'];
      if (productId is int) return productStockAction(productId);
    }

    // A lot, by name. After the product, as in the controller, so a barcode
    // that is both opens the product.
    if (type == null) {
      final lot = await _lotAction(lookup);
      if (lot != null) return lot;
    }

    // A package, by name. After the lot, as in the controller, and only when
    // the database tracks packages (`stock.group_tracking_lot`).
    if (type == null || type == 'package') {
      final package = await _packageAction(lookup);
      if (package != null) return package;
    }

    return {
      'warning': multiLocations
          ? 'No picking or location or product corresponding to barcode $barcode'
          : 'No picking or product corresponding to barcode $barcode',
    };
  }

  /// What to tell the operator when the server recognised [barcode] but
  /// answered with an [action] this app has no screen for.
  ///
  /// The server's answer to a barcode it understands is an action, not a
  /// message, so there is no sentence of its own to pass on; this says what it
  /// did recognise, from the action. Without it every such scan read "Unknown
  /// barcode", which is the opposite of what happened: a package (Odoo 16 to
  /// 20) answers with the package form, and on Odoo 20 a contact answers with
  /// the list of that contact's pending transfers.
  static String unsupportedActionMessage(
    Map<dynamic, dynamic> action,
    String barcode,
  ) {
    final scanned = barcode.length > 40
        ? '${barcode.substring(0, 40)}…'
        : barcode;
    final model = action['res_model'];

    if (isPackageModel(model)) {
      // Only reached when the answer names no package to open.
      return '$scanned is a package, but it could not be opened.';
    }
    if (model == 'stock.picking') {
      // `display_name` is the contact's name, set by Odoo 20's contact scan.
      final contact = _text(action['display_name']);
      return contact != null
          ? '$contact has pending transfers, but this app cannot list a '
                "contact's transfers yet. Scan a transfer's reference instead."
          : '$scanned opens a list of transfers, which this app cannot show. '
                "Scan a transfer's reference instead.";
    }

    final what = _text(action['name']) ?? _text(model);
    return what == null
        ? 'The server recognised $scanned, but this app cannot open it.'
        : 'The server recognised $scanned as "$what", but this app cannot '
              'open it.';
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  /// The name Odoo shows for [model] record [id], or null when unreadable.
  static Future<String?> recordName(String model, int id) async {
    try {
      final rows = await callKw({
        'model': model,
        'method': 'read',
        'args': [
          [id],
          ['display_name'],
        ],
        'kwargs': const {},
      });
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        final name = (rows.first as Map)['display_name'];
        if (name is String && name.isNotEmpty) return name;
      }
    } catch (_) {
      // The page then opens without its title.
    }
    return null;
  }

  /// The action `stock_barcode` returns for opening transfer [id]: the barcode
  /// client action, carrying the transfer's id.
  @visibleForTesting
  static Map<String, dynamic> pickingAction(int id) => {
    'action': {
      'type': 'ir.actions.client',
      'tag': 'stock_barcode_client_action',
      'res_model': 'stock.picking',
      'context': {'active_id': id},
    },
  };

  /// The action `stock_barcode` returns for opening batch transfer [id]: the
  /// same client action as for a picking, naming the batch model.
  @visibleForTesting
  static Map<String, dynamic> batchAction(int id) => {
    'action': {
      'type': 'ir.actions.client',
      'tag': 'stock_barcode_client_action',
      'res_model': 'stock.picking.batch',
      'context': {'active_id': id},
    },
  };

  /// The action `stock_barcode_mrp` returns for opening manufacturing order [id]
  /// (`action_open_barcode_client_action`): the same client action as for a
  /// transfer, naming `mrp.production`, so the scan screen has to look at the
  /// model to tell them apart.
  @visibleForTesting
  static Map<String, dynamic> productionAction(int id) => {
    'action': {
      'type': 'ir.actions.client',
      'tag': 'stock_barcode_client_action',
      'res_model': 'mrp.production',
      'target': 'fullscreen',
      'context': {'active_id': id},
    },
  };

  /// The action `stock_barcode_mrp` returns for the barcode of a manufacturing
  /// operation type (`_get_new_production_client_action`): the same action with
  /// no order yet, only the type the new one is for.
  @visibleForTesting
  static Map<String, dynamic> newProductionAction(int pickingTypeId) => {
    'action': {
      'type': 'ir.actions.client',
      'tag': 'stock_barcode_client_action',
      'res_model': 'mrp.production',
      'target': 'fullscreen',
      'context': {'default_picking_type_id': pickingTypeId},
    },
  };

  /// What a manufacturing [action] points at: the order to open, or — when it
  /// is the action for a new one — the operation type to start it under.
  /// Both come from the action's context, wherever the action was made.
  static ({int? orderId, int? pickingTypeId}) productionTarget(
    Map<dynamic, dynamic> action,
  ) {
    final context = action['context'];
    int? id(Object? value) =>
        value is int ? value : int.tryParse(value?.toString() ?? '');
    return context is Map
        ? (
            orderId: id(context['active_id']),
            pickingTypeId: id(context['default_picking_type_id']),
          )
        : (orderId: null, pickingTypeId: null);
  }

  /// What the manufacturing screen needs to know about order [id] before it can
  /// open — its reference, state and operation type — or null when it cannot be
  /// read.
  static Future<ProductionRef?> productionOf(int id) async {
    try {
      final rows = await callKw({
        'model': 'mrp.production',
        'method': 'read',
        'args': [
          [id],
          ['name', 'state', 'picking_type_id'],
        ],
        'kwargs': const {},
      });
      if (rows is! List || rows.isEmpty || rows.first is! Map) return null;
      final row = rows.first as Map;
      final type = row['picking_type_id'];
      return ProductionRef(
        name: _text(row['name']),
        state: _text(row['state']) ?? '',
        pickingTypeId: type is List && type.isNotEmpty && type.first is int
            ? type.first as int
            : (type is int ? type : null),
      );
    } catch (_) {
      return null;
    }
  }

  /// The action `stock_barcode` returns for a product barcode: the product's
  /// quants.
  @visibleForTesting
  static Map<String, dynamic> productStockAction(int productId) => {
    'action': {
      'type': 'ir.actions.act_window',
      'res_model': 'stock.quant',
      'domain': [
        ['product_id', '=', productId],
      ],
    },
  };

  /// The action `stock_barcode` returns for a lot barcode (`_try_open_lot`):
  /// the lot's own form when one lot has that name, a list of them when several
  /// do. Null when no lot is named [name].
  ///
  /// A lot name is only unique per product, so several can match.
  static Future<Map<String, dynamic>?> _lotAction(String name) async {
    final rows = await callKw({
      'model': 'stock.lot',
      'method': 'search_read',
      'args': [
        [
          ['name', '=', name],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'display_name'],
      },
    });
    if (rows is! List) return null;
    final ids = [
      for (final row in rows.whereType<Map>())
        if (row['id'] is int) row['id'] as int,
    ];
    if (ids.isEmpty) return null;
    return lotAction(ids);
  }

  /// The action `stock_barcode` returns for a package barcode
  /// (`_try_open_package`): the package's own form. Null when packages are not
  /// enabled for the user or none is named [name].
  static Future<Map<String, dynamic>?> _packageAction(String name) async {
    if (!await _hasGroup('stock.group_tracking_lot')) return null;
    final compat = await OdooCompat.current();
    final rows = await callKw({
      'model': compat.packageModel,
      'method': 'search',
      'args': [
        [
          ['name', '=', name],
        ],
      ],
      'kwargs': const {'limit': 1},
    });
    if (rows is! List || rows.isEmpty || rows.first is! int) return null;
    return packageAction(compat.packageModel, rows.first as int);
  }

  /// The package form `stock_barcode` answers a package scan with. The model is
  /// `stock.quant.package` up to Odoo 18 and `stock.package` from 19.
  @visibleForTesting
  static Map<String, dynamic> packageAction(String model, int id) => {
    'action': {
      'type': 'ir.actions.act_window',
      'res_model': model,
      'res_id': id,
      'context': {'active_id': id},
    },
  };

  /// The package a package answer (see [packageAction]) is about, or null when
  /// it names none. Odoo's own answer carries it as `res_id` and again as
  /// `context.active_id`.
  static int? packageIdOfAction(Map<dynamic, dynamic> action) {
    final resId = action['res_id'];
    if (resId is int) return resId;
    final context = action['context'];
    final active = context is Map ? context['active_id'] : null;
    return active is int ? active : null;
  }

  /// Whether [model] is the package model of any release.
  static bool isPackageModel(Object? model) =>
      model == 'stock.quant.package' || model == 'stock.package';

  /// A lot's form for one id, a list of lots for several — the two shapes
  /// `stock_barcode` answers a lot scan with.
  @visibleForTesting
  static Map<String, dynamic> lotAction(List<int> ids) => {
    'action': {
      'type': 'ir.actions.act_window',
      'res_model': 'stock.lot',
      if (ids.length == 1)
        'res_id': ids.single
      else
        'domain': [
          ['id', 'in', ids],
        ],
    },
  };

  /// Ids of the lots a lot answer names, in the order Odoo gave them.
  ///
  /// Reads every shape the server answers a lot scan with: a form on one lot
  /// (`res_id`, Odoo 18 to 20), a list of lots (`id in`, 20 and [lotAction]),
  /// and Odoo 17's stock lines of the lot, a `stock.quant` list filtered by
  /// `lot_id`.
  static List<int> _lotIdsOf(Map<dynamic, dynamic> action) {
    final ids = <int>[];
    final resId = action['res_id'];
    if (resId is int) {
      ids.add(resId);
    } else if (action['domain'] is List) {
      for (final leaf in action['domain'] as List) {
        if (leaf is List &&
            leaf.length >= 3 &&
            (leaf[0] == 'id' || leaf[0] == 'lot_id')) {
          final value = leaf[2];
          if (value is List) ids.addAll(value.whereType<int>());
          if (value is int) ids.add(value);
        }
      }
    }
    return ids;
  }

  /// The product a lot action (see [lotAction]) is about — the first lot's when
  /// there are several — or null when it cannot be read.
  static Future<int?> productOfLotAction(Map<dynamic, dynamic> action) async {
    final ids = _lotIdsOf(action);
    if (ids.isEmpty) return null;

    try {
      final rows = await callKw({
        'model': 'stock.lot',
        'method': 'read',
        'args': [
          ids,
          ['product_id'],
        ],
        'kwargs': const {},
      });
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        final product = (rows.first as Map)['product_id'];
        if (product is List && product.isNotEmpty && product.first is int) {
          return product.first as int;
        }
        if (product is int) return product;
      }
    } catch (_) {
      // Read as a lot of an unknown product.
    }
    return null;
  }

  /// The lot a lot answer is about, with its product, or null when it cannot
  /// be read. With several lots of the same name it is the first with a
  /// product: a lot name is only unique per product, and this app lists one
  /// product's stock at a time.
  ///
  /// What the product listing needs to show that lot's lines alone rather than
  /// the product's whole stock.
  static Future<LotScope?> lotScopeOfAction(
    Map<dynamic, dynamic> action,
  ) async {
    final ids = _lotIdsOf(action);
    if (ids.isEmpty) return null;

    try {
      final rows = await callKw({
        'model': 'stock.lot',
        'method': 'read',
        'args': [
          ids,
          ['name', 'product_id'],
        ],
        'kwargs': const {},
      });
      if (rows is! List) return null;
      for (final row in rows.whereType<Map>()) {
        final lotId = row['id'];
        final product = row['product_id'];
        final productId = product is List && product.isNotEmpty
            ? product.first
            : product;
        if (lotId is int && productId is int) {
          final name = row['name'];
          return LotScope(
            lotId: lotId,
            productId: productId,
            name: name is String && name.isNotEmpty ? name : null,
          );
        }
      }
    } catch (_) {
      // Read as no such lot.
    }
    return null;
  }

  /// A new internal transfer out of the internal location carrying [barcode],
  /// up to the outermost internal location above it — what `stock_barcode`
  /// opens for a location scan. Null when no internal location has that
  /// barcode; a warning map when it does but no internal operation type
  /// exists.
  static Future<Map<String, dynamic>?> _newInternalPicking(
    String barcode,
  ) async {
    final companyId = await OdooSessionManager.getSelectedCompanyId();
    final locations = await callKw({
      'model': 'stock.location',
      'method': 'search_read',
      'args': [
        [
          ['barcode', '=', barcode],
          ['usage', '=', 'internal'],
          if (companyId != null) ['company_id', '=', companyId],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'warehouse_id', 'parent_path'],
        'limit': 1,
      },
    });
    if (locations is! List || locations.isEmpty) return null;
    final location = locations.first as Map;
    final locationId = location['id'] as int;

    final types = await callKw({
      'model': 'stock.picking.type',
      'method': 'search_read',
      'args': [
        [
          ['code', '=', 'internal'],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'warehouse_id'],
      },
    });
    final warehouse = location['warehouse_id'];
    final warehouseId = (warehouse is List && warehouse.isNotEmpty)
        ? warehouse.first
        : null;
    final candidates = [
      for (final type in (types as List).whereType<Map>())
        if (warehouseId == null ||
            (type['warehouse_id'] is List &&
                (type['warehouse_id'] as List).first == warehouseId))
          type,
    ];
    if (candidates.isEmpty) {
      return {
        'warning':
            'No internal operation type. Please configure one in '
            'warehouse settings.',
      };
    }

    final ancestorIds = ancestorsOf(location['parent_path']);
    var destId = locationId;
    if (ancestorIds.isNotEmpty) {
      final usages = await callKw({
        'model': 'stock.location',
        'method': 'read',
        'args': [
          ancestorIds,
          ['usage'],
        ],
        'kwargs': const {},
      });
      destId = outermostInternal(locationId, ancestorIds, {
        for (final row in (usages as List).whereType<Map>())
          row['id'] as int: row['usage'] as String?,
      });
    }

    final created = await callKw({
      'model': 'stock.picking',
      'method': 'create',
      'args': [
        {
          'picking_type_id': candidates.first['id'],
          'user_id': false,
          'location_id': locationId,
          'location_dest_id': destId,
        },
      ],
      'kwargs': const {},
    });
    final pickingId = created is List ? created.first : created;
    if (pickingId is! int) return null;

    await callKw({
      'model': 'stock.picking',
      'method': 'action_confirm',
      'args': [
        [pickingId],
      ],
      'kwargs': const {},
    });
    return pickingAction(pickingId);
  }

  /// Ids of a location's parents, nearest first, from its `parent_path`
  /// (`"1/7/22/"` for location 22 under 7 under 1 gives `[7, 1]`).
  @visibleForTesting
  static List<int> ancestorsOf(Object? parentPath) {
    if (parentPath is! String) return const [];
    final ids = parentPath
        .split('/')
        .map(int.tryParse)
        .whereType<int>()
        .toList();
    if (ids.length < 2) return const [];
    return ids.sublist(0, ids.length - 1).reversed.toList();
  }

  /// Climbs from [locationId] through [ancestors] (nearest first) for as long
  /// as each is an internal location, and returns where it stopped.
  @visibleForTesting
  static int outermostInternal(
    int locationId,
    List<int> ancestors,
    Map<int, String?> usageById,
  ) {
    var reached = locationId;
    for (final id in ancestors) {
      if (usageById[id] != 'internal') break;
      reached = id;
    }
    return reached;
  }

  /// The batch transfer named [name], or null when there is none or the server
  /// has no batch transfers at all.
  ///
  /// Asked on every release. Enterprise opens a batch from the main menu on 16
  /// to 19 through `stock_barcode_picking_batch` and on 20 through
  /// `stock_barcode` itself, and the batch screen here works the same on all of
  /// them. It is not gated on a group, whose name changed between releases
  /// (`group_stock_picking_wave` up to 17), and a database without the batch
  /// module has no `stock.picking.batch` to search, which reads as "no batch".
  static Future<int?> _batchId(String name) async {
    try {
      return await _firstId('stock.picking.batch', [
        ['name', '=', name],
      ]);
    } catch (_) {
      return null;
    }
  }

  /// The manufacturing order referenced [name], or null when there is none or
  /// the server has no manufacturing at all (no `mrp.production` to search, or
  /// no access to it), which reads as "not an order".
  static Future<int?> _productionId(String name) async {
    try {
      return await _firstId('mrp.production', [
        ['name', '=', name],
      ]);
    } catch (_) {
      return null;
    }
  }

  /// The manufacturing operation type whose barcode is [barcode], as
  /// `stock_barcode_mrp` (`_try_create_production`) looks it up.
  static Future<int?> _productionTypeId(
    String barcode,
    List<int> allowedCompanies,
  ) async {
    try {
      return await _firstId('stock.picking.type', [
        ['barcode', '=', barcode],
        ['code', '=', 'mrp_operation'],
        [
          'company_id',
          'in',
          [false, ...allowedCompanies],
        ],
      ]);
    } catch (_) {
      return null;
    }
  }

  static Future<int?> _firstId(String model, List<dynamic> domain) async {
    final rows = await callKw({
      'model': model,
      'method': 'search',
      'args': [domain],
      'kwargs': const {'limit': 1},
    });
    return (rows is List && rows.isNotEmpty && rows.first is int)
        ? rows.first as int
        : null;
  }

  /// Whether the signed-in user is in [group]. `has_group` on the caller's own
  /// id is allowed on every release (see `BarcodeAccessService`); any failure
  /// reads as "no".
  static Future<bool> _hasGroup(String group) async {
    final answer = groupOverride;
    if (answer != null) return answer(group);
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final userId = session?.userId;
      if (userId == null) return false;
      return await OdooAccess.hasGroup(userId, group, call: callKw) == true;
    } catch (_) {
      return false;
    }
  }
}

/// A manufacturing order, as far as opening its screen needs it.
class ProductionRef {
  const ProductionRef({this.name, required this.state, this.pickingTypeId});

  /// The order's reference (`WH/MO/00011`).
  final String? name;

  final String state;

  /// The operation type the order belongs to.
  final int? pickingTypeId;
}

/// A scanned lot, resolved to what the product listing needs to show only that
/// lot's stock lines.
class LotScope {
  const LotScope({required this.lotId, required this.productId, this.name});

  final int lotId;
  final int productId;

  /// The lot's name as Odoo has it, for the page's heading.
  final String? name;
}
