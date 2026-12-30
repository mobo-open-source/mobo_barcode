import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../../core/network/device_user_agent.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/odoo/database_expiry.dart';
import '../../../core/security/server_trust.dart';
import '../../../core/services/barcode_access_service.dart';
import '../../../core/services/odoo_server_database.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/session_service.dart';

/// The set of outcomes that a [LoginProvider.login] call can produce.
/// Thrown when the server responds successfully but database listing is
/// disabled (Odoo returns a JSON-RPC error, or a null result, for
/// `/web/database/list`).
class DatabaseListingDisabledException implements Exception {
  final String message;
  const DatabaseListingDisabledException(this.message);

  static const disabledMessage =
      'The database manager has been disabled by the administrator.';

  @override
  String toString() => message;
}

/// How a sign-in ended.
enum LoginResult {
  /// Authentication succeeded.
  success,

  /// The server requires a TOTP or email OTP before access is granted.
  twoFactorRequired,

  /// The supplied credentials were rejected by the server.
  invalidCredentials,

  /// A network-level error (socket, timeout) prevented the request.
  networkError,

  /// Credentials were valid, but the database's subscription has expired.
  /// [LoginProvider.errorMessage] holds the user-facing text; nothing of this
  /// attempt was saved.
  databaseExpired,

  /// Credentials were valid, but the server does not have the required
  /// barcode module installed. [LoginProvider.errorMessage] holds the
  /// user-facing text; the login this attempt would have created has
  /// already been undone.
  moduleMissing,

  /// Credentials were valid, but the user is a portal user or lacks
  /// Inventory access. [LoginProvider.errorMessage] holds the user-facing
  /// text; the login this attempt would have created has already been
  /// undone.
  accessDenied,
}

/// Manages all state and business logic for the login flow, including
/// server URL history, database list fetching, credential validation,
/// and the actual Odoo authentication call.
class LoginProvider with ChangeNotifier {
  /// Form key used to validate the login form fields.
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();

  /// Why the last attempt was refused, when it returned
  /// [LoginResult.accessDenied] — the UI needs the reason itself, not just
  /// [errorMessage], to show the portal-specific wording in its dialog.
  AccessDenial? accessDenial;

  /// The module the server lacks, set with [LoginResult.moduleMissing].
  RequiredModule? missingModule;

  /// Whether the server URL has been validated and a database list fetched.
  bool urlCheck = false;

  /// Whether credential/database fields should be disabled during a request.
  bool disableFields = false;

  /// The currently selected Odoo database name.
  String? database;

  /// True when the database list is hidden (`list_db = False`) but the server
  /// picks its own database (`db_name` / `dbfilter`): nothing to choose or
  /// type, the user just continues and the name is resolved at sign-in.
  bool autoDatabase = false;

  /// What the next screens receive; empty means "the server picks".
  String get databaseForSignIn => autoDatabase ? '' : (database ?? '');

  /// The last error message to surface to the user, or null when clean.
  String? errorMessage;

  /// Whether an authentication request is in progress.
  bool isLoading = false;

  /// Whether a database-list fetch is in progress.
  bool isLoadingDatabases = false;

  /// The list of database names returned by the server.
  List<String> dropdownItems = [];

  /// The active Odoo client, set after a successful session-based login.
  OdooClient? client;

  /// Whether the password field is currently obscured.
  bool obscurePassword = true;

  List<String> _previousUrls = [];

  /// Previously used server URLs, most-recent first, used for autocomplete.
  List<String> get previousUrls => _previousUrls;

  final Map<String, String> _serverDatabaseMap = {};

  bool _disposed = false;

  /// Counts the lookups, and the edits that outdate one. The URL is checked
  /// while it is being typed, and a check of a half-typed one can fail long
  /// after the full URL was found: only the latest may report.
  int _databaseCheck = 0;

  /// How long a server may take to list its databases.
  static const Duration _listTimeout = Duration(seconds: 20);
  String _selectedProtocol = 'https://';

  /// The protocol prefix ('https://' or 'http://') currently selected.
  String get selectedProtocol => _selectedProtocol;

  bool _isInitialized = false;

  /// Whether the provider has finished loading saved credentials from storage.
  bool get isInitialized => _isInitialized;

