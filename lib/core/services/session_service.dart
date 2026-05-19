import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/appsession.dart';
import 'odoo_session_manager.dart';
import 'secure_storage_service.dart';

/// Singleton service that owns the active [AppSessionData] and the list of
/// stored accounts. Extends [ChangeNotifier] so the UI can react to session
/// changes.
class SessionService extends ChangeNotifier {
  static final SessionService instance = SessionService._internal();

  factory SessionService() => instance;

  SessionService._internal();

  AppSessionData? _currentSession;
  bool _isInitialized = false;
  List<Map<String, dynamic>> _storedAccounts = [];

  /// The currently active Odoo session, or null when not logged in.
  AppSessionData? get currentSession => _currentSession;

  /// Whether [initialize] has completed at least once.
  bool get isInitialized => _isInitialized;

  /// True when a session is present in memory.
  bool get hasValidSession => _currentSession != null;

  /// The list of accounts the user has previously signed in with.
  List<Map<String, dynamic>> get storedAccounts => _storedAccounts;

  /// Loads the session from storage, registers callbacks on
  /// [OdooSessionManager], and migrates legacy passwords to secure storage.
  Future<void> initialize() async {
    if (_isInitialized) return;

    OdooSessionManager.setSessionCallbacks(
      onSessionUpdated: (sessionModel) {
        updateSession(sessionModel);
      },
      onSessionCleared: () {
        clearSession();
      },
    );

    _currentSession = await OdooSessionManager.getCurrentSession();
    await _loadStoredAccounts();
    await _migratePasswordsToSecureStorage();

    if (_currentSession != null) {
      await _autoStoreCurrentSession();
    }

    _isInitialized = true;
    notifyListeners();
  }

  /// Replaces the in-memory session with [newSession] and notifies listeners.
  void updateSession(AppSessionData newSession) {
    _currentSession = newSession;
    notifyListeners();
  }

  /// Clears the in-memory session and notifies listeners.
  void clearSession() {
    _currentSession = null;
    notifyListeners();
  }

  /// Logs out the current user by clearing the backend session, stored
  /// accounts, password cache, and in-memory state.
  Future<void> logout() async {
    try {
      await OdooSessionManager.logout();
      await _clearStoredAccountsData();
      await _clearPasswordCaches();
      clearSession();
    } catch (e, stackTrace) {
    }
  }

  Future<void> _loadStoredAccounts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedAccountsJson =
          prefs.getStringList('stored_accounts') ?? [];

      _storedAccounts = storedAccountsJson
          .map((json) {
            try {
              return Map<String, dynamic>.from(jsonDecode(json));
            } catch (_) {
              return null;
            }
          })
          .where((account) => account != null)
          .cast<Map<String, dynamic>>()
          .toList();

