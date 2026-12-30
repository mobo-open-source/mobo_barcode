import 'dart:convert';

import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/odoo_server_database.dart';
import '../services/secure_storage_service.dart';
import '../services/session_store.dart';

/// Extended session model that augments [OdooSession] with app-specific
/// metadata such as the server URL, password, company selection, and
/// stock-user permission flag.
class AppSessionData {
  /// The raw Odoo RPC session object.
  final OdooSession odooSession;

  /// Plaintext password stored securely for session refresh.
  final String password;

  /// Base URL of the connected Odoo server.
  final String serverUrl;

  /// Name of the active Odoo database.
  final String database;

  /// Optional expiry timestamp for the session.
  final DateTime? expiresAt;

  /// ID of the company currently selected by the user.
  final int? selectedCompanyId;

  /// IDs of all companies the user is allowed to switch to.
  final List<int> allowedCompanyIds;

  /// Whether the user has stock/warehouse access rights.
  final bool isStockUser;

  /// Odoo server version string.
  final String? version;

  const AppSessionData({
    required this.odooSession,
    required this.password,
    required this.serverUrl,
    required this.database,
    this.expiresAt,
    this.selectedCompanyId,
    this.allowedCompanyIds = const [],
    this.isStockUser = false,
    this.version,
  });

  /// Returns true if [expiresAt] is set and has already passed.
  bool get isExpired =>
      expiresAt != null ? DateTime.now().isAfter(expiresAt!) : false;

  /// Convenience accessor for the Odoo user login name.
  String get userLogin => odooSession.userLogin;

  /// Convenience accessor for the Odoo user ID.
  int get userId => odooSession.userId;

  /// Convenience accessor for the Odoo session token.
  String get sessionId => odooSession.id;

  /// Returns [selectedCompanyId] if set, otherwise falls back to the session's
  /// default company ID.
  int get companyId => selectedCompanyId ?? odooSession.companyId;

  /// Returns a copy of this session with the given fields replaced.
  AppSessionData copyWith({
    OdooSession? odooSession,
    String? password,
    String? serverUrl,
    String? database,
    DateTime? expiresAt,
    int? selectedCompanyId,
    List<int>? allowedCompanyIds,
    bool? isStockUser,
    String? version,
  }) {
    return AppSessionData(
      odooSession: odooSession ?? this.odooSession,
      password: password ?? this.password,
      serverUrl: serverUrl ?? this.serverUrl,
      database: database ?? this.database,
      expiresAt: expiresAt ?? this.expiresAt,
      selectedCompanyId: selectedCompanyId ?? this.selectedCompanyId,
      allowedCompanyIds: allowedCompanyIds ?? this.allowedCompanyIds,
      isStockUser: isStockUser ?? this.isStockUser,
      version: version ?? this.version,
    );
  }

  /// Key holding the complete [OdooSession] payload.
  ///
  /// The flat keys written beside it can only carry a handful of scalars.
  /// Everything they leave out — partner id, display name, language,
  /// timezone, the is-system flag, and the allowed-company list with its
  /// names — used to be rebuilt from placeholders on the next cold start
  /// (`partnerId: 0`, `userLang: 'en_US'`, `userTz: 'UTC'`, no companies),
  /// silently replacing the real user's data with defaults.
  static const String _kSessionJson = 'odoo_session_json';

  /// Secure-storage key holding this account's password.
  ///
  /// Scoped to server, database *and* login, because none of those is unique
  /// on its own: `admin` is user id 2 on virtually every Odoo database, so
  /// the older `session_password_<userId>` and
  /// `session_password_username_<login>` keys collide the moment a second
  /// account is added, and whichever session restored last would be handed
  /// the other account's password.
  static String passwordKey({
    required String serverUrl,
    required String database,
    required String userLogin,
  }) {
    final server = serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return 'session_password::$server::$database::$userLogin';
  }

  /// This session's own [passwordKey].
  String get _passwordKey => passwordKey(
        serverUrl: serverUrl,
        database: database,
        userLogin: odooSession.userLogin,
      );

  /// [session] as JSON with its id left out, fit for plain storage.
  static String sessionJsonWithoutId(OdooSession session) =>
      jsonEncode({...session.toJson(), 'id': ''});

  /// Persists session fields to [SharedPreferences], and the password and the
  /// session id to secure storage.
  Future<void> saveToPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    // Written first and read back first: this is the lossless copy, and the
    // flat keys below exist only so a build older than this one — and
    // `OdooSessionManager`, which reads `isLoggedIn` directly — keep working.
    // The id signs in on its own, so it goes to secure storage instead.
    await prefs.setString(_kSessionJson, sessionJsonWithoutId(odooSession));
    await SessionStore.saveCurrent(odooSession.id);
    await prefs.setString('userLogin', odooSession.userLogin);
    await prefs.setString('database', database);
    await prefs.setString('serverUrl', serverUrl);
    await OdooServerDatabase.rememberDatabase(serverUrl, database);
    await prefs.setInt('userId', odooSession.userId);
    await prefs.setBool('isStockUser', isStockUser);
    // Persist '' rather than the string 'null' when unknown, so readers can
    // tell "not recorded" from a real version.
    await prefs.setString('version', version ?? '');

    if (expiresAt != null) {
      await prefs.setString('expiresAt', expiresAt!.toIso8601String());
    } else {
      await prefs.remove('expiresAt');
    }

    if (selectedCompanyId != null) {
      await prefs.setInt('selected_company_id', selectedCompanyId!);
    } else {
      await prefs.remove('selected_company_id');
    }

