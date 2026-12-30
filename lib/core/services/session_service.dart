import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/appsession.dart';
import 'odoo_session_manager.dart';
import 'secure_storage_service.dart';
import 'session_store.dart';
import '../utils/base64_utils.dart';

/// Singleton service that owns the active [AppSessionData] and the list of
/// stored accounts. Extends [ChangeNotifier] so the UI can react to session
/// changes.
class SessionService extends ChangeNotifier {
  bool _disposed = false;

  /// Notifies listeners unless this object has already been disposed.
  ///
  /// Async work can outlive the widget that owns this notifier; calling
  /// [notifyListeners] after dispose throws, so notifications go through here.
  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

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
      onSessionRotated: _rememberRotatedSession,
    );

    _currentSession = await OdooSessionManager.getCurrentSession();
    await _loadStoredAccounts();
    await _migratePasswordsToSecureStorage();

    if (_currentSession != null) {
      await _autoStoreCurrentSession();
    }

    _isInitialized = true;
    _safeNotify();
  }

  /// Replaces the in-memory session with [newSession] and notifies listeners.
  void updateSession(AppSessionData newSession) {
    _currentSession = newSession;
    _safeNotify();
  }

  /// Clears the in-memory session and notifies listeners.
  void clearSession() {
    _currentSession = null;
    _safeNotify();
  }

  /// Puts the id Odoo rotated a session to wherever [previousId] is kept: the
  /// active session here, and the saved accounts, so a later switch back
  /// resumes a live session.
  ///
  /// Saved without notifying: the account has not changed, so nothing has to
  /// reload.
  Future<void> _rememberRotatedSession(
    String previousId,
    OdooSession live,
  ) async {
    final current = _currentSession;
    if (current != null && current.sessionId == previousId) {
      _currentSession = current.copyWith(
        odooSession: current.odooSession.updateSessionId(live.id),
      );
    }
    var changed = false;
    for (final account in _storedAccounts) {
      if (account['sessionId'] != previousId) continue;
      // The id in `session` is not read back; this one is.
      account['sessionId'] = live.id;
      changed = true;
    }
    if (changed) await _saveStoredAccountsWithRetry();
  }

  /// Logs out the current user by clearing the backend session, stored
  /// accounts, password cache, and in-memory state.
  ///
  /// Every session the device forgets is ended on the server too: the active
  /// one by [OdooSessionManager.logout] (under its current id), and each other
  /// saved account's here. With nothing left on the phone that could reach
  /// them, they would otherwise stay live in Odoo's Devices list. The server
  /// calls are fired without waiting, so a slow server never holds up the
  /// sign-out.
  Future<void> logout() async {
    final ending = <({String serverUrl, String sessionId})>[
      for (final account in _storedAccounts)
        if (!isCurrentAccount(account)) _serverSessionOf(account),
    ];
    try {
      await OdooSessionManager.logout();
    } catch (_) {
      // Whatever could not be removed, the rest below still has to go: a
      // sign-out that stopped here would leave every saved password behind.
    }
    await _clearStoredAccountsData();
    await _clearPasswordCaches();
    clearSession();
    for (final session in ending) {
      unawaited(
        OdooSessionManager.endServerSession(
          serverUrl: session.serverUrl,
          sessionId: session.sessionId,
        ),
      );
    }
  }

  static ({String serverUrl, String sessionId}) _serverSessionOf(
    Map<String, dynamic> account,
  ) => (
    serverUrl: (account['serverUrl'] ?? account['url'])?.toString().trim() ?? '',
    sessionId: account['sessionId']?.toString() ?? '',
  );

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

      await _loadAccountSessionIds();
      await _cleanupDuplicateAccounts();
      _safeNotify();
    } catch (_) {
      _storedAccounts = [];
    }
  }

  /// Fills in each saved account's session id from secure storage. A list
  /// written by a version that kept the ids in it is saved again without them,
  /// once all of them have been moved.
  Future<void> _loadAccountSessionIds() async {
    var hadPlainIds = false;
    for (final account in _storedAccounts) {
      if (account['sessionId']?.toString().isNotEmpty == true) {
        hadPlainIds = true;
        continue;
      }
      final identity = _identityOf(account);
      if (identity == null) continue;
      account['sessionId'] = await SessionStore.ofAccount(identity);
    }
    if (hadPlainIds && await _storeAccountSessionIds()) {
      await _saveStoredAccountsWithRetry();
    }
  }

  /// Writes the saved accounts' session ids to secure storage, and returns
  /// whether every one of them got there.
  Future<bool> _storeAccountSessionIds() async {
    var allStored = true;
    for (final account in _storedAccounts) {
      final identity = _identityOf(account);
      final sessionId = account['sessionId']?.toString() ?? '';
      if (identity == null || sessionId.isEmpty) continue;
      try {
        await SessionStore.saveForAccount(identity, sessionId);
      } catch (_) {
        // This account asks for its password after the next start.
        allStored = false;
      }
    }
    return allStored;
  }

  /// The saved accounts as they go to plain storage: without the session ids,
  /// which are written to secure storage first. An account that cannot be told
  /// apart from another keeps none, and asks for its password instead.
  Future<List<String>> _encodeStoredAccounts() async {
    await _storeAccountSessionIds();
    return [
      for (final account in _storedAccounts)
        jsonEncode({
          ...account,
          'session': _withoutSessionId(account['session']),
        }..remove('sessionId')),
    ];
  }

  /// A saved `session` payload with its id left out.
  static String? _withoutSessionId(Object? payload) {
    if (payload is! String || payload.isEmpty) return null;
    try {
      final decoded = jsonDecode(payload);
      return decoded is Map ? jsonEncode({...decoded, 'id': ''}) : null;
    } on FormatException {
      return null;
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
        if (client != null) {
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
            imageBase64 = binaryFieldBase64(user['image_1920']);
          }
        }
      } catch (_) {
        // The login name stands in for the name and picture.
      }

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
        // Odoo may have replaced it since [session] was read.
        'sessionId': OdooSessionManager.latestSessionId(session.sessionId),
        // Everything below is what lets a later switch-to reconstruct a full
        // OdooSession from this stored record and try the saved cookie
        // directly (see [SessionService.buildSessionFromStoredAccount]),
        // instead of always re-authenticating with the password — which for
        // a 2FA account means redoing the whole TOTP flow on every switch.
        'partnerId': session.odooSession.partnerId,
        'companyId': session.odooSession.companyId,
        'selectedCompanyId': session.selectedCompanyId,
        'allowedCompanyIds': session.allowedCompanyIds,
        'userLang': session.odooSession.userLang,
        'userTz': session.odooSession.userTz,
        'isSystem': session.odooSession.isSystem,
        'serverVersion': session.odooSession.serverVersion,
        // The whole session, so switching back to this account restores it
        // exactly — including the allowed-company list with its names, which
        // the flat fields above cannot carry and which
        // [buildSessionFromStoredAccount] therefore used to rebuild as empty.
        'session': AppSessionData.sessionJsonWithoutId(session.odooSession),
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

      _safeNotify();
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
      // Server-scoped, so two accounts that share a login (or a user id, or
      // even a database name) on different servers cannot overwrite each
      // other's password — which the two keys below can and do.
      await secureStorage.storePassword(
        AppSessionData.passwordKey(
          serverUrl: session.serverUrl,
          database: session.database,
          userLogin: session.userLogin,
        ),
        password,
      );
      await secureStorage.storePassword(
        'password_${session.userId}_${session.database}',
        password,
      );
      await secureStorage.storePassword(
        'password_${session.userLogin}_${session.database}',
        password,
      );
    } catch (_) {
      // Only means the password is asked for on the next switch.
    }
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
      final serverUrl =
          accountData['serverUrl']?.toString() ?? accountData['url']?.toString();

      final passwordKeys = [
        // Tried first: the only key that cannot belong to a different
        // account. The rest are kept for records written before it existed.
        if (serverUrl != null && database != null && username != null)
          AppSessionData.passwordKey(
            serverUrl: serverUrl,
            database: database.toString(),
            userLogin: username.toString(),
          ),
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

  /// Rebuilds an [AppSessionData] straight from a stored-account record —
  /// no RPC call, no password check; [password] may be empty. Returns null
  /// when the record predates
  /// the extra fields this needs (session/company/user metadata added
  /// alongside `sessionId`) or the session id is missing, so the caller can
  /// fall back to a real re-authentication for those older entries.
  ///
  /// This is what lets [switchToAccount] try the account's saved cookie
  /// directly instead of always re-authenticating with the password — which
  /// for a 2FA account would mean redoing the WebView TOTP flow on every
  /// switch even though the session it already has may still be perfectly
  /// valid.
  AppSessionData? buildSessionFromStoredAccount(
    Map<String, dynamic> account,
    String password,
  ) {
    try {
      final sessionId = account['sessionId']?.toString();
      final userLogin =
          account['username']?.toString() ?? account['userName']?.toString();
      final database = account['database']?.toString();
      final serverUrl = account['serverUrl']?.toString();
      final userId = int.tryParse(account['userId']?.toString() ?? '');

      if (sessionId == null ||
          sessionId.isEmpty ||
          userLogin == null ||
          userLogin.isEmpty ||
          database == null ||
          database.isEmpty ||
          serverUrl == null ||
          serverUrl.isEmpty ||
          userId == null) {
        return null;
      }

      final partnerId = int.tryParse(account['partnerId']?.toString() ?? '') ?? 0;
      final companyId = int.tryParse(account['companyId']?.toString() ?? '') ?? 0;
      final selectedCompanyId =
          int.tryParse(account['selectedCompanyId']?.toString() ?? '');
      final allowedCompanyIds = (account['allowedCompanyIds'] as List?)
              ?.map((e) => int.tryParse(e.toString()) ?? -1)
              .where((e) => e > 0)
              .toList() ??
          const <int>[];
      final userLang = account['userLang']?.toString() ?? 'en_US';
      final userTz = account['userTz']?.toString() ?? 'UTC';
      final isSystem = account['isSystem'] == true;
      final serverVersion = account['serverVersion']?.toString() ?? '';

      // Prefer the full stored payload; the flat fields below are the
      // fallback for records written before it was added, and cannot carry
      // the allowed-company list at all.
      final odooSession = _restoreStoredSession(
            account['session'],
            userId: userId,
            database: database,
            sessionId: sessionId,
          ) ??
          OdooSession(
            id: sessionId,
            userId: userId,
            partnerId: partnerId,
            companyId: companyId,
            allowedCompanies: const [],
            userLogin: userLogin,
            userName: account['userName']?.toString() ??
                account['name']?.toString() ??
                userLogin,
            userLang: userLang,
            userTz: userTz,
            isSystem: isSystem,
            dbName: database,
            serverVersion: serverVersion,
          );

      return AppSessionData(
        odooSession: odooSession,
        password: password,
        serverUrl: serverUrl,
        database: database,
        selectedCompanyId: selectedCompanyId,
        allowedCompanyIds: allowedCompanyIds,
      );
    } catch (_) {
      return null;
    }
  }

  /// Rebuilds a stored account's [OdooSession] from its saved payload, or
  /// null when the record predates it, cannot be parsed, or names a different
  /// account than the record's own flat fields — the same identity guard
  /// [AppSessionData.fromPrefs] applies, and for the same reason.
  static OdooSession? _restoreStoredSession(
    Object? raw, {
    required int userId,
    required String database,
    required String sessionId,
  }) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final restored = OdooSession.fromJson(Map<String, dynamic>.from(decoded));
      if (restored.userId != userId || restored.dbName != database) return null;
      return restored.id == sessionId
          ? restored
          : restored.updateSessionId(sessionId);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveStoredAccountsWithRetry() async {
    const maxRetries = 3;
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(
          'stored_accounts',
          await _encodeStoredAccounts(),
        );
        return;
      } catch (_) {
        if (attempt < maxRetries) {
          await Future.delayed(Duration(milliseconds: 100 * attempt));
        }
      }
    }
  }

  /// Brings the saved copy of [session]'s account up to date with the profile
  /// that was just read from the server.
  ///
  /// The account switcher lists accounts from this saved copy — name and photo
  /// are written once, when the account is stored — so a profile edit made
  /// afterwards never reached it: switch to another account and the one just
  /// edited showed its old name and picture.
  ///
  /// [name] is applied when it is a non-empty string. The photo is touched only
  /// when [updateImage] is true, and then [imageBase64] null means the photo
  /// was removed; leaving [updateImage] false says nothing about it, for a read
  /// that did not ask for the image.
  ///
  /// Saves and notifies only when something actually differs, and does nothing
  /// when no saved account matches (not stored yet, or not initialised).
  Future<void> updateAccountProfile(
    AppSessionData session, {
    String? name,
    String? imageBase64,
    bool updateImage = false,
  }) async {
    final index = _storedAccounts.indexWhere(
      (account) =>
          account['id']?.toString() == session.userId.toString() &&
          account['url']?.toString().trim() == session.serverUrl.trim() &&
          account['database']?.toString() == session.database,
    );
    if (index == -1) return;

    final account = _storedAccounts[index];
    var changed = false;

    if (name != null && name.isNotEmpty && account['userName'] != name) {
      account['name'] = name;
      account['userName'] = name;
      changed = true;
    }

    if (updateImage) {
      final image = imageBase64?.isNotEmpty == true ? imageBase64 : null;
      if (account['imageBase64'] != image) {
        account['imageBase64'] = image;
        changed = true;
      }
    }

    if (!changed) return;
    await _saveStoredAccountsWithRetry();
    _safeNotify();
  }

  /// The identity of a saved account: which user, on which server, in which
  /// database. All three are needed — Odoo's administrator is user 2 on every
  /// server, so a user id alone points at a different account on each.
  ///
  /// The server is compared without surrounding spaces or trailing slashes, the
  /// way [AppSessionData.passwordKey] does, and may be stored as `serverUrl` or
  /// as the older `url`. Null for a record missing any part, which cannot be
  /// told apart from another.
  static String? _identityOf(Map<String, dynamic> account) {
    final userId = (account['userId'] ?? account['id'])?.toString() ?? '';
    final server = (account['serverUrl'] ?? account['url'])
            ?.toString()
            .trim()
            .replaceAll(RegExp(r'/+$'), '') ??
        '';
    final database = account['database']?.toString() ?? '';
    if (userId.isEmpty || server.isEmpty || database.isEmpty) return null;
    return '${userId}_${server}_$database';
  }

  /// Whether [account] is the account that is signed in right now — the same
  /// user, on the same server, in the same database.
  bool isCurrentAccount(Map<String, dynamic> account) {
    final current = _currentSession;
    final identity = _identityOf(account);
    if (current == null || identity == null) return false;
    return identity ==
        _identityOf({
          'userId': current.userId,
          'serverUrl': current.serverUrl,
          'database': current.database,
        });
  }

  /// Removes [account] from the saved accounts, and forgets its saved password.
  ///
  /// Returns true only when the account is really gone: removed from the list
  /// *and* from what is saved on the device, checked by reading it back. False
  /// when it could not be removed, in which case the list is left as it was —
  /// so the screen never says "removed" about an account that will be back the
  /// next time the app starts.
  ///
  /// The account is matched by [_identityOf], never by its position or its user
  /// id alone: a position goes stale the moment anything else touches the list
  /// (saving the signed-in account inserts at the front), and a user id is
  /// shared by accounts on different servers. Either way a different account
  /// was removed than the one the user tapped, and the tapped one stayed.
  ///
  /// The signed-in account is never removed here. It is saved again every time
  /// the app starts, so removing it would only look as though it had worked.
  Future<bool> removeAccount(Map<String, dynamic> account) async {
    final identity = _identityOf(account);
    if (isCurrentAccount(account)) return false;

    final before = List<Map<String, dynamic>>.of(_storedAccounts);
    // An unidentifiable record is removed by being the very one tapped.
    bool isTarget(Map<String, dynamic> stored) =>
        identity == null ? identical(stored, account) : _identityOf(stored) == identity;

    final removed = before.where(isTarget).toList();
    if (removed.isEmpty) {
      // Already gone from the list; make sure it is gone from the device too.
      return identity == null || await _saveAndVerifyAbsent(identity);
    }

    _storedAccounts = before.where((stored) => !isTarget(stored)).toList();

    if (!await _saveAndVerifyAbsent(identity)) {
      _storedAccounts = before;
      _safeNotify();
      return false;
    }

    await _forgetPasswords(removed.first);
    if (identity != null) {
      try {
        await SessionStore.clearForAccount(identity);
      } catch (_) {
        // Ended on the server below, which leaves the id worthless.
      }
    }
    // Nothing on the phone can reach this session any more: end it on the
    // server, without waiting.
    final ended = _serverSessionOf(removed.first);
    unawaited(
      OdooSessionManager.endServerSession(
        serverUrl: ended.serverUrl,
        sessionId: ended.sessionId,
      ),
    );
    _safeNotify();
    return true;
  }

  /// Saves the list, reads it back, and reports whether the account with
  /// [identity] is no longer in it. Retried, because a write can fail.
  /// With a null [identity] it only confirms the write.
  Future<bool> _saveAndVerifyAbsent(String? identity) async {
    const maxAttempts = 3;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final written = await prefs.setStringList(
          'stored_accounts',
          await _encodeStoredAccounts(),
        );
        if (written) {
          if (identity == null) return true;
          final onDisk = prefs.getStringList('stored_accounts') ?? const [];
          final stillThere = onDisk.any((json) {
            try {
              return _identityOf(
                    Map<String, dynamic>.from(jsonDecode(json) as Map),
                  ) ==
                  identity;
            } catch (_) {
              return false;
            }
          });
          if (!stillThere) return true;
        }
      } catch (_) {
        // Fall through to the plain removal below.
      }
      if (attempt < maxAttempts) {
        await Future.delayed(Duration(milliseconds: 100 * attempt));
      }
    }
    return false;
  }

  /// Deletes the saved password of [account] from secure storage.
  ///
  /// The account's own key is deleted outright. The older keys are not unique to
  /// an account — one is the same for every account with the same login in a
  /// database, another for every user id — so those go only when no account
  /// still saved, and not the signed-in one either, shares them. Failure to
  /// delete is ignored: the account is already gone from the list.
  Future<void> _forgetPasswords(Map<String, dynamic> account) async {
    try {
      final stillUsed = <String>{};
      for (final remaining in _storedAccounts) {
        stillUsed.addAll(_passwordKeysOf(remaining));
      }
      final current = _currentSession;
      if (current != null) {
        stillUsed.addAll(_passwordKeysOf({
          'userId': current.userId,
          'username': current.userLogin,
          'serverUrl': current.serverUrl,
          'database': current.database,
        }));
      }

      for (final key in _passwordKeysOf(account)) {
        if (!stillUsed.contains(key)) {
          await SecureStorageService.instance.deletePassword(key);
        }
      }
    } catch (_) {
      // A leftover password cannot be reached without its account.
    }
  }

  /// Every secure-storage key the password of [account] may have been written
  /// under — see [retrievePasswordWithMultiplePatterns].
  List<String> _passwordKeysOf(Map<String, dynamic> account) {
    final userId = account['id'] ?? account['userId'];
    final username = account['username'] ?? account['email'];
    final database = account['database'];
    final serverUrl =
        account['serverUrl']?.toString() ?? account['url']?.toString();
    return [
      if (serverUrl != null && database != null && username != null)
        AppSessionData.passwordKey(
          serverUrl: serverUrl,
          database: database.toString(),
          userLogin: username.toString(),
        ),
      if (userId != null && database != null) 'password_${userId}_$database',
      if (username != null && database != null)
        'password_${username}_$database',
      if (username != null) 'session_password_username_$username',
      if (userId != null) 'session_password_$userId',
    ];
  }

  /// Switches the active session to [newSession] without a full
  /// re-authentication round-trip.
  Future<bool> updateSessionDirectly(AppSessionData newSession) async {
    try {
      _currentSession = newSession;
      await OdooSessionManager.updateSession(newSession);
      // Under the id Odoo may have moved it to meanwhile.
      _currentSession =
          await OdooSessionManager.getCurrentSession() ?? newSession;
      _safeNotify();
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
    } catch (_) {
      // The list in memory is what the app reads from here on.
    }
  }

  Future<void> _clearPasswordCaches() async {
    try {
      await SecureStorageService.instance.clearAll();
    } catch (_) {
      // Without the accounts that name them, the passwords are never read.
    }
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
    } catch (_) {
      // Tried again at the next start; the flag above is not set.
    }
  }
}