      await _cleanupDuplicateAccounts();
      notifyListeners();
    } catch (_) {
      _storedAccounts = [];
    }
  }

  Future<void> _autoStoreCurrentSession() async {
    if (_currentSession == null) return;

    final currentExists = _storedAccounts.any(
      (account) =>
          account['userId'] == _currentSession!.userId.toString() &&
          account['serverUrl'] == _currentSession!.serverUrl &&
          account['database'] == _currentSession!.database,
    );

    if (!currentExists) {
      await storeAccount(_currentSession!, '');
    }
  }

  Future<void> _cleanupDuplicateAccounts() async {
    final uniqueAccounts = <String, Map<String, dynamic>>{};

    for (final account in _storedAccounts) {
      final userId = account['userId']?.toString() ?? '';
      final serverUrl = account['serverUrl']?.toString() ?? '';
      final database = account['database']?.toString() ?? '';

      if (userId.isEmpty || serverUrl.isEmpty || database.isEmpty) continue;

      final key = '${userId}_${serverUrl}_$database';

      if (!uniqueAccounts.containsKey(key)) {
        uniqueAccounts[key] = account;
      } else {
        final existing = uniqueAccounts[key]!;
        final currentHasPassword =
            account['password']?.toString().isNotEmpty == true;
        final existingHasPassword =
            existing['password']?.toString().isNotEmpty == true;
        if (currentHasPassword && !existingHasPassword) {
          uniqueAccounts[key] = account;
        }
      }
    }

    final originalCount = _storedAccounts.length;
    _storedAccounts = uniqueAccounts.values.toList();

    if (_storedAccounts.length != originalCount) {
      await _saveStoredAccountsWithRetry();
    }
  }

  /// Persists [session] to the stored-accounts list, optionally marking it as
  /// the current account. Also stores [password] in secure storage.
  Future<void> storeAccount(
    AppSessionData session,
    String password, {
    bool markAsCurrent = true,
  }) async {
    try {
      String? imageBase64;
      String userDisplayName = session.userLogin;

      try {
        final client = await OdooSessionManager.getClient();
        if (client != null && session.userId != null) {
          final userDetails = await client.callKw({
            'model': 'res.users',
            'method': 'read',
            'args': [
              [session.userId],
              ['name', 'image_1920'],
            ],
            'kwargs': {},
          });

          if (userDetails is List && userDetails.isNotEmpty) {
            final user = userDetails.first as Map;
            final n = user['name'];
            if (n != null && n != false) {
              userDisplayName = n.toString();
            }
            final img = user['image_1920'];
            if (img != null && img != false) {
              imageBase64 = img.toString();
            }
          }
        }
      } catch (_) {}

      final accountData = {
        'id': session.userId.toString(),
        'name': userDisplayName,
        'email': session.userLogin,
        'url': session.serverUrl.trim(),
        'database': session.database,
        'username': session.userLogin,
        'isCurrent': markAsCurrent,
        'lastLogin': DateTime.now().toIso8601String(),
        'imageBase64':
            imageBase64?.isNotEmpty == true ? imageBase64 : null,
        'userId': session.userId.toString(),
        'userName': userDisplayName,
        'serverUrl': session.serverUrl,
        'sessionId': session.sessionId,
      };

      if (markAsCurrent) {
        for (var account in _storedAccounts) {
          account['isCurrent'] = false;
        }
      }

      final existingIndex = _storedAccounts.indexWhere(
        (account) =>
            account['id'] == accountData['id'] &&
            account['url'] == accountData['url'] &&
            account['database'] == accountData['database'],
      );

      if (existingIndex != -1) {
        _storedAccounts[existingIndex] = accountData;
      } else {
        _storedAccounts.insert(0, accountData);
      }

      await _saveStoredAccountsWithRetry();

      if (password.isNotEmpty) {
        await _storePasswordWithMultiplePatterns(session, password);
      }

      notifyListeners();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> _storePasswordWithMultiplePatterns(
    AppSessionData session,
    String password,
  ) async {
    if (password.isEmpty) return;
    try {
      final secureStorage = SecureStorageService.instance;
      await secureStorage.storePassword(
        'password_${session.userId}_${session.database}',
        password,
      );
      await secureStorage.storePassword(
        'password_${session.userLogin}_${session.database}',
        password,
      );
    } catch (_) {}
  }

  /// Tries multiple key patterns to retrieve the password for [accountData]
  /// from secure storage. Returns null if none are found.
  Future<String?> retrievePasswordWithMultiplePatterns(
    Map<String, dynamic> accountData,
  ) async {
    try {
      final secureStorage = SecureStorageService.instance;
      final userId = accountData['id'] ?? accountData['userId'];
      final username = accountData['username'] ?? accountData['email'];
      final database = accountData['database'];

      final passwordKeys = [
        'password_${userId}_$database',
        'password_${username}_$database',
      ];

      for (final key in passwordKeys) {
        final password = await secureStorage.getPassword(key);
        if (password != null && password.isNotEmpty) return password;
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveStoredAccountsWithRetry() async {
    const maxRetries = 3;
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final updatedAccountsJson =
            _storedAccounts.map((account) => jsonEncode(account)).toList();
        await prefs.setStringList('stored_accounts', updatedAccountsJson);
        return;
      } catch (_) {
        if (attempt < maxRetries) {
          await Future.delayed(Duration(milliseconds: 100 * attempt));
        }
      }
    }
  }

  /// Removes the account at [accountIndex] from the stored list.
  Future<void> removeStoredAccount(int accountIndex) async {
    if (accountIndex < 0 || accountIndex >= _storedAccounts.length) return;
    _storedAccounts.removeAt(accountIndex);
    await _saveStoredAccountsWithRetry();
    notifyListeners();
  }

  /// Switches the active session to [newSession] without a full
  /// re-authentication round-trip.
  Future<bool> updateSessionDirectly(AppSessionData newSession) async {
    try {
      _currentSession = newSession;
      await OdooSessionManager.updateSession(newSession);
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Switches to [newSession] by delegating to [updateSessionDirectly].
  Future<bool> switchToAccount(AppSessionData newSession) async {
    return await updateSessionDirectly(newSession);
  }

  /// Stores [password] for the current session using multiple key patterns.
  Future<void> updateAccountCredentials(
    String username,
    String password,
  ) async {
    if (_currentSession != null) {
      await _storePasswordWithMultiplePatterns(_currentSession!, password);
    }
  }

  Future<void> _clearStoredAccountsData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('stored_accounts');
      _storedAccounts = [];
    } catch (_) {}
  }

  Future<void> _clearPasswordCaches() async {
    try {
      await SecureStorageService.instance.clearAll();
    } catch (_) {}
  }

  Future<void> _migratePasswordsToSecureStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('passwords_migrated') == true) return;

      final secureStorage = SecureStorageService.instance;
      final allKeys = prefs.getKeys();
      for (final key in allKeys) {
        if (key.startsWith('password_')) {
          final password = prefs.getString(key);
          if (password != null && password.isNotEmpty) {
            await secureStorage.storePassword(key, password);
            await prefs.remove(key);
          }
        }
      }

      await prefs.setBool('passwords_migrated', true);
    } catch (_) {}
  }
}
