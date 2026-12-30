import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import '../const/keys/global_keys.dart';
import '../routing/page_transition.dart';
import '../../features/login/pages/server_setup_screen.dart';
import '../network/device_user_agent.dart';
import '../network/json_cookies_client.dart';
import '../models/appsession.dart';
import 'secure_storage_service.dart';
import 'session_store.dart';
import 'connectivity_service.dart';
import 'odoo_access.dart';
import '../odoo/database_expiry.dart';
import '../odoo/odoo_version.dart';

/// Possible outcomes of a login attempt.
enum LoginStatus { success, twoFactorEnabled, failed }

/// What the server says about a session id (see
/// [OdooSessionManager.checkSession]).
enum SessionState {
  /// The session is live and belongs to the signed-in user.
  alive,

  /// The server answered, and the session is gone.
  ended,

  /// No answer: an outage, not a logout.
  unreachable,
}

/// A saved account whose session the server has ended. It is signed in to
/// again with its password (and 2FA); the app never does that by itself.
class AccountNeedsSignInException implements Exception {
  const AccountNeedsSignInException();

  static const String message = 'This account needs to be signed in to again.';

  @override
  String toString() => message;
}

/// Manages the Odoo RPC client lifecycle: authentication, session caching,
/// token refresh, company context injection, and logout.
class OdooSessionManager {
  static OdooClient? _client;
  static AppSessionData? _cachedSession;
  static DateTime? _lastAuthTime;

  static const int _maxRetries = 3;
  static const Duration _baseDelay = Duration(milliseconds: 500);
  static const Duration _sessionCacheValidDuration = Duration(minutes: 5);

  static Function(AppSessionData)? _onSessionUpdated;
  static Function()? _onSessionCleared;
  static void Function(String previousId, OdooSession live)? _onSessionRotated;

  /// A client on [session] that stores the ids Odoo rotates it to. Without a
  /// session it is one to sign in with.
  static OdooClient newClient(String serverUrl, {OdooSession? session}) {
    final client = OdooClient(
      serverUrl,
      sessionId: session,
      httpClient: DeviceUserAgent.client(JsonCookiesClient()),
    );
    if (session != null) _followRotation(client, session.id);
    return client;
  }

  /// Add to every request that sends a session cookie outside the RPC client
  /// (PDF downloads, raw HTTP). Those responses are never read for a rotated
  /// cookie, so they must not be the request that triggers Odoo 19's periodic
  /// rotation: the new id would be lost, and the old one dies two minutes
  /// later.
  static const Map<String, String> skipSessionRotationHeader = {
    'X-Odoo-Skip-Session-Rotation-Interval': '1',
  };

  /// Registers callbacks for session lifecycle events.
  ///
  /// [onSessionRotated] gets the id Odoo has replaced and the session under its
  /// new one; the account is the same, so nothing needs to reload.
  static void setSessionCallbacks({
    Function(AppSessionData)? onSessionUpdated,
    Function()? onSessionCleared,
    void Function(String previousId, OdooSession live)? onSessionRotated,
  }) {
    _onSessionUpdated = onSessionUpdated;
    _onSessionCleared = onSessionCleared;
    _onSessionRotated = onSessionRotated;
  }

  static bool _isRetryableError(Object e) {
    // An answer, not a hiccup: asking again gets the same one.
    if (e is DatabaseExpiredException) return false;
    if (e is SocketException) return true;
    if (e is TimeoutException) return true;
    if (e is http.ClientException) return true;
    final errorStr = e.toString().toLowerCase();
    return errorStr.contains('connection reset') ||
        errorStr.contains('timed out') ||
        errorStr.contains('connection refused');
  }

  /// Restores a previously saved session and forces [companyId] as the active
  /// company. Returns false if the session cannot be restored.
  static Future<bool> restoreSession({required int companyId}) async {
    if (companyId <= 0) return false;

    final saved = await getCurrentSession();
    if (saved == null) return false;

    try {
      await ConnectivityService.instance.ensureInternetOrThrow(
        serverUrl: saved.serverUrl,
      );
      await ConnectivityService.instance.ensureServerReachable(saved.serverUrl);

      final OdooClient client = newClient(
        saved.serverUrl,
        session: _withLatestId(saved.odooSession),
      );

      List<int> allowed = [...saved.allowedCompanyIds];

      if (allowed.isEmpty && saved.userId != 0) {
        try {
          final userCompanies = await _fetchUserCompanies(client, saved.userId);
          final loadedAllowed =
              (userCompanies['company_ids'] as List<int>? ?? []);
          if (loadedAllowed.isNotEmpty) allowed = loadedAllowed;
        } catch (_) {
          // Keep the saved session's own companies.
        }
      }

      if (!allowed.contains(companyId)) {
        allowed.add(companyId);
      }

      // The user may have switched accounts meanwhile.
      if (await _switchedSince(saved)) return false;

      final refreshed = saved.copyWith(
        odooSession: _withLatestId(saved.odooSession),
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
        selectedCompanyId: companyId,
        allowedCompanyIds: <int>{...allowed}.toList(),
        isStockUser: saved.isStockUser,
      );

      _client = client;
      _cachedSession = refreshed;
      _lastAuthTime = DateTime.now();
      await refreshed.saveToPrefs();
      ConnectivityService.instance.setCurrentServerUrl(refreshed.serverUrl);
      _onSessionUpdated?.call(refreshed);
      return true;
    } on NoInternetException {
      return false;
    } on ServerUnreachableException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Returns the current [AppSessionData] from the in-memory cache or
  /// persistent storage, re-authenticating if necessary. Returns null when no
  /// valid session exists.
  static Future<AppSessionData?> getCurrentSession() async {
    if (_cachedSession != null) return _cachedSession;

    try {
      final saved = await AppSessionData.fromPrefs();
      if (saved == null) return null;

      if (saved.odooSession.id.isNotEmpty) {
        return AppSessionData(
          odooSession: saved.odooSession,
          password: saved.password,
          serverUrl: saved.serverUrl,
          database: saved.database,
          version: saved.version,
        );
      }

      final client = newClient(saved.serverUrl);
      final odooSession = await client.authenticate(
        saved.database,
        saved.userLogin,
        saved.password,
      );
      _followRotation(client, odooSession.id);

      final sessionData = AppSessionData(
        odooSession: odooSession,
        password: saved.password,
        serverUrl: saved.serverUrl,
        database: saved.database,
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
        selectedCompanyId: saved.selectedCompanyId,
        allowedCompanyIds: saved.allowedCompanyIds,
        isStockUser: saved.isStockUser,
      );

      _client = client;
      _cachedSession = sessionData;
      _lastAuthTime = DateTime.now();
      ConnectivityService.instance.setCurrentServerUrl(saved.serverUrl);

      return sessionData;
    } catch (_) {
      return null;
    }
  }

  /// Returns true if the user is currently logged in according to persisted
  /// preferences.
  static Future<bool> isSessionValid() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('isLoggedIn') ?? false;
  }

