import 'package:flutter/foundation.dart';

import '../models/appsession.dart';
import '../services/odoo_session_manager.dart';

/// Resolves the major version of the connected Odoo server.
///
/// The app supports Odoo 16 through 20, which rename fields and methods between
/// releases. Every version-dependent decision must go through [OdooCompat]
/// rather than inspecting version strings inline — string checks such as
/// `serverVersion.contains("17")` silently misclassify every other release.
///
/// Deliberately holds **no cache of its own**. The version is read from the
/// current session on every call, and [OdooSessionManager.getCurrentSession]
/// returns an in-memory value that every login, add-account, switch-account and
/// refresh path replaces. A process-wide cache would survive an account switch
/// and hand the new server the previous server's field names. The one thing
/// remembered, per account and in memory only, is the answer to "is a server
/// that reports 19 really 20?" — see [effectiveMajor].
class OdooVersion {
  OdooVersion._();

  /// Oldest and newest releases this app knows how to talk to.
  static const int minSupported = 16;
  static const int maxSupported = 20;

  /// Used only when no session records a version, which in practice means
  /// "called before any login completed".
  static const int fallbackMajor = 18;

  /// Parses the major version from an Odoo `server_version` string.
  ///
  /// Handles the shapes Odoo actually reports: `16.0`, `16.0+e`,
  /// `17.0-20240101`, and the SaaS form `saas~16.3`. Returns `null` for an
  /// empty, absent, or unparseable value — including the literal `'null'`,
  /// which older builds of this app persisted.
  static int? parseMajor(String? raw) {
    if (raw == null || raw.isEmpty || raw == 'null') return null;
    // `saas~16.3` must yield 16, so take the first run of digits.
    final match = RegExp(r'(\d+)').firstMatch(raw);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    if (major == null || major <= 0) return null;
    return major;
  }

  /// Single-flight discovery, scoped to one session identity so it is retried
  /// after an account switch but at most once per account.
  static String? _discoveryKey;
  static Future<int>? _discovery;

  /// Identity of the connected account: a different server, database, or user
  /// means a possibly different Odoo version.
  static String _identityOf(AppSessionData s) =>
      '${s.serverUrl}|${s.database}|${s.odooSession.userId}';

  /// Major version of the currently connected server, e.g. `16`.
  ///
  /// Reads the session's recorded `version`, then the version the Odoo client
  /// reported for that session. If neither is usable — which happens for
  /// sessions stored by builds that did not record it — the version is asked of
  /// the server once and written back onto the session.
  static Future<int> major() async {
    AppSessionData? session;
    try {
      session = await OdooSessionManager.getCurrentSession();
    } catch (_) {
      return _unknown();
    }
    if (session == null) return _unknown();

    final reported = parseMajor(session.version) ??
        parseMajor(session.odooSession.serverVersion) ??
        await _discover(session);
    return effectiveMajor(reported, identity: _identityOf(session));
  }

  /// The release whose field names the server actually has, given the number it
  /// [reported].
  ///
  /// Odoo reports a development build under the *previous* release's number:
  /// the Odoo 20 source tree carries `version_info = (19, 5, 0, ALPHA, 1)`, and
  /// says `19.5` until it is released as 20.0. The 20 renames — `uom_id` in
  /// place of `product_uom_id` / `product_uom` on `stock.quant`,
  /// `stock.move.line` and `stock.move`, the scrap and return rework — are
  /// already in it, so reading the number alone treats it as 19 and every
  /// request that names a 19 field fails with "Invalid field 'product_uom_id'
  /// on 'stock.quant'".
  ///
  /// So a server that reports 19 is asked which it is: `stock.move` has `uom_id`
  /// from 20 on and `product_uom` before. `fields_get` needs no access rights,
  /// so every user gets the true answer. A failed probe says nothing and is not
  /// remembered — the number stands and the next call asks again. Any other
  /// reported number is believed as it is.
  @visibleForTesting
  static Future<int> effectiveMajor(
    int reported, {
    required String identity,
  }) async {
    if (reported != 19) return reported;

    final known = _probed[identity];
    if (known != null) return known;

    final inFlight = _probing[identity];
    if (inFlight != null) return inFlight;

    final future = _probeNineteen().then((isTwenty) {
      if (isTwenty == null) return reported;
      return _probed[identity] = isTwenty ? 20 : 19;
    }).whenComplete(() {
      // A block, not `=> remove(...)`: `remove` returns this very future, and
      // `whenComplete` waits on whatever its callback returns.
      _probing.remove(identity);
    });
    _probing[identity] = future;
    return future;
  }

  /// Sends the probe; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) probeCall =
      OdooSessionManager.safeCallKwWithoutCompany;

  /// Per account, so switching to another server asks again. Held in memory
  /// only: the same address can serve a different release after a restart.
  static final Map<String, int> _probed = {};
  static final Map<String, Future<int>> _probing = {};

  /// True when `stock.move` has `uom_id` (Odoo 20), false when it does not
  /// (19), null when the server could not be asked.
  static Future<bool?> _probeNineteen() async {
    try {
      final fields = await probeCall({
        'model': 'stock.move',
        'method': 'fields_get',
        'args': [
          ['uom_id'],
          ['type'],
        ],
        'kwargs': const {},
      });
      if (fields is! Map) return null;
      return fields.containsKey('uom_id');
    } catch (_) {
      return null;
    }
  }

  /// Asks the server for `base`'s version, at most once per account.
  static Future<int> _discover(AppSessionData session) {
    final key = _identityOf(session);
    final inFlight = _discovery;
    if (inFlight != null && _discoveryKey == key) return inFlight;

    final future = _queryServerVersion(session);
    _discoveryKey = key;
    _discovery = future;
    // Cleared once it settles, so this only ever deduplicates *concurrent*
    // callers. A probe that failed writes nothing back onto the session, and
    // holding its completed future here would hand every later caller the
    // fallback for the rest of the session — on a 19 server that silently
    // misroutes every phone write — instead of retrying on the next call.
    future.whenComplete(() {
      if (identical(_discovery, future)) {
        _discovery = null;
        _discoveryKey = null;
      }
    });
    return future;
  }

  static Future<int> _queryServerVersion(AppSessionData session) async {
    try {
      final client = await OdooSessionManager.getClientEnsured();
      final result = await client.callKw({
        'model': 'ir.module.module',
        'method': 'search_read',
        'args': [
          [
            ['name', '=', 'base'],
          ],
          ['latest_version'],
        ],
        'kwargs': {'limit': 1},
      });

      final rows = result as List;
      if (rows.isNotEmpty) {
        // `base` reports e.g. '16.0.1.3', so the leading number is the release.
        final raw = (rows.first as Map)['latest_version'];
        final parsed = parseMajor(raw is String ? raw : null);
        if (parsed != null) {
          // Write it back so later calls read it straight off the session.
          await OdooSessionManager.updateSession(
            session.copyWith(version: '$parsed.0'),
          );
          return parsed;
        }
      }
    } catch (_) {
      // fall through to the documented default
    }
    return _unknown();
  }

  static int _unknown() {
    return fallbackMajor;
  }

  /// Drops any in-flight discovery. Call on logout or account switch.
  ///
  /// The resolved version itself lives on the session (written back by
  /// [_queryServerVersion]), not in a process-wide cache here, so switching
  /// accounts already gets a fresh answer from the new session's own fields —
  /// this only guards against a probe started for the *previous* account
  /// still being in flight when the switch happens.
  static void reset() {
    _discoveryKey = null;
    _discovery = null;
    _probed.clear();
    _probing.clear();
  }
}
