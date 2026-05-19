
import '../../core/services/odoo_session_manager.dart';

/// Provides static methods for fetching stock locations from Odoo.
class LocationService {
  /// Fetch internal locations for the current company
  /// Optionally filter by a search term found in name or complete_name
  /// If [parentLocationId] is provided (picking mode), filters to locations within that parent
  static Future<List<Map<String, dynamic>>> fetchInternalLocations({
    required int companyId,
    String? search,
    int limit = 100,
    int? parentLocationId,
  }) async {
    try {
      final List<dynamic> domain = [];

      if (parentLocationId != null) {
        domain.add(['id', 'child_of', parentLocationId]);
      } else {
        domain.add([
          'usage',
          'in',
          ['internal', 'transit'],
        ]);
      }

      if (search != null && search.trim().isNotEmpty) {
        domain.addAll([
          '|',
          ['name', 'ilike', search.trim()],
          ['complete_name', 'ilike', search.trim()],
        ]);
      }

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.location',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': ['id', 'name', 'complete_name', 'location_id', 'usage'],
          'limit': limit,
          'order': 'complete_name asc',
        },
        'context': {
          'company_id': companyId,
          'allowed_company_ids': [companyId],
          if (parentLocationId == null) 'inventory_mode': true,
        },
      });

      if (result is List) {
        return result.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (e) {
      rethrow;
    }
  }
}
