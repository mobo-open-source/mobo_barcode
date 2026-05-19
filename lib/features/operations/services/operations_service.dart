import '../../../core/services/odoo_session_manager.dart';
import '../models/picking_type_model.dart';
import '../models/picking_model.dart';

/// Provides Odoo RPC calls for warehouse operations: fetching picking types,
/// stock pickings, manufacturing orders, and related utility methods.
class OperationsService {
  /// Updates the `quantity_done` field on a `stock.move` record.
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

  /// Searches for internal stock locations whose names match [query].
  Future<List<Map<String, dynamic>>> fetchLocations(String query) async {
    final selected = await OdooSessionManager.getSelectedCompanyId();
    final result = await OdooSessionManager.callKwWithCompany({
      'model': 'stock.location',
      'method': 'search_read',
      'args': [
        [
          ['usage', 'in', ['internal']],
          ['company_id', 'in', [selected, false]],
          if (query.isNotEmpty) ['name', 'ilike', query],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'complete_name'],
        'limit': 20,
      },
    });

    return List<Map<String, dynamic>>.from(result);
  }

  /// Searches for scrap/virtual locations whose names match [query].
  Future<List<Map<String, dynamic>>> fetchScrapLocations(String query) async {
    final selected = await OdooSessionManager.getSelectedCompanyId();
    final result = await OdooSessionManager.callKwWithCompany({
      'model': 'stock.location',
      'method': 'search_read',
      'args': [
        [
          ['usage', '=', 'inventory'],
          ['company_id', 'in', [selected, false]],
          if (query.isNotEmpty) ['name', 'ilike', query],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'complete_name'],
        'limit': 20,
      },
    });

    return List<Map<String, dynamic>>.from(result);
  }

  /// Searches for products that match [query] and are among the given [ids].
  Future<List<Map<String, dynamic>>> fetchMOComponents(String query, List<int> ids) async {
    final result = await OdooSessionManager.callKwWithCompany({
      'model': 'product.product',
      'method': 'search_read',
      'args': [
        [
          if (ids.isNotEmpty) ['id', 'in', ids],
          if (query.isNotEmpty) ['name', 'ilike', query],
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'default_code'],
        'limit': 20,
      },
    });

    return List<Map<String, dynamic>>.from(result);
  }

