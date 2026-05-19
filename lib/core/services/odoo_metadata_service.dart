import 'odoo_session_manager.dart';

/// Lightweight helper that probes Odoo model availability and caches results
/// in memory for the lifetime of the session.
class OdooMetadataService {
  static final Map<String, bool> _modelCache = {};

  /// Returns true if [model] exists in the current database and is accessible
  /// by the authenticated user.
  static Future<bool> hasModel(String model) async {
    if (_modelCache.containsKey(model)) return _modelCache[model] ?? false;
    try {
      final client = await OdooSessionManager.getClientEnsured();
      final res = await client.callKw({
        'model': 'ir.model',
        'method': 'search_count',
        'args': [
          [
            ['model', '=', model]
          ]
        ],
        'kwargs': const {},
      });
      final ok = (res is int ? res : 0) > 0;
      _modelCache[model] = ok;
      return ok;
    } catch (e) {
      try {
        final res = await OdooSessionManager.callKwWithCompany({
          'model': model,
          'method': 'fields_get',
          'args': [],
          'kwargs': {
            'attributes': ['string'],
          },
        });
        final ok = res is Map<String, dynamic> && res.isNotEmpty;
        _modelCache[model] = ok;
        return ok;
      } catch (e2) {
        _modelCache[model] = false;
        return false;
      }
    }
  }

  /// Clears cached model availability data, e.g. on logout or database switch.
  static void reset() {
    _modelCache.clear();
  }
}