    await prefs.setStringList(
      'selected_allowed_company_ids',
      allowedCompanyIds.map((e) => e.toString()).toList(),
    );
    await prefs.setBool('isLoggedIn', true);

    await SecureStorageService.instance.storePassword(_passwordKey, password);
    // The two unscoped keys are still written so a downgrade to an older
    // build can still find the password; [fromPrefs] only falls back to them
    // when the scoped key is absent.
    await SecureStorageService.instance.storePassword(
      'session_password_username_${odooSession.userLogin}',
      password,
    );
    await SecureStorageService.instance.storePassword(
      'session_password_${odooSession.userId}',
      password,
    );
  }

  /// Rebuilds the full [OdooSession] from the stored payload, or null when
  /// there is none, it cannot be parsed, or it describes a different account
  /// than the flat keys do.
  ///
  /// The identity check is what keeps a payload left behind by a half-written
  /// account switch from being restored over the account the flat keys name:
  /// the two are written together, so disagreeing means one of them is stale,
  /// and the flat keys are the ones the rest of the app already trusts.
  static OdooSession? _restoreOdooSession(
    String? raw, {
    required int userId,
    required String database,
    required String sessionId,
  }) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final restored = OdooSession.fromJson(Map<String, dynamic>.from(decoded));
      if (restored.userId != userId || restored.dbName != database) return null;
      // The id in secure storage is the authoritative one — it is what every
      // existing caller validates against, and newer payloads leave it out.
      return restored.id == sessionId
          ? restored
          : restored.updateSessionId(sessionId);
    } catch (_) {
      return null;
    }
  }

  /// Reconstructs an [AppSessionData] from [SharedPreferences] and secure
  /// storage. Returns null if no valid session is found.
  static Future<AppSessionData?> fromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isLoggedIn = prefs.getBool('isLoggedIn') ?? false;
      if (!isLoggedIn) return null;

      final storedId = await SessionStore.current();
      final sessionId = storedId.isEmpty ? null : storedId;
      final userLogin = prefs.getString('userLogin');
      final database = prefs.getString('database');
      String? serverUrl = prefs.getString('serverUrl');
      final userId = prefs.getInt('userId');
      final isStockUser = prefs.getBool('isStockUser') ?? false;
      final version = prefs.getString('version') ?? '';

      if ([sessionId, userLogin, database, serverUrl, userId].contains(null)) {
        return null;
      }

      serverUrl = serverUrl!.trim();
      if (!serverUrl.startsWith('http://') &&
          !serverUrl.startsWith('https://')) {
        serverUrl = 'https://$serverUrl';
      }

      final scopedKey = passwordKey(
        serverUrl: serverUrl,
        database: database!,
        userLogin: userLogin!,
      );
      String? password =
          await SecureStorageService.instance.getPassword(scopedKey);
      var fromLegacyKey = false;
      if (password == null || password.isEmpty) {
        password = await SecureStorageService.instance.getPassword(
          'session_password_username_$userLogin',
        );
        fromLegacyKey = password?.isNotEmpty == true;
      }
      if (password == null || password.isEmpty) {
        password = await SecureStorageService.instance.getPassword(
          'session_password_$userId',
        );
        fromLegacyKey = password?.isNotEmpty == true;
      }
      if (password == null || password.isEmpty) return null;
      if (fromLegacyKey) {
        // Copied to the scoped key on first use, so an install that predates
        // it stops depending on the colliding ones from here on.
        await SecureStorageService.instance.storePassword(scopedKey, password);
      }

      DateTime? expiresAt;
      final expiresAtStr = prefs.getString('expiresAt');
      if (expiresAtStr != null && expiresAtStr.isNotEmpty) {
        try {
          expiresAt = DateTime.parse(expiresAtStr);
        } catch (_) {
          // An unreadable date counts as no date.
        }
      }

      int? companyId;
      if (prefs.containsKey('selected_company_id')) {
        companyId = prefs.getInt('selected_company_id');
      }

      final allowedRaw =
          prefs.getStringList('selected_allowed_company_ids') ?? const [];
      final allowed = allowedRaw
          .map((e) => int.tryParse(e) ?? -1)
          .where((e) => e > 0)
          .toList();

      final odooSession = _restoreOdooSession(
            prefs.getString(_kSessionJson),
            userId: userId!,
            database: database,
            sessionId: sessionId!,
          ) ??
          // Nothing stored, or stored by a build that predates the payload.
          // The placeholders below are all this shape can offer; a single
          // authenticated call refreshes them for good.
          OdooSession(
            id: sessionId,
            userId: userId,
            partnerId: 0,
            companyId: companyId ?? 0,
            allowedCompanies: [],
            userLogin: userLogin,
            userName: '',
            userLang: 'en_US',
            userTz: 'UTC',
            isSystem: false,
            dbName: database,
            serverVersion: version,
          );

      if (prefs.getString(_kSessionJson)?.contains(sessionId) ?? false) {
        // Written by a version that kept the id in it.
        await prefs.setString(_kSessionJson, sessionJsonWithoutId(odooSession));
      }

      return AppSessionData(
        odooSession: odooSession,
        password: password,
        serverUrl: serverUrl,
        database: database,
        expiresAt: expiresAt,
        selectedCompanyId: companyId,
        allowedCompanyIds: allowed,
        isStockUser: isStockUser,
        version: version,
      );
    } catch (e) {
      return null;
    }
  }
}
