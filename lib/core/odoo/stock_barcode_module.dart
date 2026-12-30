import '../services/odoo_session_manager.dart';

/// Tells whether the connected server has the Enterprise `stock_barcode`
/// module, which decides between two ways of doing every barcode operation:
/// the module's own controllers and model methods, or plain Community RPC
/// (`search_read`, `create`, the `stock.return.picking` wizard, …).
///
/// Probes for the module's own transient model, `stock_barcode.cancel.operation`
/// — present on 16 through 19 and defined nowhere else — rather than reading
/// `ir.module.module`, which only `base.group_system` can read: a regular
/// stock user would always fail that probe and be misread as "not installed".
/// `fields_get` needs no access rights, and a transient model needs none
/// either, so every internal user gets the true answer.
///
/// An installed answer holds for the (server, database) pair. A "not
/// installed" answer is trusted for [_negativeTtl] only, because a failed
/// probe (offline, server hiccup) looks the same as a Community server and
/// must not pin an Enterprise server to the slower Community path for the
/// whole session. Whichever way it goes the app keeps working — the Community
/// path is plain RPC and runs on Enterprise too.
class StockBarcodeModule {
  StockBarcodeModule._();

  static const Duration _negativeTtl = Duration(minutes: 1);

  /// Longest the probe may hold up the call that asked for [OdooCompat]; a
  /// stalled answer is treated like a failed one.
  static const Duration _probeTimeout = Duration(seconds: 8);

  static final Map<String, _Probe> _probes = {};
  static final Map<String, Future<bool>> _inFlight = {};

  /// Whether `stock_barcode` is installed on the currently connected server.
  ///
  /// Never throws.
  static Future<bool> isInstalled() async {
    final key = await _identity();
    // Nobody is signed in, so there is no server to ask.
    if (key == null) return false;

    final known = _probes[key];
    if (known != null && known.isFresh) return known.installed;

    final inFlight = _inFlight[key];
    if (inFlight != null) return inFlight;

    final future = _probe().then((installed) {
      _probes[key] = _Probe(installed);
      return installed;
    }).whenComplete(() {
      // A block, not `=> remove(key)`: `remove` returns this very future, and
      // `whenComplete` waits on whatever future its callback returns.
      _inFlight.remove(key);
    });

    _inFlight[key] = future;
    return future;
  }

  /// Forgets every answer. Call when the account changes or the user signs
  /// out — the identity key already separates servers, this only drops answers
  /// that can no longer be asked for.
  static void reset() {
    _probes.clear();
    _inFlight.clear();
  }

  static Future<bool> _probe() async {
    try {
      final fields = await OdooSessionManager.callKwWithCompany({
        'model': 'stock_barcode.cancel.operation',
        'method': 'fields_get',
        'args': const [],
        'kwargs': const {
          'attributes': ['string'],
        },
      }).timeout(_probeTimeout);
      return fields is Map && fields.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// `serverUrl|database` of the signed-in account, or null when there is none.
  static Future<String?> _identity() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return null;
      return '${session.serverUrl}|${session.database}';
    } catch (_) {
      return null;
    }
  }
}

/// An answer to whether the Barcode module is installed, and when it was
/// given.
class _Probe {
  _Probe(this.installed) : _at = DateTime.now();

  final bool installed;
  final DateTime _at;

  bool get isFresh =>
      installed ||
      DateTime.now().difference(_at) < StockBarcodeModule._negativeTtl;
}
