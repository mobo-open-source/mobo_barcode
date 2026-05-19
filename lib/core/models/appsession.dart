import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/secure_storage_service.dart';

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

  /// Persists session fields to [SharedPreferences] and the password to
  /// [SecureStorageService].
  Future<void> saveToPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('sessionId', odooSession.id);
    await prefs.setString('userLogin', odooSession.userLogin);
    await prefs.setString('database', database);
    await prefs.setString('serverUrl', serverUrl);
    await prefs.setInt('userId', odooSession.userId);
    await prefs.setBool('isStockUser', isStockUser);
    await prefs.setString('version', version.toString());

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

    await SecureStorageService.instance.storePassword(
      'session_password_username_${odooSession.userLogin}',
      password,
    );
    await SecureStorageService.instance.storePassword(
      'session_password_${odooSession.userId}',
      password,
    );
  }

  /// Reconstructs an [AppSessionData] from [SharedPreferences] and secure
  /// storage. Returns null if no valid session is found.
  static Future<AppSessionData?> fromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isLoggedIn = prefs.getBool('isLoggedIn') ?? false;
      if (!isLoggedIn) return null;

      final sessionId = prefs.getString('sessionId');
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

      String? password = await SecureStorageService.instance.getPassword(
        'session_password_username_$userLogin',
      );
      if (password == null || password.isEmpty) {
        password = await SecureStorageService.instance.getPassword(
          'session_password_$userId',
        );
      }
      if (password == null || password.isEmpty) return null;

      DateTime? expiresAt;
      final expiresAtStr = prefs.getString('expiresAt');
      if (expiresAtStr != null && expiresAtStr.isNotEmpty) {
        try {
          expiresAt = DateTime.parse(expiresAtStr);
        } catch (_) {}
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

      final odooSession = OdooSession(
        id: sessionId!,
        userId: userId!,
        partnerId: 0,
        companyId: companyId ?? 0,
        allowedCompanies: [],
        userLogin: userLogin!,
        userName: '',
        userLang: 'en_US',
        userTz: 'UTC',
        isSystem: false,
        dbName: database!,
        serverVersion: version,
      );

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