  /// Controller for the server URL input field.
  final TextEditingController urlController = TextEditingController();

  /// Controller for the email/username input field.
  final TextEditingController emailController = TextEditingController();

  /// Controller for the password input field.
  final TextEditingController passwordController = TextEditingController();

  LoginProvider() {
    _loadSavedCredentials();
  }

  String? _resolveSavedDatabaseForUrl(String fullUrl) {
    if (_serverDatabaseMap.containsKey(fullUrl)) {
      return _serverDatabaseMap[fullUrl];
    }

    String alt;
    if (fullUrl.startsWith('https://')) {
      alt = 'http://${fullUrl.substring(8)}';
    } else if (fullUrl.startsWith('http://')) {
      alt = 'https://${fullUrl.substring(7)}';
    } else {
      alt = 'https://$fullUrl';
      if (_serverDatabaseMap.containsKey(alt)) return _serverDatabaseMap[alt];
      alt = 'http://$fullUrl';
      if (_serverDatabaseMap.containsKey(alt)) return _serverDatabaseMap[alt];
      return null;
    }
    if (_serverDatabaseMap.containsKey(alt)) {
      return _serverDatabaseMap[alt];
    }

    String stripSlash(String u) => u.endsWith('/') ? u.substring(0, u.length - 1) : u;
    final noSlash = stripSlash(fullUrl);
    if (_serverDatabaseMap.containsKey(noSlash)) {
      return _serverDatabaseMap[noSlash];
    }
    final altNoSlash = stripSlash(alt);
    if (_serverDatabaseMap.containsKey(altNoSlash)) {
      return _serverDatabaseMap[altNoSlash];
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    urlController.dispose();
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Toggles the password field between visible and obscured.
  void togglePasswordVisibility() {
    obscurePassword = !obscurePassword;
    _safeNotifyListeners();
  }

  /// Drops [errorMessage] and nothing else, for when the user edits what the
  /// error was about.
  ///
  /// The server setup screen mirrors [errorMessage] into what it shows, so
  /// clearing only its own copy lets the next rebuild put the old message
  /// straight back.
  void clearError() {
    if (errorMessage == null) return;
    errorMessage = null;
    _safeNotifyListeners();
  }

  /// Updates the selected protocol prefix and notifies listeners.
  void setProtocol(String protocol) {
    _selectedProtocol = protocol;
    _safeNotifyListeners();
  }

  /// Sets [isLoading] and [disableFields] together and notifies listeners.
  ///
  /// Used by [CredentialsScreen]'s add-account flow, which drives the same
  /// [isLoading]-backed [LoginButton] as [login] but runs its own request
  /// outside this class and so cannot reach the private
  /// [_safeNotifyListeners].
  void setBusy(bool busy) {
    isLoading = busy;
    disableFields = busy;
    _safeNotifyListeners();
  }

  /// Persists [fullUrl] (including protocol) to the server URL history
  /// immediately, so autocomplete works before the first successful login.
  Future<void> seedUrlToHistory(String fullUrl) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (fullUrl.isEmpty) return;
      List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
      String u = fullUrl.endsWith('/') ? fullUrl.substring(0, fullUrl.length - 1) : fullUrl;
      urls.removeWhere((e) => e == u);
      urls.insert(0, u);
      if (urls.length > 10) {
        urls = urls.take(10).toList();
      }
      await prefs.setStringList('previous_server_urls', urls);
      _previousUrls = urls;
      _safeNotifyListeners();
    } catch (_) {
      // Only the list of suggestions.
    }
  }

  Future<void> _loadSavedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final historyUrls = prefs.getStringList('previous_server_urls') ?? [];

      final Set<String> orderedUnique = <String>{};

      String normalize(String url) {
        String u = url.trim();
        if (u.isEmpty) return u;
        if (!u.startsWith('http://') && !u.startsWith('https://')) {
          u = '$_selectedProtocol$u';
        }
        if (u.endsWith('/')) u = u.substring(0, u.length - 1);
        return u;
      }

      void addUrl(String? url) {
        if (url == null) return;
        final normalized = normalize(url);
        if (normalized.isEmpty) return;
        orderedUnique.add(normalized);
      }

