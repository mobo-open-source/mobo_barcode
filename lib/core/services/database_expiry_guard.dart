import 'package:flutter/material.dart';

import '../../features/login/pages/server_setup_screen.dart';
import '../const/keys/global_keys.dart';
import '../odoo/database_expiry.dart';
import '../routing/page_transition.dart';
import 'odoo_session_manager.dart';

/// Signs the user out when the database behind the session they are already
/// using has expired.
///
/// The sign-in, add-account and switch-account paths refuse an expired database
/// up front. This covers the other way in: a session that was valid when it was
/// made and whose database has expired since. [AppEntry] runs the same check on
/// every app start; this one is for the app coming back to the foreground, which
/// is when a session left open for days is most likely to have expired.
class DatabaseExpiryGuard {
  DatabaseExpiryGuard._();

  /// Coming back to the foreground can fire several times in a row (a
  /// permission dialog, the camera). One answer from the server is good for
  /// this long.
  static const Duration _minimumGap = Duration(seconds: 30);

  static bool _running = false;
  static DateTime? _lastStarted;

  /// Whether anybody is signed in. Replaceable in tests.
  @visibleForTesting
  static Future<bool> Function() isSignedIn = _isSignedIn;

  /// Whether the signed-in session's database has expired. Replaceable in
  /// tests.
  @visibleForTesting
  static Future<bool> Function() check = _check;

  /// What happens once it has. Replaceable in tests.
  @visibleForTesting
  static Future<void> Function() signOut = _signOut;

  /// The clock the [_minimumGap] is measured on. Replaceable in tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Forgets the last check and any run in progress, and puts every hook back,
  /// for tests.
  @visibleForTesting
  static void reset() {
    _running = false;
    _lastStarted = null;
    isSignedIn = _isSignedIn;
    check = _check;
    signOut = _signOut;
    now = DateTime.now;
  }

  static Future<bool> _isSignedIn() => OdooSessionManager.isSessionValid();

  static Future<bool> _check() async {
    final asked = await OdooSessionManager.getCurrentSession();
    final client = await OdooSessionManager.getClientEnsured();
    if (!await DatabaseExpiry.isExpired(client)) return false;
    // The answer is about the account that was in use when it was asked for;
    // the user may have switched to another meanwhile.
    final now = await OdooSessionManager.getCurrentSession();
    return asked != null &&
        now != null &&
        now.serverUrl == asked.serverUrl &&
        now.database == asked.database &&
        now.userId == asked.userId;
  }

  /// Ends the current session and lands on the server setup screen, saying why.
  ///
  /// Only the current account is signed out — the same as when a sign-in fails
  /// the module or access check, and not [SessionService.logout], which wipes
  /// every saved account — so any other account the user added stays where it
  /// is.
  static Future<void> _signOut() async {
    await OdooSessionManager.logout();

    final navigator = navigatorKey.currentState;
    final context = navigatorKey.currentContext;
    if (navigator == null || context == null || !context.mounted) return;

    navigator.pushAndRemoveUntil(
      dynamicRoute(
        context,
        const ServerSetupScreen(initialError: DatabaseExpiredException.message),
      ),
      (route) => false,
    );
  }

  /// Checks the signed-in session when the app comes back to the foreground
  /// and, if its database has expired, signs out and returns to the server
  /// setup screen, saying why there.
  ///
  /// Does nothing when nobody is signed in, when a check is already running, or
  /// when the last one started less than 30 seconds ago ([ignoreRecentCheck]
  /// skips that last rule). Like the checks at sign-in it lets the user stay
  /// when the date cannot be read, so a flaky connection never logs anyone out.
  static Future<void> onAppResumed({bool ignoreRecentCheck = false}) async {
    if (_running) return;
    _running = true;
    try {
      if (!await isSignedIn()) return;

      final started = now();
      final last = _lastStarted;
      if (!ignoreRecentCheck &&
          last != null &&
          started.difference(last) < _minimumGap) {
        return;
      }
      _lastStarted = started;

      if (await check()) await signOut();
    } catch (_) {
      // Fails open: nothing here is worth interrupting someone for.
    } finally {
      _running = false;
    }
  }
}