  /// Creates a new `stock.move.line` with the given [serial] lot name.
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
          ['incoming', 'outgoing', 'internal', 'mrp_operation'],
        ],
      ];

      final pickingTypes = await OdooSessionManager.callKwWithCompany({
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
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'mrp.production',
        'method': 'button_mark_done',
        'args': [
          [moid],
        ],
        'kwargs': {},
      });

      return result != null;
    } catch (e) {
      rethrow;
    }
  }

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
      final List<dynamic> domain = [
        ['picking_type_id.id', '=', pickingTypeId],
      ];

      if (states != null && states.isNotEmpty) {
        domain.add(['state', 'in', states]);
      } else {
        domain.add([
          'state',
          'in',
          ['draft', 'confirmed', 'progress', 'to_close', 'done'],
        ]);
      }

      if (moState != null && moState.isNotEmpty) {
        if (moState.length == 1) {
          domain.add(['reservation_state', '=', moState.first]);
        } else {
          for (int i = 0; i < moState.length - 1; i++) {
            domain.add('|');
          }
          for (final state in moState) {
            domain.add(['reservation_state', '=', state]);
          }
        }
      }

      if (startDate != null) {
        domain.add(['date_start', '>=', startDate.toIso8601String()]);
      }
      if (endDate != null) {
        domain.add(['date_finished', '<=', endDate.toIso8601String()]);
      }

      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        domain.add(['name', 'ilike', searchQuery.trim()]);
      }

      final count = await OdooSessionManager.safeCallKw({
        'model': 'mrp.production',
        'method': 'search_count',
        'args': [
          [...domain],
        ],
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

      if (startDate != null) {
        domain.add(['scheduled_date', '=', startDate.toIso8601String()]);
      }
      if (endDate != null) {
        domain.add(['scheduled_date', '=', endDate.toIso8601String()]);
      }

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
  Future<List<Picking>> fetchPickingsManufact({
    required int pickingTypeId,
    int limit = 40,
    int offset = 0,
    String? searchQuery,
    List<String>? states,
    List<String>? moState,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final List<dynamic> domain = [
        ['picking_type_id.id', '=', pickingTypeId],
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
          ['draft', 'confirmed', 'progress', 'to_close', 'done'],
        ]);
      }

      if (moState != null && moState.isNotEmpty) {
        if (moState.length == 1) {
          domain.add(['reservation_state', '=', moState.first]);
        } else {
          for (int i = 0; i < moState.length - 1; i++) {
            domain.add('|');
          }
          for (final state in moState) {
            domain.add(['reservation_state', '=', state]);
          }
        }
      }

      if (startDate != null) {
        domain.add(['date_start', '>=', startDate.toIso8601String()]);
      }
      if (endDate != null) {
        domain.add(['date_finished', '<=', endDate.toIso8601String()]);
      }

      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        domain.add(['name', 'ilike', searchQuery.trim()]);
      }

      final result = await OdooSessionManager.safeCallKw({
        'model': 'mrp.production',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'limit': limit,
          'offset': offset,
          'order': 'date_start asc, id asc',
        },
      });

      int? parseMany2OneId(dynamic value) {
        if (value is int) return value;
        if (value is List && value.isNotEmpty) {
          final first = value.first;
          if (first is int) return first;
          if (first is String) {
            final parsed = int.tryParse(first);
            if (parsed != null) return parsed;
          }
        }
        return null;
      }

      if (result is List) {
        return result
            .cast<Map<String, dynamic>>()
            .map(
              (e) => Picking(
                id: e['id'],
                name: e['display_name'],
                state: (e['state'] is String) ? e['state'] as String : 'draft',
                origin: (e['origin'] is String)
                    ? (e['origin'] as String).trim()
                    : null,
                picking_type_id: parseMany2OneId(e['picking_type_id']),
                scheduledDate: (e['date_start'] is String)
                    ? DateTime.tryParse(e['date_start'] as String)
                    : null,
              ),
            )
            .toList();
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

      if (startDate != null) {
        domain.add(['scheduled_date', '>=', startDate.toIso8601String()]);
      }
      if (endDate != null) {
        domain.add(['scheduled_date', '<=', endDate.toIso8601String()]);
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
      final enriched = <Map<String, dynamic>>[];

      for (final type in pickingTypes) {
        final typeId = type['id'] as int;
        final code = type['code'];

        int count = 0;

        if (code == 'mrp_operation') {
          final result = await OdooSessionManager.callKwWithCompany({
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
          });

          count = result is int ? result : 0;
        } else {
          final result = await OdooSessionManager.callKwWithCompany({
            'model': 'stock.picking',
            'method': 'search_count',
            'args': [
              [
                ['picking_type_id', '=', typeId],
                ['state', '=', 'assigned'],
              ],
            ],
          });

          count = result is int ? result : 0;
        }

        enriched.add({...type, 'count': count});
      }

      return enriched;
    } catch (e) {
      return pickingTypes;
    }
  }

  /// Returns a `read_group` summary of manufacturing order counts grouped by
  /// [groupByField], applying optional state and date filters.
  Future<Map<String, int>> fetchGroupSummaryManu({
    required int pickingTypeId,
    required String groupByField,
    String? searchQuery,
    List<String>? states,
    List<String>? moState,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final List<dynamic> domain = [
        ['picking_type_id.id', '=', pickingTypeId],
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
      }
      if (moState != null && moState.isNotEmpty) {
        if (moState.length == 1) {
          domain.add(['reservation_state', '=', moState.first]);
        } else {
          for (int i = 0; i < moState.length - 1; i++) {
            domain.add('|');
          }
          for (final state in moState) {
            domain.add(['reservation_state', '=', state]);
          }
        }
      }

      if (startDate != null) {
        domain.add(['scheduled_date', '>=', startDate.toIso8601String()]);
      }
      if (endDate != null) {
        domain.add(['scheduled_date', '<=', endDate.toIso8601String()]);
      }

      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        domain.add(['name', 'ilike', searchQuery.trim()]);
      }

      final result = await OdooSessionManager.safeCallKw({
        'model': 'mrp.production',
        'method': 'read_group',
        'args': [domain],
        'kwargs': {
          'fields': ['id'],
          'groupby': [groupByField],
          'lazy': false,
        },
      });

      final groupSummary = <String, int>{};

      if (result is List) {
        for (final group in result) {
          if (group is Map) {
            final groupKey = _getGroupKey(group, groupByField);
            final count = (group['__count'] ?? 0) as int;
            groupSummary[groupKey] = count;
          }
        }
      }

      return groupSummary;
    } catch (e) {
      return {};
    }
  }

  /// Returns a `read_group` summary of `stock.picking` counts grouped by
  /// [groupByField], applying optional state and date filters.
  Future<Map<String, int>> fetchGroupSummary({
    required int pickingTypeId,
    required String groupByField,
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

      if (startDate != null) {
        domain.add(['scheduled_date', '>=', startDate.toIso8601String()]);
      }
      if (endDate != null) {
        domain.add(['scheduled_date', '<=', endDate.toIso8601String()]);
      }

      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        domain.add(['name', 'ilike', searchQuery.trim()]);
      }

      final result = await OdooSessionManager.safeCallKw({
        'model': 'stock.picking',
        'method': 'read_group',
        'args': [domain],
        'kwargs': {
          'fields': ['id'],
          'groupby': [groupByField],
          'lazy': false,
        },
      });

      final groupSummary = <String, int>{};

      if (result is List) {
        for (final group in result) {
          if (group is Map) {
            final groupKey = _getGroupKey(group, groupByField);
            final count = (group['__count'] ?? 0) as int;
            groupSummary[groupKey] = count;
          }
        }
      }

      return groupSummary;
    } catch (e) {
      return {};
    }
  }

  String _getGroupKey(Map group, String groupByField) {
    final value = group[groupByField];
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

  /// Creates a new `stock.picking` for [pickingTypeId] via the server's
  /// `action_open_new_picking` method and returns a map with `id` and `name`.
  Future<Map<String, dynamic>> createPickingViaAction({
    required int pickingTypeId,
  }) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final userId = session?.userId ?? 2;
      final companyId = session?.companyId ?? 1;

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
            'default_picking_type_id': pickingTypeId,
            'default_company_id': companyId,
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

      final pickingDetails = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.picking',
        'method': 'read',
        'args': [
          [pickingId],
        ],
        'kwargs': {
          'fields': ['id', 'name'],
        },
      });

      if (pickingDetails is List && pickingDetails.isNotEmpty) {
        final details = pickingDetails[0] as Map<String, dynamic>;
        return {'id': pickingId, 'name': details['name'] ?? 'New Picking'};
      }

      return {'id': pickingId, 'name': 'New Picking'};
    } catch (e) {
      rethrow;
    }
  }
}