      try {
        final lastFromPrefs = prefs.getString('lastServerUrl');
        if (lastFromPrefs != null && lastFromPrefs.isNotEmpty) {
          addUrl(lastFromPrefs);
        } else {
          final lastViaMgr = await OdooSessionManager.getLastServerUrl();
          addUrl(lastViaMgr);
        }
      } catch (_) {
        // No suggestion from this source.
      }

      try {
        final current = await OdooSessionManager.getCurrentSession();
        addUrl(current?.serverUrl);
      } catch (_) {
        // No suggestion from this source.
      }

      try {
        final accounts = SessionService.instance.storedAccounts;
        for (final acc in accounts) {
          addUrl(acc['url']?.toString());
          addUrl(acc['serverUrl']?.toString());
        }
      } catch (_) {
        // No suggestion from this source.
      }

      for (final u in historyUrls) {
        addUrl(u);
      }

      _previousUrls = orderedUnique.toList();

      try {
        final rawMap = prefs.getString('server_db_map');
        if (rawMap != null && rawMap.isNotEmpty) {
          final Map<String, dynamic> decoded = Map<String, dynamic>.from(
            jsonDecode(rawMap),
          );
          decoded.forEach((k, v) {
            if (v is String && v.isNotEmpty) {
              _serverDatabaseMap[k] = v;
            }
          });
        }
      } catch (_) {
        // The database is then asked for, or read from the server.
      }

      try {
        final mappingKeys = prefs.getKeys().where(
              (key) => key.startsWith('server_db_'),
        );
        for (final key in mappingKeys) {
          final serverUrl = key.substring(10);
          final dbName = prefs.getString(key);
          if (dbName != null) {
            _serverDatabaseMap[serverUrl] = dbName;
          }
        }
      } catch (_) {
        // The database is then asked for, or read from the server.
      }

      final lastServer = prefs.getString('lastServerUrl');
      final lastDb = prefs.getString('lastDatabase');
      if ((lastServer != null && lastServer.isNotEmpty) &&
          (lastDb != null && lastDb.isNotEmpty)) {
        _serverDatabaseMap[lastServer] = lastDb;
      }

      if (_previousUrls.isNotEmpty && urlController.text.isEmpty) {
        final fullUrl = _previousUrls.first;

        _selectedProtocol = extractProtocol(fullUrl);
        urlController.text = extractDomain(fullUrl);

        Future.microtask(() {
          if (isValidUrl(urlController.text)) {
            fetchDatabaseList();
          }
        });
      }

