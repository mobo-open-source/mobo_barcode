import '../../../core/services/odoo_session_manager.dart';
import '../model/product_model.dart';

/// Provides Odoo RPC calls for the example field-delay feature.
class ExampleFieldDelayService {
  /// Fetches a page of [Product] records from Odoo.
  static Future<List<Product>> fetchProducts({
    int limit = 40,
    int offset = 0,
  }) async {
    try {
      final result = await OdooSessionManager.safeCallKw({
        'model': 'res.users',
        'method': 'search_read',
        'args': [
          [
            ['is_storable', '=', true],
          ],
        ],
        'kwargs': {
          'fields': [],
          'limit': limit,
          'offset': offset,
          'order': 'name asc',
        },
      });

      if (result is List) {
        return result
            .map((json) => Product.fromOdoo(json as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      rethrow;
    }
  }
}
