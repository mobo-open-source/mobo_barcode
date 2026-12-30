import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'secure_storage_service.dart';

/// Keeps Odoo session ids in platform secure storage.
///
/// A session id signs in without a password, so it is stored like one. Older
/// versions kept it in plain [SharedPreferences]; an id still found there is
/// moved on first read, so updating the app does not sign anyone out.
class SessionStore {
  const SessionStore._();

  static const String _currentKey = 'odoo_session_current';

  /// Where older versions kept the active session id.
  static const String _legacyPrefKey = 'sessionId';

  /// The last operation on the active id. They run one after another, so a
  /// session Odoo replaces twice in a row ends up under its newest id.
  static Future<void> _last = Future<void>.value();

  static Future<T> _inOrder<T>(Future<T> Function() action) {
    final result = _last.then((_) => action());
    _last = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// The active account's session id, or an empty string.
  static Future<String> current() => _inOrder(_readCurrent);

  static Future<String> _readCurrent() async {
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(_legacyPrefKey) ?? '';
    if (legacy.isEmpty) return _read(_currentKey);

    try {
      await SecureStorageService.instance.storePassword(_currentKey, legacy);
      await prefs.remove(_legacyPrefKey);
    } catch (_) {
      // Left where it is, and moved on a later read.
    }
    return legacy;
  }

  /// Stores [sessionId] as the active one; an empty id clears it.
  static Future<void> saveCurrent(String sessionId) => _inOrder(() async {
    if (sessionId.isEmpty) {
      await SecureStorageService.instance.deletePassword(_currentKey);
    } else {
      await SecureStorageService.instance.storePassword(_currentKey, sessionId);
    }
    await _removeLegacy();
  });

  /// Stores [sessionId] as the active one if [previousId] still is.
  static Future<void> replaceCurrent(String previousId, String sessionId) =>
      _inOrder(() async {
        if (await _readCurrent() != previousId) return;
        await SecureStorageService.instance.storePassword(
          _currentKey,
          sessionId,
        );
      });

  /// Forgets the active session id.
  static Future<void> clearCurrent() => saveCurrent('');

  static String _accountKey(String identity) => 'odoo_session_$identity';

  /// The session id of the saved account [identity], or an empty string.
  static Future<String> ofAccount(String identity) =>
      _read(_accountKey(identity));

  /// Stores [sessionId] for the saved account [identity].
  static Future<void> saveForAccount(String identity, String sessionId) =>
      SecureStorageService.instance.storePassword(
        _accountKey(identity),
        sessionId,
      );

  /// Forgets the session id of the saved account [identity].
  static Future<void> clearForAccount(String identity) =>
      SecureStorageService.instance.deletePassword(_accountKey(identity));

  /// An unreadable id counts as signed out: the user can sign in again.
  static Future<String> _read(String key) async {
    try {
      return await SecureStorageService.instance.getPassword(key) ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> _removeLegacy() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_legacyPrefKey);
  }
}