      _isInitialized = true;
      _safeNotifyListeners();
    } catch (e) {
      _isInitialized = true;
      _safeNotifyListeners();
    }
  }

  Future<void> _saveCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final fullUrl = getFullUrl();

      List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
      if (fullUrl.isNotEmpty && !urls.contains(fullUrl)) {
        urls.insert(0, fullUrl);
        if (urls.length > 10) {
          urls = urls.take(10).toList();
        }
        await prefs.setStringList('previous_server_urls', urls);
        _previousUrls = urls;
      }

      if (fullUrl.isNotEmpty && database != null && database!.isNotEmpty) {
        await prefs.setString('server_db_$fullUrl', database!);
        _serverDatabaseMap[fullUrl] = database!;

        try {
          final existing = prefs.getString('server_db_map');
          final Map<String, dynamic> map = existing != null && existing.isNotEmpty
              ? Map<String, dynamic>.from(jsonDecode(existing))
              : <String, dynamic>{};
          map[fullUrl] = database!;
          await prefs.setString('server_db_map', jsonEncode(map));
        } catch (_) {
          // Only saves choosing the database next time.
        }
      }
    } catch (_) {
      // Only saves typing the address next time.
    }
  }

  String _normalizeUrl(String url) {
    String normalizedUrl = url.trim();
    if (!normalizedUrl.startsWith('http://') &&
        !normalizedUrl.startsWith('https://')) {
      normalizedUrl = '$_selectedProtocol$normalizedUrl';
    }
    if (normalizedUrl.endsWith('/')) {
      normalizedUrl = normalizedUrl.substring(0, normalizedUrl.length - 1);
    }
    return normalizedUrl;
  }

  /// Returns the full URL (protocol + domain) from the current controller text.
  String getFullUrl() {
    final url = urlController.text.trim();
    if (url.isEmpty) return '';
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return url;
    }
    return '$_selectedProtocol$url';
  }

  /// Extracts the protocol prefix from [fullUrl], defaulting to
  /// [selectedProtocol] when none is found.
  String extractProtocol(String fullUrl) {
    if (fullUrl.startsWith('https://')) return 'https://';
    if (fullUrl.startsWith('http://')) return 'http://';
    return _selectedProtocol;
  }

  /// Strips the protocol prefix from [fullUrl] and returns only the domain.
  String extractDomain(String fullUrl) {
    if (fullUrl.startsWith('https://')) return fullUrl.substring(8);
    if (fullUrl.startsWith('http://')) return fullUrl.substring(7);
    return fullUrl;
  }

  /// Splits [fullUrl] into its protocol and domain components and populates
  /// [selectedProtocol] and [urlController] accordingly.
  void setUrlFromFullUrl(String fullUrl) {
    final protocol = extractProtocol(fullUrl);
    final domain = extractDomain(fullUrl);
    _selectedProtocol = protocol;
    urlController.text = domain;
  }

  /// Resets all form fields and state to their initial empty values.
  void clearForm() {
    _databaseCheck++;
    urlController.clear();
    emailController.clear();
    passwordController.clear();
    database = null;
    dropdownItems.clear();
    urlCheck = false;
    errorMessage = null;
    isLoading = false;
    isLoadingDatabases = false;
    disableFields = false;
    _safeNotifyListeners();
  }

  /// Contacts the server and populates [dropdownItems] with the available
  /// database names, applying smart auto-selection based on saved history.
  Future<void> fetchDatabaseList() async {
    if (_disposed) return;
    final check = ++_databaseCheck;
    bool outdated() => _disposed || check != _databaseCheck;
    isLoadingDatabases = false;

    if (urlController.text.trim().isEmpty) {
      _resetDatabaseState();
      errorMessage = 'Please enter a server URL first.';
      _safeNotifyListeners();
      return;
    }

    if (!isValidUrl(urlController.text.trim())) {
      _resetDatabaseState();
      errorMessage = 'Please enter a valid server URL.';
      _safeNotifyListeners();
      return;
    }

    final String? previousSelection = database;

    isLoadingDatabases = true;
    urlCheck = false;
    autoDatabase = false;
    errorMessage = null;
    dropdownItems.clear();
    _safeNotifyListeners();

    try {
      final baseUrl = _normalizeUrl(urlController.text);

      final HttpClient httpClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..idleTimeout = const Duration(seconds: 10)
        ..maxConnectionsPerHost = 5;
      dynamic jsonResponse;
      FormatException? notJson;
      try {
        final listUri = Uri.parse('$baseUrl/web/database/list');
        // The first contact with a server: a certificate the device does not
        // trust is shown to the user here, before any password is sent.
        final responseBody = await ServerTrust.withApproval(
          listUri,
          () => () async {
            final request = await httpClient.postUrl(listUri);
            request.headers.set('Content-Type', 'application/json');
            request.headers.set('User-Agent', DeviceUserAgent.value);
            request.write(jsonEncode({'jsonrpc': '2.0', 'method': 'call', 'params': {}, 'id': 1}));
            final response = await request.close();
            return response.transform(utf8.decoder).join();
          }().timeout(_listTimeout),
        );
        jsonResponse = jsonDecode(responseBody);
      } on FormatException catch (e) {
        // Not a JSON answer, e.g. a proxy that blocks `/web/database/*`. The
        // server behind it may still pick its own database, checked below.
        notJson = e;
      } finally {
        httpClient.close(force: true);
      }
      if (outdated()) return;

      // Odoo returns a JSON-RPC error object (no "result" key at all) when
      // database listing is disabled server-side — a common production
      // setting (e.g. Odoo Online/odoo.sh). Reading `jsonResponse['result']`
      // straight into `as List` in that case casts `null`, which throws a
      // bare TypeError that the generic `catch (e)` below used to relabel
      // with no detail at all. Checked explicitly here instead, surfacing
      // the server's own error text the same way the reference
      // implementation does.
      // Listing disabled (`list_db = False`) answers with a JSON-RPC error or
      // no result. Then, in order: the database the server picks itself
      // (`db_name` / single-match `dbfilter`), the one last signed into on
      // this server from this device, otherwise an error.
      final listDisabled = jsonResponse is Map && jsonResponse['error'] != null;
      final result =
          listDisabled || jsonResponse is! Map ? null : jsonResponse['result'];
      final dbList =
          result is List ? result.map((db) => db.toString()).toList() : <String>[];
      if (dbList.isEmpty) {
        final serverPicks =
            await OdooServerDatabase.serverPicksDatabase(baseUrl);
        if (outdated()) return;
        if (serverPicks) {
          autoDatabase = true;
          database = null;
          urlCheck = true;
        } else {
          final remembered = await OdooServerDatabase.rememberedDatabase(baseUrl);
          if (outdated()) return;
          if (remembered != null) {
            database = remembered;
            urlCheck = true;
          } else {
            if (notJson != null) throw notJson;
            errorMessage = listDisabled || result == null
                ? DatabaseListingDisabledException.disabledMessage
                : 'No databases found on this server.';
            urlCheck = false;
          }
        }
      } else {
        final uniqueDbList = dbList.toSet().toList();
        uniqueDbList.sort((a, b) => a.toString().compareTo(b.toString()));
        dropdownItems = uniqueDbList.map((e) => e.toString()).toList();
        urlCheck = true;

        try {
          final prefs = await SharedPreferences.getInstance();
          if (outdated()) return;
          final fullUrl = getFullUrl();
          if (fullUrl.isNotEmpty) {
            List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
            if (!urls.contains(fullUrl)) {
              urls.insert(0, fullUrl);
              if (urls.length > 10) {
                urls = urls.take(10).toList();
              }
              await prefs.setStringList('previous_server_urls', urls);
              _previousUrls = urls;
            }
          }
        } catch (_) {
          // Only the list of suggestions.
        }
        if (outdated()) return;

        final fullUrl = getFullUrl();
        final savedDatabase = _resolveSavedDatabaseForUrl(fullUrl);

        if (savedDatabase != null && dropdownItems.contains(savedDatabase)) {
          database = savedDatabase;
        } else if (previousSelection != null &&
            dropdownItems.contains(previousSelection)) {
          database = previousSelection;
        } else {
          try {
            final lastUrl = await OdooSessionManager.getLastServerUrl();
            final lastDb = await OdooSessionManager.getLastDatabase();
            if (outdated()) return;

            String normalize(String u) {
              String x = u.trim();
              if (x.endsWith('/')) x = x.substring(0, x.length - 1);
              return x;
            }

            bool urlsMatch(String? a, String? b) {
              if (a == null || b == null) return false;
              final A = normalize(a);
              final B = normalize(b);
              String stripProto(String s) => s
                  .replaceFirst(RegExp('^https?://'), '');
              return stripProto(A) == stripProto(B);
            }

            if (lastUrl != null && lastDb != null &&
                dropdownItems.contains(lastDb) &&
                urlsMatch(lastUrl, fullUrl)) {
              database = lastDb;
            }
          } catch (_) {
            // The database is then the user's to choose.
          }

          // Also in place of one kept from another server that this one does
          // not have.
          if (!dropdownItems.contains(database)) {
            database = uniqueDbList.first.toString();
          }
        }
      }
    } on UntrustedCertificateException {
      if (outdated()) return;
      errorMessage = UntrustedCertificateException.userMessage;
      _resetDatabaseState();
    } on HandshakeException {
      if (outdated()) return;
      errorMessage =
          'Secure connection failed. The server may not support HTTPS. '
          'Check the address and port, or contact your administrator.';
      _resetDatabaseState();
    } on SocketException catch (e) {
      if (outdated()) return;
      final msg = e.toString().toLowerCase();
      if (msg.contains('network is unreachable') ||
          msg.contains('no route to host')) {
        errorMessage =
            'No internet connection. Please check your network settings and try again.';
      } else if (msg.contains('connection refused')) {
        errorMessage =
            'Connection refused. Please verify the server URL and port are correct, '
            'and that the server is running.';
      } else if (msg.contains('connection timed out') ||
          msg.contains('timed out')) {
        errorMessage =
            'Connection timed out. The server may be slow or unreachable. Please try again.';
      } else if (msg.contains('host lookup failed') ||
          msg.contains('failed host lookup')) {
        errorMessage =
            'Server not found. Please check the server URL for typos and verify your DNS settings.';
      } else if (msg.contains('ssl') ||
          msg.contains('certificate') ||
          msg.contains('tls')) {
        errorMessage =
            'SSL certificate error. Contact your administrator about the '
            'server certificate.';
      } else {
        errorMessage =
            'Network error. Please check your internet connection and server URL.';
      }
      _resetDatabaseState();
    } on TimeoutException {
      if (outdated()) return;
      errorMessage =
          'Connection timed out. The server may be slow or unreachable. '
          'Try switching between HTTP and HTTPS, then try again.';
      _resetDatabaseState();
    } on TlsException {
      if (outdated()) return;
      errorMessage =
          'TLS/SSL error. The server certificate may be invalid or the server '
          'does not support HTTPS. Try switching to HTTP.';
      _resetDatabaseState();
    } on OdooException catch (e) {
      if (outdated()) return;
      errorMessage = _formatOdooError(e);
      _resetDatabaseState();
    } on DatabaseListingDisabledException catch (e) {
      if (outdated()) return;
      errorMessage = e.message;
      _resetDatabaseState();
    } on FormatException catch (e) {
      if (outdated()) return;
      final msg = e.toString().toLowerCase();
      // The raw exception (a FormatException whose message is often the
      // server's own HTML error page, doctype and all) must never reach the
      // user directly — shown as a short, actionable sentence instead.
      errorMessage = (msg.contains('html') ||
              msg.contains('<!doctype') ||
              msg.contains('<html'))
          ? 'Invalid server response. This may not be an Odoo server. '
              'Check if HTTPS should be HTTP.'
          : 'Server returned an unexpected data format. '
              'Please verify this is a valid Odoo server URL.';
      _resetDatabaseState();
    } on HttpException catch (e) {
      if (outdated()) return;
      final msg = e.message.toLowerCase();
      errorMessage = (msg.contains('301') ||
              msg.contains('302') ||
              msg.contains('redirect'))
          ? 'Server redirected the request. Try switching between HTTP and HTTPS.'
          : 'HTTP error. Please verify the server URL is correct.';
      _resetDatabaseState();
    } catch (e) {
      if (outdated()) return;
      final msg = e.toString().toLowerCase();
      if (msg.contains('ssl') ||
          msg.contains('certificate') ||
          msg.contains('tls') ||
          msg.contains('handshake')) {
        errorMessage = 'SSL/Certificate error. Try switching from HTTPS to HTTP '
            'or contact your administrator.';
      } else if (msg.contains('http') && msg.contains('https')) {
        errorMessage = 'Protocol mismatch. Try switching between HTTP and HTTPS.';
      } else if (msg.contains('refused') || msg.contains('unreachable')) {
        errorMessage =
            'Cannot reach the server. Please check the URL and your internet connection.';
      } else {
        errorMessage = 'Unexpected error. Please verify your server URL and try again.';
      }
      _resetDatabaseState();
    } finally {
      if (!outdated()) {
        isLoadingDatabases = false;
        _safeNotifyListeners();
      }
    }
  }

  /// Outdates the check for the server URL as it was, once the URL is edited,
  /// and drops the "server picks" answer given for it. Until the new one is
  /// checked there is no server to go on with. A chosen database is kept, in
  /// case the new address still lists it.
  void clearSettledDatabase() {
    _databaseCheck++;
    isLoadingDatabases = false;
    urlCheck = false;
    autoDatabase = false;
    dropdownItems.clear();
    _safeNotifyListeners();
  }

  void _resetDatabaseState() {
    database = null;
    autoDatabase = false;
    urlCheck = false;
    dropdownItems.clear();
  }

  String _formatOdooError(OdooException e) {
    final message = e.message.toLowerCase();
    if (message.contains('404') || message.contains('not found')) {
      return 'Server not found. Please verify your server URL is correct and the server is running.';
    } else if (message.contains('403') || message.contains('forbidden')) {
      return 'Access denied. The server may not allow database listing or requires authentication.';
    } else if (message.contains('500') ||
        message.contains('internal server error')) {
      return 'Server error occurred. Please contact your system administrator or try again later.';
    } else if (message.contains('timeout') || message.contains('timed out')) {
      return 'Connection timed out. Please check your internet connection and try again.';
    } else if (message.contains('ssl') || message.contains('certificate')) {
      return 'SSL certificate error. Try using HTTP instead of HTTPS, or contact your administrator.';
    } else if (message.contains('connection refused') ||
        message.contains('refused')) {
      return 'Connection refused. Please verify the server URL and port number are correct.';
    } else {
      return 'Unable to connect to server. Please check your server URL and internet connection.';
    }
  }

  /// Sets the selected [database] and notifies listeners.
  void setDatabase(String? value) {
    database = value;
    _safeNotifyListeners();
  }

  /// Validates the form and performs the Odoo login, returning a [LoginResult]
  /// that describes the outcome to the calling screen.
  Future<LoginResult> login(BuildContext context) async {
    if (!(formKey.currentState?.validate() ?? false)) {
      return LoginResult.invalidCredentials;
    }
    if (!autoDatabase && (database == null || database!.isEmpty)) {
      errorMessage = 'Please select a database first.';
      _safeNotifyListeners();
      return LoginResult.invalidCredentials;
    }

    isLoading = true;
    errorMessage = null;
    accessDenial = null;
    missingModule = null;
    disableFields = true;
    _safeNotifyListeners();

    try {
      final serverUrl = _normalizeUrl(urlController.text);
      final userLogin = emailController.text.trim();
      final password = passwordController.text.trim();

      if (serverUrl.isEmpty || userLogin.isEmpty || password.isEmpty) {
        throw Exception('Please fill in all required fields.');
      }

      // No database to name: the server picks it, read back through its own
      // sign-in form, so the rest of the flow (OTP, saved accounts) has a
      // real name to work with.
      if (autoDatabase) {
        try {
          database = await OdooServerDatabase.resolveDatabase(
            serverUrl: serverUrl,
            login: userLogin,
            password: password,
          );
        } on ServerDatabaseTwoFactorRequired catch (e) {
          database = await OdooServerDatabase.databaseOfSession(
            serverUrl: serverUrl,
            sessionId: e.sessionId,
          );
          if (database == null) rethrow;
          // Carry on: the normal sign-in raises the usual 2FA step.
        }
      }

      final loginSuccess = await OdooSessionManager.loginAndSaveSession(
        serverUrl: serverUrl,
        database: database!,
        userLogin: userLogin,
        password: password,
      );

      if (loginSuccess == LoginStatus.success) {
        // Module is checked first — Barcode on Enterprise, Inventory on
        // Community: a server missing it is always
        // reported as that, rather than blamed on the user's own access
        // rights (admins typically never bother granting them on a server
        // that doesn't have the module installed anyway). Portal/access is
        // only checked once the module is confirmed present.
        final accessService = BarcodeAccessService();
        final missing = await accessService.missingRequiredModule();
        if (missing != null) {
          // This attempt already committed a session (loginAndSaveSession
          // persists it) — there is no prior account to roll back to on a
          // fresh login, so it is undone outright rather than left half
          // logged-in for the next app start to trip over.
          await OdooSessionManager.logout();
          missingModule = missing;
          errorMessage = missing.message;
          return LoginResult.moduleMissing;
        }

        final denial = await accessService.checkUserAccess();
        if (denial != null) {
          await OdooSessionManager.logout();
          accessDenial = denial;
          errorMessage = denial.message;
          return LoginResult.accessDenied;
        }

        await _saveCredentials();
        await _setAuthenticationTimestamp();

        return LoginResult.success;
      } else {
        if (loginSuccess == LoginStatus.twoFactorEnabled) {
          return LoginResult.twoFactorRequired;
        }

        errorMessage = 'Login failed. Please check your credentials.';
        return LoginResult.invalidCredentials;
      }
    } on DatabaseExpiredException {
      errorMessage = DatabaseExpiredException.message;
      return LoginResult.databaseExpired;
    } on SocketException catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('network is unreachable') ||
          msg.contains('no route to host')) {
        errorMessage =
        'No internet connection. Please check your network settings.';
      } else if (msg.contains('connection refused')) {
        errorMessage =
        'Server is not responding. Please verify the server URL is correct.';
      } else if (msg.contains('host lookup failed') ||
          msg.contains('failed host lookup')) {
        errorMessage =
        'Server not found. Please check the server URL for typos and verify your DNS settings.';
      } else {
        errorMessage =
        'Network error occurred. Please check your internet connection and server URL.';
      }
      return LoginResult.networkError;
    } on TimeoutException {
      errorMessage =
      'Connection timed out. The server may be slow or unreachable. Please try again.';
      return LoginResult.networkError;
    } on ServerDatabaseSignInException catch (e) {
      errorMessage = e.message;
      return LoginResult.invalidCredentials;
    } on OdooException catch (e) {
      final message = e.message.toLowerCase();
      if (message.contains('invalid login') ||
          message.contains('access denied')) {
        errorMessage =
        'Incorrect email or password. Please check your login credentials.';
      } else if (message.contains('database')) {
        errorMessage =
        'Database access failed. Please verify the selected database is correct.';
      } else {
        errorMessage = _formatOdooError(e);
      }
      return LoginResult.invalidCredentials;
    } catch (e) {
      errorMessage =
      'Login failed. Please check your credentials and server settings.';
      return LoginResult.invalidCredentials;
    } finally {
      isLoading = false;
      disableFields = false;
      _safeNotifyListeners();
    }
  }

  Future<void> _setAuthenticationTimestamp() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final currentTime = DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt('lastSuccessfulAuth', currentTime);
    } catch (_) {
      // Read as never signed in, which asks for the lock sooner.
    }
  }

  /// Returns true when [url] can be parsed as a valid HTTP/HTTPS URI with a
  /// non-empty host component.
  bool isValidUrl(String url) {
    try {
      String urlToValidate = url.trim();
      if (!urlToValidate.startsWith('http://') &&
          !urlToValidate.startsWith('https://')) {
        urlToValidate = '$_selectedProtocol$urlToValidate';
      }
      final uri = Uri.parse(urlToValidate);
      return uri.hasScheme && uri.host.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  /// True when all required fields are non-empty and no request is in progress.
  bool get isFormReady {
    return urlController.text.trim().isNotEmpty &&
        emailController.text.trim().isNotEmpty &&
        passwordController.text.trim().isNotEmpty &&
        (autoDatabase || (database != null && database!.isNotEmpty)) &&
        !isLoading &&
        !isLoadingDatabases;
  }

  /// Reconstructs and persists an [OdooSession] from an externally obtained
  /// [sessionInfo] map (e.g. QR-based account import), then saves it via
  /// [OdooSessionManager].
  Future<void> onLoginSuccessFromSession(
    Map<String, dynamic> sessionInfo, {
    required String login,
    required String password2,
    required String serverUrls,
    required String databses,
    required String sessionId,
  }) async {
    try {
      // Decoded by the RPC client's own reader rather than field by field.
      // Hand-picking them got four things wrong about what Odoo actually
      // returns from `session_info()` (verified in `web/models/ir_http.py`
      // and `base/models/res_users.py` on 16 through 19):
      //
      //  * `user_context['tz']` is read with `load=False` and is plain
      //    `false` for a user with no timezone set — only `lang` gets
      //    defaulted — so assigning it to a String field threw a TypeError
      //    on those accounts. `fromSessionInfo` falls back to 'UTC'.
      //  * `username` is the login; the display name is `name`. The user's
      //    name was being set to their login.
      //  * `user_companies` is absent for a non-internal user (and on 19 is
      //    only added inside an `is_internal_user` branch), so casting it
      //    unconditionally threw instead of yielding no companies.
      //  * `server_version` is a string like '19.0+e', while every session
      //    built by the normal login path stores `server_version_info[0]`.
      //    The two disagreed for the same server.
      final odooSession =
          OdooSession.fromSessionInfo(sessionInfo).updateSessionId(sessionId);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'lastServerUrl',
        sessionInfo['server_url'] ?? '',
      );
      await prefs.setString(
        'lastDatabase',
        sessionInfo['db'] ?? '',
      );

      await prefs.setBool('isLoggedIn', true);

      final clientnew = OdooSessionManager.newClient(serverUrls, session: odooSession);

      client = clientnew;

      await OdooSessionManager.saveSessionFromExistingSession(
        client!,
        client!.sessionId!,
        serverUrls,
        password2,
      );

      _safeNotifyListeners();
    } catch (e) {
      rethrow;
    }
  }
}