  /// Authenticates against the Odoo server and persists the resulting session.
  ///
  /// Returns [LoginStatus.twoFactorEnabled] when the server requires OTP,
  /// [LoginStatus.failed] on credential or unrecoverable errors, and
  /// [LoginStatus.success] on success.
  static Future<LoginStatus> loginAndSaveSession({
    required String serverUrl,
    required String database,
    required String userLogin,
    required String password,
    bool autoLoadCompanies = true,
    bool otp = false,
    OdooClient? odooClient,
  }) async {
    if (serverUrl.isEmpty || database.isEmpty || userLogin.isEmpty) {
      throw Exception('Invalid login parameters');
    }

    String normalizedUrl = serverUrl.trim();
    if (!normalizedUrl.startsWith('http://') &&
        !normalizedUrl.startsWith('https://')) {
      normalizedUrl = 'https://$normalizedUrl';
    }

    try {
      await ConnectivityService.instance.ensureInternetOrThrow(
        serverUrl: normalizedUrl,
      );
      await ConnectivityService.instance.ensureServerReachable(normalizedUrl);
    } catch (e) {
      rethrow;
    }

    OdooClient client;
    if (!otp) {
      client = newClient(normalizedUrl);
    } else {
      client = odooClient!;
    }

    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        OdooSession odooSession;
        if (!otp) {
          odooSession = await client.authenticate(
            database,
            userLogin,
            password,
          );
          _followRotation(client, odooSession.id);
        } else {
          odooSession = client.sessionId!;
        }

        // The first check of every sign-in, before the companies are read,
        // before anything is saved and before the module/access checks: a
        // database that has expired is refused whoever the user is.
        if (await DatabaseExpiry.isExpired(client)) {
          throw const DatabaseExpiredException();
        }

        int? selectedCompanyId;
        List<int> allowedCompanyIds = [];

        if (autoLoadCompanies) {
          try {
            final userInfo = await _fetchUserCompanies(
              client,
              odooSession.userId,
            );
            final fetchedAllowed =
                (userInfo['company_ids'] as List?)?.cast<int>() ?? [];

            if (fetchedAllowed.contains(3)) {
              selectedCompanyId = userInfo['company_id'];
              allowedCompanyIds = fetchedAllowed;
            } else {
              selectedCompanyId = userInfo['company_id'] ?? 1;
              allowedCompanyIds = fetchedAllowed.isNotEmpty
                  ? fetchedAllowed
                  : [userInfo['company_ids']];
            }
          } catch (_) {
            // Keep the companies the sign-in answered with.
          }
        }

        // Computed against the freshly authenticated `client` directly,
        // mirroring `_fetchUserCompanies` above: `_cachedSession` is not set
        // yet at this point, so `callKwWithCompany`/`getCurrentSession` would
        // still answer for whatever account was previously active, not this
        // one. `has_group` on the caller's own user id is unrestricted on
        // every Odoo version — see `BarcodeAccessService`; its calling
        // convention differs between 17 and 18, which [OdooAccess] handles.
        bool isStockUser = false;
        try {
          final result = await OdooAccess.hasGroup(
            odooSession.userId,
            'stock.group_stock_user',
            major: OdooVersion.parseMajor(odooSession.serverVersion),
            call: client.callKw,
          );
          isStockUser = result == true;
        } catch (_) {
          // Fail open: this is informational metadata, not an access gate —
          // [BarcodeAccessService.checkUserAccess] is the actual gate and is
          // re-checked on every login/switch/resume regardless.
        }

        final sessionData = AppSessionData(
          odooSession: _withLatestId(odooSession),
          password: password,
          serverUrl: normalizedUrl,
          database: database,
          expiresAt: DateTime.now().add(const Duration(hours: 24)),
          selectedCompanyId: selectedCompanyId,
          allowedCompanyIds: allowedCompanyIds,
          isStockUser: isStockUser,
          version: odooSession.serverVersion,
        );

        await sessionData.saveToPrefs();

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('lastServerUrl', normalizedUrl);
        await prefs.setString('lastDatabase', database);

        _client = client;
        _cachedSession = sessionData;
        _lastAuthTime = DateTime.now();

        ConnectivityService.instance.setCurrentServerUrl(normalizedUrl);
        _onSessionUpdated?.call(sessionData);

        return LoginStatus.success;
      } catch (e) {
        // Not a failed login to be retried or folded into "failed": the
        // caller shows it as what it is.
        if (e is DatabaseExpiredException) rethrow;

        if (e is FormatException && e.toString().contains('<html>')) {
          throw Exception(
            'Server returned HTML instead of JSON. Please check server URL and ensure Odoo is running.',
          );
        }

        final msg = e.toString().toLowerCase();
        if (msg.contains('type \'null\'') &&
            msg.contains('map<string') &&
            !msg.contains('html') &&
            !msg.contains('502') &&
            !msg.contains('timeout')) {
          return LoginStatus.twoFactorEnabled;
        }

        if (e.toString().toLowerCase().contains('access denied') ||
            e.toString().toLowerCase().contains('wrong login/password') ||
            e.toString().toLowerCase().contains('invalid database')) {
          return LoginStatus.failed;
        }

        if (attempt < _maxRetries && _isRetryableError(e)) {
          await Future.delayed(_baseDelay * attempt);
          continue;
        }

        if (e is NoInternetException || e is ServerUnreachableException) {
          rethrow;
        }
        return LoginStatus.failed;
      }
    }

    return LoginStatus.failed;
  }

  static Future<Map<String, dynamic>> _fetchUserCompanies(
    OdooClient client,
    int userId,
  ) async {
    try {
      final result = await client.callKw({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [userId],
          ['company_id', 'company_ids'],
        ],
        'kwargs': {},
      });

      if (result is List && result.isNotEmpty) {
        final userData = result[0];

        int? companyId;
        if (userData['company_id'] is int) {
          companyId = userData['company_id'];
        } else if (userData['company_id'] is List &&
            userData['company_id'].isNotEmpty) {
          companyId = userData['company_id'][0];
        }

        List<int> companyIds = [];
        if (userData['company_ids'] is List) {
          companyIds = (userData['company_ids'] as List)
              .map((e) => e is int ? e : null)
              .whereType<int>()
              .toList();
        }

        return {'company_id': companyId, 'company_ids': companyIds};
      }

      return {};
    } catch (_) {
      return {};
    }
  }

  /// Authenticates without persisting the session, intended for account
  /// switching. Throws on invalid credentials or connectivity errors.
  static Future<AppSessionData?> authenticate({
    required String serverUrl,
    required String database,
    required String username,
    required String password,
  }) async {
    if (serverUrl.isEmpty || database.isEmpty || username.isEmpty) {
      throw Exception('Invalid authentication parameters');
    }
    if (password.isEmpty) {
      throw Exception('Empty password - account needs re-authentication');
    }

    String normalizedUrl = serverUrl.trim();
    if (!normalizedUrl.startsWith('http://') &&
        !normalizedUrl.startsWith('https://')) {
      normalizedUrl = 'https://$normalizedUrl';
    }

    await ConnectivityService.instance.ensureInternetOrThrow(
      serverUrl: normalizedUrl,
    );
    await ConnectivityService.instance.ensureServerReachable(normalizedUrl);

    final client = newClient(normalizedUrl);

    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        final odooSession = await client.authenticate(
          database,
          username,
          password,
        );
        _followRotation(client, odooSession.id);

        // First, and before this account is made the active one below: an
        // expired database is refused with nothing to roll back, instead of
        // after the caller's own checks have already pointed the app at it.
        if (await DatabaseExpiry.isExpired(client)) {
          throw const DatabaseExpiredException();
        }

        final sessionData = AppSessionData(
          odooSession: _withLatestId(odooSession),
          password: password,
          serverUrl: normalizedUrl,
          database: database,
          expiresAt: DateTime.now().add(const Duration(hours: 24)),
          // Required: add-account and switch-account both come through here.
          // Without it the new account has no version and field names fall back
          // to a default that is wrong for 16/17 servers.
          version: odooSession.serverVersion,
        );

        _cachedSession = sessionData;
        // Without these, getClientEnsured() (used by every RPC call,
        // including the module/access checks add-account and login run
        // right after this returns) would keep serving the previous
        // account's still-fresh-by-cache-duration _client instead of the
        // one just authenticated here — silently checking the wrong
        // account's server until something else happens to reset _client.
        _client = client;
        _lastAuthTime = DateTime.now();
        ConnectivityService.instance.setCurrentServerUrl(normalizedUrl);

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('lastServerUrl', normalizedUrl);
        await prefs.setString('lastDatabase', database);

        return sessionData;
      } catch (e) {
        if (e is DatabaseExpiredException) rethrow;

        if (e is FormatException && e.toString().contains('<html>')) {
          throw Exception(
            'Server returned HTML instead of JSON. Please check server URL.',
          );
        }

        if (e.toString().toLowerCase().contains('access denied') ||
            e.toString().toLowerCase().contains('wrong login/password')) {
          rethrow;
        }

        if (attempt < _maxRetries && _isRetryableError(e)) {
          await Future.delayed(_baseDelay * attempt);
          continue;
        }

        rethrow;
      }
    }

    throw Exception('Authentication failed after $_maxRetries attempts');
  }

  /// Replaces the active session with [session] and clears the cached
  /// client so the next RPC call re-authenticates.
  static Future<void> updateSession(AppSessionData session) async {
    // One held on to since before (the account to go back to) may carry an id
    // Odoo has replaced meanwhile.
    final newSession = session.copyWith(
      odooSession: _withLatestId(session.odooSession),
    );
    _cachedSession = newSession;
    // Dropped before anything is awaited: a call in between must not go out
    // on the previous account's client.
    _client = null;
    _lastAuthTime = null;
    await newSession.saveToPrefs();
    ConnectivityService.instance.setCurrentServerUrl(newSession.serverUrl);
    _onSessionUpdated?.call(newSession);
  }

  // ---------------------------------------------------------------------------
  // Sessions the server has ended
  // ---------------------------------------------------------------------------
  //
  // Odoo ends a session when the user logs the device out (Preferences →
  // Security → Devices → Log out), changes the password, or when `db_name` /
  // `dbfilter` moves the server to another database. The app must not carry on
  // with it, nor sign in again with the saved password, as it used to: it signs
  // out and lands on the server screen saying why. A server it cannot reach is
  // not a logout; the user stays signed in.

  static const String sessionExpiredMessage =
      'Your session has expired. Please sign in again.';
  static const Duration _destroyTimeout = Duration(seconds: 10);

  static bool _expiring = false;
  static String? _checkKey;
  static Future<SessionState>? _checkInFlight;
  static Future<void>? _ending;

  static String _trimSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  /// The same user on the same server and database, whatever id the session
  /// carries now (Odoo rotates it).
  static bool _sameAccount(AppSessionData a, AppSessionData b) =>
      a.userId == b.userId &&
      _trimSlash(a.serverUrl) == _trimSlash(b.serverUrl) &&
      a.database == b.database;

  /// Asks Odoo, with `/web/session/get_session_info`, who [sessionId] belongs
  /// to. Never throws.
  ///
  /// * [SessionState.alive]: the answer names [userId] (any signed-in user
  ///   when [userId] is unknown). The returned `sessionId` is the one to use
  ///   from now on.
  /// * [SessionState.ended]: Odoo itself says so — no uid, another uid, its
  ///   session-expired fault, or a 404 for a database it no longer serves.
  /// * [SessionState.unreachable]: that can't be told (see [sessionInfoOf]).
  static Future<({SessionState state, String sessionId})> checkSession({
    required String serverUrl,
    required String sessionId,
    required int userId,
  }) async {
    if (sessionId.isEmpty) return (state: SessionState.ended, sessionId: '');
    final id = latestSessionId(sessionId);
    final Map<String, dynamic>? info;
    try {
      info = await sessionInfoOf(serverUrl: serverUrl, sessionId: id);
    } on Object catch (_) {
      return (state: SessionState.unreachable, sessionId: id);
    }
    final uid = info?['uid'];
    final alive = uid is int && uid > 0 && (userId <= 0 || uid == userId);
    return (
      state: alive ? SessionState.alive : SessionState.ended,
      sessionId: id,
    );
  }

  /// What Odoo at [serverUrl] says of [sessionId], or null once it no longer
  /// has that session: its session-expired fault, or a 404 for a database it
  /// no longer serves.
  ///
  /// Throws when that can't be told: the server cannot be reached, a proxy or
  /// Wi-Fi login page answers in its place, or Odoo reports a fault of its
  /// own. None of those ends a session.
  static Future<Map<String, dynamic>?> sessionInfoOf({
    required String serverUrl,
    required String sessionId,
  }) async {
    final server = Uri.parse(Uri.parse(serverUrl).origin);
    final client = DeviceUserAgent.client();
    try {
      var response = await _askForSession(client, server, sessionId);
      if (response.statusCode == 404) {
        // Odoo 16 and later also answer 404 while PostgreSQL is down. Asked
        // again after the health check, in case it came back in between.
        await _checkDatabaseServer(client, server);
        response = await _askForSession(client, server, sessionId);
        if (response.statusCode == 404) return null;
      }
      if (response.statusCode != 200) throw _serverFailed();

      dynamic answer;
      try {
        answer = jsonDecode(response.body);
      } on FormatException {
        throw _serverFailed();
      }
      final error = answer is Map ? answer['error'] : null;
      if (error is Map && (error['code'] == 100 || error['code'] == 404)) {
        return null;
      }
      final result = answer is Map ? answer['result'] : null;
      if (result is! Map) throw _serverFailed();
      return Map<String, dynamic>.from(result);
    } finally {
      client.close();
    }
  }

  static Future<http.Response> _askForSession(
    http.Client client,
    Uri server,
    String sessionId,
  ) => client
      .post(
        server.replace(path: '/web/session/get_session_info'),
        headers: {
          'Content-Type': 'application/json',
          'Cookie': 'session_id=$sessionId',
          ...skipSessionRotationHeader,
        },
        body: jsonEncode({
          'jsonrpc': '2.0',
          'method': 'call',
          'params': const {},
        }),
      )
      .timeout(const Duration(seconds: 20));

  /// Throws while Odoo at [server] reports that it can't reach PostgreSQL, and
  /// while it is not Odoo that answers: a proxy or tunnel can give a 404 for
  /// every page as long as Odoo is stopped.
  ///
  /// Odoo 15 and older have no health page (404), but they end the session
  /// themselves when PostgreSQL is down.
  static Future<void> _checkDatabaseServer(
    http.Client client,
    Uri server,
  ) async {
    final health = await client
        .get(
          server.replace(
            path: '/web/health',
            queryParameters: const {'db_server_status': '1'},
          ),
        )
        .timeout(const Duration(seconds: 20));
    if (health.statusCode == 200 && _isHealthAnswer(health.body)) return;
    if (health.statusCode == 404 && await _odooAnswers(client, server)) return;
    throw _serverFailed();
  }

  /// Whether [body] is Odoo's health answer. A website that answers in Odoo's
  /// place can give a 200 for every address.
  static bool _isHealthAnswer(String body) {
    try {
      final answer = jsonDecode(body);
      return answer is Map && answer['status'] != null;
    } on FormatException {
      return false;
    }
  }

  /// Whether Odoo itself answers at [server]: every version older than the
  /// health page has this one, with or without a database.
  static Future<bool> _odooAnswers(http.Client client, Uri server) async {
    final response = await client
        .post(
          server.replace(path: '/web/webclient/version_info'),
          headers: {
            'Content-Type': 'application/json',
            },
          body: jsonEncode({
            'jsonrpc': '2.0',
            'method': 'call',
            'params': const {},
          }),
        )
        .timeout(const Duration(seconds: 20));
    try {
      final answer = jsonDecode(response.body);
      final result = answer is Map ? answer['result'] : null;
      return result is Map && result['server_version'] != null;
    } on FormatException {
      return false;
    }
  }

  static ServerUnreachableException _serverFailed() =>
      ServerUnreachableException(
        'Unable to connect to the server. It may be offline or restarting.',
      );

  /// Whether the user has switched accounts since [before] was the one in use.
  static Future<bool> _switchedSince(AppSessionData before) async {
    final now = _cachedSession ?? await getCurrentSession();
    return now != null && !_sameAccount(now, before);
  }

  /// One check per session at a time: when ten calls fail together, Odoo is
  /// asked once.
  static Future<SessionState> _checkOnce(AppSessionData session) {
    final key = '${session.serverUrl}|${session.sessionId}';
    final inFlight = _checkInFlight;
    if (inFlight != null && _checkKey == key) return inFlight;
    _checkKey = key;
    late final Future<SessionState> future;
    future = checkSession(
      serverUrl: session.serverUrl,
      sessionId: session.sessionId,
      userId: session.userId,
    ).then((check) async {
      if (check.state != SessionState.ended) return check.state;
      // The answer is about the account, and the id, that were in use when it
      // was asked for. It says nothing about one that has replaced them.
      final now = _cachedSession ?? await getCurrentSession();
      if (now != null &&
          (!_sameAccount(now, session) || now.sessionId != check.sessionId)) {
        return SessionState.unreachable;
      }
      return SessionState.ended;
    }).whenComplete(() {
      if (identical(_checkInFlight, future)) _checkInFlight = null;
    });
    _checkInFlight = future;
    return future;
  }

  /// Signs out of [session], once however many calls found it ended. A late
  /// failure — after the sign-out, or from an account already switched away
  /// from — ends nothing.
  static Future<void> _endSession(AppSessionData session) =>
      _ending ??= Future(() async {
        final current = _cachedSession ?? await getCurrentSession();
        if (current == null || !_sameAccount(current, session)) return;
        await expireSession();
      }).whenComplete(() => _ending = null);

  /// The ids Odoo has replaced since the app started, and what with. A session
  /// held on to since before (the one to go back to when an account is
  /// refused) still carries the old one.
  static final Map<String, String> _rotatedIds = {};

  /// [session] under the id Odoo last rotated it to.
  static OdooSession _withLatestId(OdooSession session) {
    final id = latestSessionId(session.id);
    return id == session.id ? session : session.updateSessionId(id);
  }

  /// The id Odoo last rotated [sessionId] to.
  static String latestSessionId(String sessionId) {
    var id = sessionId;
    for (var next = _rotatedIds[id]; next != null; next = _rotatedIds[id]) {
      id = next;
    }
    return id;
  }

  /// Stores the id [client]'s session was rotated to. [_followRotation] does
  /// too, but only once the call has returned.
  static Future<void> _persistRotatedSessionId(OdooClient client) async {
    final live = client.sessionId;
    final cached = _cachedSession;
    if (live == null || live.id.isEmpty || cached == null) return;
    // The account may have been switched while the request was in flight;
    // only the one this client was built for may have its id replaced.
    if (!identical(client, _client) || live.userId != cached.userId) return;
    await _replaceSessionId(cached.sessionId, live);
  }

  /// Stores the ids Odoo rotates [client]'s session to, starting from [id],
  /// as they arrive: also from calls made straight through the client, and
  /// from clients that are not kept.
  static void _followRotation(OdooClient client, String id) {
    var stored = id;
    client.sessionStream.listen((_) {
      // Empty by now if that answer said the session expired: the cookie it
      // came with is a new, anonymous one.
      final live = client.sessionId;
      if (live == null || live.id.isEmpty || live.id == stored) return;
      final previous = stored;
      stored = live.id;
      unawaited(_replaceSessionId(previous, live));
    });
  }

  /// Puts [live]'s id wherever [previousId] is stored: the active session, the
  /// preferences and the saved accounts. The account itself is unchanged, so
  /// nothing is told to reload.
  static Future<void> _replaceSessionId(
    String previousId,
    OdooSession live,
  ) async {
    final id = live.id;
    if (previousId.isEmpty || id == previousId) return;
    // Several answers can carry the same new id; one is enough.
    if (_rotatedIds[previousId] == id) return;
    try {
      _rotatedIds[previousId] = id;
      final cached = _cachedSession;
      if (cached != null && cached.sessionId == previousId) {
        _cachedSession = cached.copyWith(
          odooSession: cached.odooSession.updateSessionId(id),
        );
      }
      if (_client?.sessionId?.id == previousId) {
        // Another client followed the rotation. The kept one must not put the
        // old id back ([_persistRotatedSessionId]).
        _client = null;
        _lastAuthTime = null;
      }
      _onSessionRotated?.call(previousId, live);
      // Only where [previousId] is stored, so an account still being checked,
      // whose id is not stored yet, is not written here.
      await SessionStore.replaceCurrent(previousId, id);
    } catch (_) {
      // The id in memory is the live one; the stored one is written again at
      // the next sign-in or account switch.
    }
  }

  /// Signs out locally — only the current account; the other saved accounts
  /// stay — and lands on the server URL screen with a clean navigation stack,
  /// saying why. Nothing is ended on the server: it already did that. Safe to
  /// call many times at once.
  static Future<void> expireSession() async {
    if (_expiring) return;
    _expiring = true;
    try {
      await logout(endedByServer: true);
      final navigator = navigatorKey.currentState;
      final context = navigatorKey.currentContext;
      if (navigator == null || context == null || !context.mounted) return;
      // Pushed as a route, not by name: the login screen with a clean stack,
      // saying why — the way the database-expiry sign-out lands there.
      navigator.pushAndRemoveUntil(
        dynamicRoute(
          context,
          const ServerSetupScreen(
            initialError: sessionExpiredMessage,
            announceInitialError: true,
          ),
        ),
        (route) => false,
      );
    } finally {
      _expiring = false;
    }
  }

  /// Asks the server whether the active session still holds, and signs out if
  /// it does not. For moments with no call to fail, such as the app coming
  /// back to the foreground after the user logged the device out in Odoo.
  /// An unreachable server, or no one signed in, changes nothing.
  static Future<void> verifySession() async {
    await expireIfRevoked();
  }

  /// [verifySession], returning true when the session was ended and the user
  /// signed out.
  static Future<bool> expireIfRevoked() async =>
      await verifiedState() == SessionState.ended;

  /// [verifySession], returning what the server said; null when no one is
  /// signed in.
  static Future<SessionState?> verifiedState() async {
    try {
      final session = _cachedSession ?? await getCurrentSession();
      if (session == null || session.sessionId.isEmpty) return null;
      final state = await _checkOnce(session);
      if (state == SessionState.ended) await _endSession(session);
      return state;
    } catch (_) {
      return SessionState.unreachable;
    }
  }

  /// A failure that *could* mean the session is dead: settled by asking the
  /// server ([_checkOnce]), never by itself.
  static bool _looksLikeDeadSession(Object e) {
    if (e is OdooSessionExpiredException || e is FormatException) return true;
    if (e is OdooException) {
      final s = e.toString().toLowerCase();
      return s.contains('session') ||
          s.contains('401') ||
          s.contains('403') ||
          s.contains('404') ||
          s.contains('access denied') ||
          s.contains('accessdenied') ||
          s.contains('<!doctype html') ||
          s.contains('<html');
    }
    final s = e.toString().toLowerCase();
    return s.contains('<!doctype html') ||
        s.contains('session expired') ||
        s.contains('sessionexpired');
  }

  /// Ends [sessionId] on the server at [serverUrl] (`/web/session/destroy`).
  /// Best effort and never throws: the local sign-out is what signs the user
  /// out, so callers fire it without waiting.
  static Future<void> endServerSession({
    required String serverUrl,
    required String sessionId,
  }) async {
    if (serverUrl.isEmpty || sessionId.isEmpty) return;
    try {
      await http
          .post(
            Uri.parse('${_trimSlash(serverUrl)}/web/session/destroy'),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent': DeviceUserAgent.value,
              'Cookie': 'session_id=$sessionId',
            },
            body: jsonEncode({
              'jsonrpc': '2.0',
              'method': 'call',
              'params': <String, dynamic>{},
            }),
          )
          .timeout(_destroyTimeout);
    } catch (_) {
      // Signing out goes on without it; Odoo ends an unused session itself.
    }
  }

  /// Checks the current session with the server.
  ///
  /// Never signs in again with the saved password: a session the server has
  /// ended is signed out instead ([expireSession]). True when the session
  /// holds; false when it is gone or the server cannot be reached.
  static Future<bool> refreshSession() async {
    final session = _cachedSession ?? await getCurrentSession();
    if (session == null || session.sessionId.isEmpty) return false;
    final state = await _checkOnce(session);
    if (state == SessionState.ended) {
      await _endSession(session);
      return false;
    }
    if (state == SessionState.unreachable) return false;

    final current = _cachedSession ?? session;
    final extended = current.copyWith(
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
    _cachedSession = extended;
    _lastAuthTime = DateTime.now();
    await extended.saveToPrefs();
    return true;
  }

  /// Returns an authenticated [OdooClient] or null if one cannot be obtained.
  static Future<OdooClient?> getClient() async {
    try {
      return await getClientEnsured();
    } catch (_) {
      return null;
    }
  }

  /// Returns an authenticated [OdooClient], reusing the cached instance when
  /// still valid. Throws [StateError] if no session exists.
  static Future<OdooClient> getClientEnsured() async {
    var session = await getCurrentSession();
    if (session == null) {
      throw StateError('No Odoo session available. Please login.');
    }

    if (session.isExpired && session.sessionId.isNotEmpty) {
      // The local 24-hour mark only says "ask again". A session the server
      // ended signs out here; an unreachable server carries on as before.
      await refreshSession();
      session = _cachedSession ?? await getCurrentSession();
      if (session == null) {
        throw StateError('No Odoo session available. Please login.');
      }
    }

    final cachedClient = _client;
    if (cachedClient != null &&
        // `odoo_rpc` forgets the id when an answer says the session expired.
        (cachedClient.sessionId?.id ?? '').isNotEmpty &&
        _lastAuthTime != null &&
        DateTime.now().difference(_lastAuthTime!) <
            _sessionCacheValidDuration) {
      return cachedClient;
    }

    try {
      await ConnectivityService.instance.ensureInternetOrThrow(
        serverUrl: session.serverUrl,
      );
      await ConnectivityService.instance.ensureServerReachable(
        session.serverUrl,
      );
    } on NoInternetException {
      return _uncachedClient(session);
    } on ServerUnreachableException {
      return _uncachedClient(session);
    }

    OdooClient client;
    var odooSession = _withLatestId(session.odooSession);
    // The saved session id, not the password: a session the server has
    // ended must stay ended. The password is used only for a session saved
    // before ids were stored.
    if (odooSession.id.isNotEmpty) {
      client = newClient(session.serverUrl, session: odooSession);
    } else {
      client = newClient(session.serverUrl);
      for (int attempt = 1; ; attempt++) {
        try {
          odooSession = await client.authenticate(
            session.database,
            session.userLogin,
            session.password,
          );
          _followRotation(client, odooSession.id);
          break;
        } catch (e) {
          if (attempt >= _maxRetries || !_isRetryableError(e)) rethrow;
          await Future.delayed(_baseDelay * attempt);
        }
      }
    }

    // Signed out, or switched to another account, while the server was asked:
    // neither may be undone by storing this one.
    final now = _cachedSession ?? await getCurrentSession();
    if (now == null) {
      throw StateError('No Odoo session available. Please login.');
    }
    if (!_sameAccount(now, session)) return getClientEnsured();

    _client = client;
    _lastAuthTime = DateTime.now();

    final updatedSession = now.copyWith(
      odooSession: odooSession,
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
    _cachedSession = updatedSession;
    await updatedSession.saveToPrefs();

    return client;
  }

  /// Client returned when the reachability probes fail: the request still
  /// gets to try with the saved session, since an on-premise server can be
  /// reachable without public internet. Without the session id, Odoo would
  /// answer it "session expired". Not stored in [_client], so it can't
  /// outlive the outage.
  static OdooClient _uncachedClient(AppSessionData session) => newClient(
    session.serverUrl,
    session: _withLatestId(session.odooSession),
  );

  /// Executes [action] with a valid client.
  ///
  /// A failure that looks like a dead session is settled by asking the server
  /// ([checkSession]) rather than by signing in again with the saved
  /// password:
  /// - the session is gone: the app signs out and opens the server screen
  ///   saying why ([expireSession]), and the call throws
  ///   [OdooSessionExpiredException];
  /// - the server cannot be reached: [ServerUnreachableException], and the
  ///   user stays signed in;
  /// - the session holds: the call is retried once, and a second failure is
  ///   an ordinary error. Not so for a call that is not [repeatable] and was
  ///   answered with something other than Odoo's JSON, such as a proxy's error
  ///   page: Odoo may have carried it out, and repeating a `create` would make
  ///   a second record.
  static Future<T> callWithSession<T>(
    Future<T> Function(OdooClient client) action, {
    bool repeatable = true,
  }) async {
    final client = await getClientEnsured();
    final account = _cachedSession ?? await getCurrentSession();

    try {
      final result = await action(client);
      await _persistRotatedSessionId(client);
      return result;
    } catch (e) {
      if (e is NoInternetException || e is ServerUnreachableException) {
        rethrow;
      }
      if (!_looksLikeDeadSession(e)) {
        // The answer that failed may still have carried the rotated cookie.
        // Not so for a dead session: its cookie is a new, anonymous one.
        await _persistRotatedSessionId(client);
        rethrow;
      }

      // About the id in use now: Odoo may have replaced the one this call
      // started with, or the user has signed in again since.
      final session = _cachedSession ?? await getCurrentSession();
      if (account == null || session == null || session.sessionId.isEmpty) {
        rethrow;
      }
      // Nor does a call of an account the user has switched away from say
      // anything about this one, and it is not one to repeat here.
      if (!_sameAccount(session, account)) rethrow;

      if ((client.sessionId?.id ?? '').isEmpty && identical(client, _client)) {
        // The client dropped its id. Whatever the check below finds, even
        // nothing, the next call needs one built from the stored id.
        _client = null;
        _lastAuthTime = null;
      }

      final state = await _checkOnce(session);
      if (state == SessionState.unreachable) {
        throw ServerUnreachableException(
          'Unable to reach server. Please verify the URL and network.',
        );
      }
      if (state == SessionState.ended) {
        await _endSession(session);
        throw OdooSessionExpiredException(sessionExpiredMessage);
      }
      if (await _switchedSince(account)) rethrow;
      if (e is FormatException && !repeatable) rethrow;
    }

    // The session holds: retry once.
    final retryClient = await getClientEnsured();
    final result = await action(retryClient);
    await _persistRotatedSessionId(retryClient);
    return result;
  }

  /// Whether an ORM [method] only reads, so that calling it twice is harmless.
  static bool _onlyReads(Object? method) => const {
    'read',
    'search',
    'search_read',
    'search_count',
    'web_read',
    'web_search_read',
    'read_group',
    'formatted_read_group',
    'web_read_group',
    'name_search',
    'fields_get',
    'default_get',
    'onchange',
    'has_group',
    'check_access_rights',
    'has_access',
  }.contains(method);

  /// Executes a `callKw` call with company context automatically injected.
  static Future<dynamic> safeCallKw(Map<String, dynamic> payload) {
    return callKwWithCompany(payload);
  }

  /// Executes a `callKw` call without injecting company context — for
  /// system-level calls such as fetching the company list.
  static Future<dynamic> safeCallKwWithoutCompany(
    Map<String, dynamic> payload,
  ) {
    return callWithSession(
      (client) => client.callKw(payload),
      repeatable: _onlyReads(payload['method']),
    );
  }

  /// Executes a `callRPC` call with session management.
  static Future<dynamic> safeCallRPC(
    String path,
    String method,
    Map<String, dynamic> args,
  ) {
    return callWithSession((client) => client.callRPC(path, method, args));
  }

  /// Returns the list of companies (id, name) the current user is allowed to
  /// access.
  static Future<List<Map<String, dynamic>>> getAllowedCompaniesList() async {
    try {
      final client = await getClientEnsured();
      final session = await getCurrentSession();
      if (session == null) return [];

      final info = await _fetchUserCompanies(client, session.userId);
      final ids = (info['company_ids'] as List?)?.cast<int>() ?? [];

      if (ids.isEmpty) {
        final currentId = info['company_id'] as int?;
        if (currentId != null) {
          ids.add(currentId);
        } else {
          return [];
        }
      }

      final companiesRes = await safeCallKwWithoutCompany({
        'model': 'res.company',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', ids],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name'],
          'order': 'name asc',
        },
      });

      if (companiesRes is List) {
        return companiesRes.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Returns a map with `companies` (list) and `selectedCompanyId` (int?)
  /// suitable for populating a company dropdown.
  static Future<Map<String, dynamic>> getCompaniesForDropdown() async {
    final companies = await getAllowedCompaniesList();
    final selectedId = await getSelectedCompanyId();
    return {'companies': companies, 'selectedCompanyId': selectedId};
  }

  /// Makes an authenticated HTTP request with retry logic, refreshing the
  /// session if the server returns an HTML response (expired session).
  Future<http.Response> makeAuthenticatedRequest(
    String url, {
    Map<String, dynamic>? body,
  }) async {
    final session = await getCurrentSession();
    if (session == null) {
      throw Exception('No active Odoo session');
    }

    Map<String, String> headersFor(AppSessionData s) => {
      'Cookie': 'session_id=${s.sessionId}',
      'Content-Type': 'application/json',
      'Accept':
          'application/pdf,application/octet-stream,application/json;q=0.9,*/*;q=0.8',
      'X-Requested-With': 'XMLHttpRequest',
      'Referer': '${session.serverUrl}/web',
      'User-Agent': DeviceUserAgent.value,
      ...skipSessionRotationHeader,
    };

    http.Response? lastResponse;
    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        final uri = Uri.parse(url);
        final current = _cachedSession;
        final headers = headersFor(
          current != null && _sameAccount(current, session)
              ? current
              : session,
        );
        final future = body != null
            ? http.post(uri, headers: headers, body: jsonEncode(body))
            : http.get(uri, headers: headers);
        final response = await future.timeout(const Duration(seconds: 20));

        final contentType = response.headers['content-type'] ?? '';
        final isHtml =
            contentType.contains('text/html') ||
            (response.bodyBytes.isNotEmpty &&
                String.fromCharCodes(
                  response.bodyBytes.take(64),
                ).toLowerCase().contains('<!doctype html'));

        if (isHtml && attempt < _maxRetries) {
          // HTML where a file was due: the session may be dead. Asked, never
          // answered with a password sign-in; a session that holds is tried
          // once more.
          if (!await refreshSession()) return response;
          continue;
        }

        if ([502, 503, 504].contains(response.statusCode) &&
            attempt < _maxRetries) {
          lastResponse = response;
          await Future.delayed(_baseDelay * attempt);
          continue;
        }

        return response;
      } catch (e) {
        if (attempt >= _maxRetries || !_isRetryableError(e)) rethrow;
        await Future.delayed(_baseDelay * attempt);
      }
    }

    if (lastResponse != null) return lastResponse;
    throw Exception('Request to $url failed after $_maxRetries attempts');
  }

  /// Returns the currently selected company ID from the session or preferences.
  static Future<int?> getSelectedCompanyId() async {
    final session = await getCurrentSession();
    if (session?.companyId != null) return session!.companyId;

    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt('selected_company_id');
    } catch (_) {
      return null;
    }
  }

  /// Returns the list of allowed company IDs from the session or preferences.
  static Future<List<int>> getSelectedAllowedCompanyIds() async {
    final session = await getCurrentSession();
    if (session != null && session.allowedCompanyIds.isNotEmpty) {
      return session.allowedCompanyIds;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('selected_allowed_company_ids') ?? [];
      return raw.map((e) => int.tryParse(e) ?? -1).where((e) => e > 0).toList();
    } catch (_) {
      return [];
    }
  }

  /// Persists a new company selection for the current session.
  static Future<void> updateCompanySelection({
    required int companyId,
    required List<int> allowedCompanyIds,
  }) async {
    final session = await getCurrentSession();
    if (session == null) return;

    List<int> finalAllowedIds = [...allowedCompanyIds];
    if (!finalAllowedIds.contains(companyId)) {
      finalAllowedIds.add(companyId);
    }

    final updatedSession = session.copyWith(
      selectedCompanyId: companyId,
      allowedCompanyIds: finalAllowedIds,
    );

    _cachedSession = updatedSession;
    await updatedSession.saveToPrefs();
    _onSessionUpdated?.call(updatedSession);
  }

  /// Clears the company selection from the current session.
  static Future<void> clearCompanySelection() async {
    final session = await getCurrentSession();
    if (session == null) return;

    final updatedSession = session.copyWith(
      selectedCompanyId: null,
      allowedCompanyIds: [],
    );

    _cachedSession = updatedSession;
    await updatedSession.saveToPrefs();
    _onSessionUpdated?.call(updatedSession);
  }

  /// Executes a `callKw` call with company context injected into `kwargs.context`.
  static Future<dynamic> callKwWithCompany(
    Map<String, dynamic> payload, {
    int? companyId,
    List<int>? allowedCompanyIds,
  }) async {
    final map = Map<String, dynamic>.from(payload);

    Map<String, dynamic> kwargs = {};
    final rawKwargs = map['kwargs'];
    if (rawKwargs is Map) {
      kwargs = rawKwargs.map((key, value) => MapEntry(key.toString(), value));
    }

    Map<String, dynamic> ctx = {};
    final rawCtx = kwargs['context'];
    if (rawCtx is Map) {
      ctx = rawCtx.map((key, value) => MapEntry(key.toString(), value));
    }

    int? selectedCompany = companyId;
    List<int>? allowed = allowedCompanyIds;

    if (selectedCompany == null || allowed == null) {
      final session = await getCurrentSession();
      selectedCompany ??= session?.companyId ?? await getSelectedCompanyId();
      allowed ??= session?.allowedCompanyIds.isNotEmpty == true
          ? session!.allowedCompanyIds
          : await getSelectedAllowedCompanyIds();
    }

    if (selectedCompany != null) {
      ctx['company_id'] = selectedCompany;

      // The selected company goes FIRST, not appended. Odoo derives
      // `env.company` from `allowed_company_ids[0]` and ignores the
      // `company_id` context key entirely for that purpose (verified in
      // `odoo/orm/environments.py` on 19, and the equivalent `odoo/api.py` on
      // 16/17/18). Appending it meant that for a user allowed [1, 3] who had
      // selected 3, every call still ran with `env.company` = 1 — so anything
      // the server scopes to the active company silently used the wrong one.
      // `hr`'s `res.users.employee_id`, for instance, is computed as the
      // employee whose `company_id == env.company.id`, which is why writing
      // the employee-backed `mobile_phone` could vanish without an error.
      ctx['allowed_company_ids'] = <int>[
        selectedCompany,
        ...{...allowed}..remove(selectedCompany),
      ];
    }

    kwargs['context'] = ctx;
    map['kwargs'] = kwargs;

    return callWithSession(
      (client) => client.callKw(map),
      repeatable: _onlyReads(map['method']),
    );
  }

  /// Clears the session, removes persisted tokens, and fires the
  /// [_onSessionCleared] callback.
  ///
  /// The session is ended on the server too (`/web/session/destroy`), under
  /// the id it has *now*: Odoo has usually rotated the one it was signed in
  /// with, and ending that one ends nothing. Fired without waiting, so a slow
  /// or unreachable server never delays the sign-out. [endedByServer] skips
  /// it: the server already ended the session.
  static Future<void> logout({bool endedByServer = false}) async {
    final session = _cachedSession ?? await getCurrentSession();
    if (session != null) {
      if (!endedByServer) {
        final clientId = _client?.sessionId?.id;
        final liveId = clientId != null && clientId.isNotEmpty
            ? clientId
            : session.sessionId;
        unawaited(
          endServerSession(serverUrl: session.serverUrl, sessionId: liveId),
        );
      }
      _checkInFlight = null;
      _checkKey = null;

      // Every key this account's password was ever written under — the
      // account-scoped one and both unscoped legacy patterns. Missing one
      // leaves a usable password behind after an explicit logout.
      for (final key in [
        AppSessionData.passwordKey(
          serverUrl: session.serverUrl,
          database: session.database,
          userLogin: session.odooSession.userLogin,
        ),
        'session_password_${session.userId}',
        'session_password_username_${session.odooSession.userLogin}',
      ]) {
        await SecureStorageService.instance.deletePassword(key);
      }
    }

    _client = null;
    _cachedSession = null;
    _lastAuthTime = null;

    ConnectivityService.instance.setCurrentServerUrl(null);

    try {
      await SessionStore.clearCurrent();
    } catch (_) {
      // Without `isLoggedIn`, removed below, the id is never read again.
    }
    final prefs = await SharedPreferences.getInstance();
    const keysToRemove = [
      'userLogin',
      // Written by older versions after a two-factor sign-in.
      'username',
      'url',
      'database',
      'serverUrl',
      'userId',
      'expiresAt',
      'isLoggedIn',
      'selected_company_id',
      'selected_allowed_company_ids',
      'pending_company_id',
      // The full session payload, and the two scalars that travel with it.
      // Left behind, the logged-out user's name, partner id and company list
      // would stay readable on disk.
      'odoo_session_json',
      'isStockUser',
      'version',
    ];
    for (final key in keysToRemove) {
      await prefs.remove(key);
    }

    _onSessionCleared?.call();
  }

  /// Clears the cached [OdooClient] so the next call re-authenticates.
  static void clearClientCache() {
    _client = null;
    _lastAuthTime = null;
  }

  /// Returns the last server URL used, or null if none is stored.
  static Future<String?> getLastServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('lastServerUrl');
  }

  /// Returns the last database name used, or null if none is stored.
  static Future<String?> getLastDatabase() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('lastDatabase');
  }

  /// Persists the last-used server URL and database name.
  static Future<void> setLastServerInfo({
    required String serverUrl,
    required String database,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastServerUrl', serverUrl);
    await prefs.setString('lastDatabase', database);
  }

  /// Persists a session constructed from an existing [OdooClient] and
  /// [OdooSession] obtained externally (e.g. via OTP flow).
  static Future<void> saveSessionFromExistingSession(
    OdooClient client,
    OdooSession session,
    String serverUrl,
    String password,
  ) async {
    final sessionData = AppSessionData(
      odooSession: session,
      password: password,
      serverUrl: serverUrl,
      database: session.dbName,
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
      selectedCompanyId: session.companyId,
      isStockUser: false,
      allowedCompanyIds: session.allowedCompanies.map((s) => s.id).toList(),
      // Same reason it is set in [authenticate]: a session recorded without
      // a version leaves [OdooVersion] to discover it with an extra RPC, and
      // to fall back to a default that picks the wrong field names on 16/17
      // if that discovery fails. This is the 2FA/QR import path, so it needs
      // it just as much as the password one.
      version: session.serverVersion,
    );

    await sessionData.saveToPrefs();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastServerUrl', serverUrl);
    await prefs.setString('lastDatabase', session.dbName);

    _client = client;
    _cachedSession = sessionData;
    _lastAuthTime = DateTime.now();

    ConnectivityService.instance.setCurrentServerUrl(serverUrl);
    _onSessionUpdated?.call(sessionData);
  }
}
