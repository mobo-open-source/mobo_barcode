import 'dart:async';

import 'package:odoo_rpc/odoo_rpc.dart';

/// Thrown when a sign-in reaches a database whose subscription has expired.
///
/// Raised by [OdooSessionManager.loginAndSaveSession] and
/// [OdooSessionManager.authenticate] right after Odoo accepts the password and
/// before anything is saved, so no session of the expired database is ever kept.
class DatabaseExpiredException implements Exception {
  const DatabaseExpiredException();

  /// What the user is told, on the sign-in screen and everywhere else.
  static const String message =
      'This database has expired. Please contact your administrator or '
      'Odoo to renew the subscription.';

  // The wording itself, so a screen that shows `e.toString()` reads properly.
  @override
  String toString() => message;
}

/// Whether the database behind a signed-in session has expired.
///
/// Odoo Enterprise's `web_enterprise` adds `expiration_date` to the session info
/// of every internal user (16 through 20); Community's `web` never sends it, so
/// a Community server is never reported as expired. The server only reveals it
/// to an authenticated user, which is why this runs after the password is
/// accepted rather than when the database is chosen.
class DatabaseExpiry {
  DatabaseExpiry._();

  /// How long the probe may take. A slow server must not hold the sign-in up.
  static const Duration _timeout = Duration(seconds: 10);

  static final RegExp _datePattern = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}):(\d{2}))?',
  );

  /// Whether the database [client] is signed in to has expired.
  ///
  /// Fails open: when the date cannot be read, the user is let in. Only a
  /// definite "expired" from the server turns anyone away, the same rule the
  /// app's other post-sign-in checks follow.
  ///
  /// Calls [client] directly rather than through
  /// [OdooSessionManager.callWithSession], which answers an auth-looking error
  /// by logging in again with the saved password — not something a probe about
  /// the database should ever trigger.
  static Future<bool> isExpired(OdooClient client) {
    return check(
      readSessionInfo: () =>
          client.callRPC('/web/session/get_session_info', 'call', const {}),
      readParameter: () => client.callKw({
        'model': 'ir.config_parameter',
        'method': 'get_param',
        'args': ['database.expiration_date'],
        'kwargs': const {},
      }),
    ).timeout(_timeout, onTimeout: () => false);
  }

  /// The check behind [isExpired], with the two reads passed in so a test can
  /// stand in for the server.
  ///
  /// [readSessionInfo] is asked first. [readParameter] — the same date, read
  /// straight from the system parameter, which only an administrator may do —
  /// is only tried when the session-info call itself threw. A session info
  /// that came back without the date (Community), with `false`, or as
  /// something other than a map is an answer, not a failure: not expired, and
  /// the parameter is left alone.
  static Future<bool> check({
    required Future<dynamic> Function() readSessionInfo,
    required Future<dynamic> Function() readParameter,
  }) async {
    try {
      final info = await readSessionInfo();
      return info is Map && hasExpired(info['expiration_date']);
    } catch (_) {
      // Unreadable: fall through to the parameter.
    }

    try {
      return hasExpired(await readParameter());
    } catch (_) {
      return false;
    }
  }

  /// Whether [expirationDate] — Odoo's `expiration_date`, a `YYYY-MM-DD` date
  /// or a `YYYY-MM-DD HH:MM:SS` datetime in UTC — is in the past.
  ///
  /// The same rule as the Odoo web client's expiration panel: the days left are
  /// rounded to the nearest whole day and the database counts as expired at 0
  /// or below. Anything that is not a date (a missing value, `false`, text
  /// that does not parse, a date that does not exist) is "not expired".
  static bool hasExpired(Object? expirationDate, {DateTime? now}) {
    if (expirationDate is! String) return false;

    final match = _datePattern.firstMatch(expirationDate);
    if (match == null) return false;

    final parts = [
      for (var i = 1; i <= 6; i++) int.tryParse(match.group(i) ?? '') ?? 0,
    ];
    final expiry = DateTime.utc(
      parts[0],
      parts[1],
      parts[2],
      parts[3],
      parts[4],
      parts[5],
    );

    // `DateTime.utc` rolls an impossible date over (February 30th becomes
    // March 2nd) instead of rejecting it, so a date that does not read back as
    // written was never a date.
    if (expiry.year != parts[0] ||
        expiry.month != parts[1] ||
        expiry.day != parts[2] ||
        expiry.hour != parts[3] ||
        expiry.minute != parts[4] ||
        expiry.second != parts[5]) {
      return false;
    }

    final daysLeft =
        expiry.difference((now ?? DateTime.now()).toUtc()).inSeconds / 86400;
    return daysLeft.round() <= 0;
  }
}
