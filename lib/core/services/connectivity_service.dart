import 'dart:async';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';

/// Singleton service that monitors device network connectivity and real
/// internet access, as well as the reachability of the configured Odoo server.
class ConnectivityService {
  ConnectivityService._();

  static final ConnectivityService instance = ConnectivityService._();

  final Connectivity _connectivity = Connectivity();
  final StreamController<bool> _internetController =
      StreamController<bool>.broadcast();
  final StreamController<bool> _serverController =
      StreamController<bool>.broadcast();

  bool _lastInternetReachable = false;
  bool _lastServerReachable = true;
  String? _currentServerUrl;

  /// Stream that emits true/false whenever real internet reachability changes.
  Stream<bool> get onInternetChanged => _internetController.stream;

  /// Stream that emits true/false whenever the configured server's
  /// reachability changes.
  Stream<bool> get onServerChanged => _serverController.stream;

  /// Starts connectivity monitoring. Safe to call multiple times.
  void startMonitoring() {
    _probeInternet();
    _probeServer();
    _connectivity.onConnectivityChanged
        .listen((List<ConnectivityResult> results) async {
      await _probeInternet();
      await _probeServer();
    });
  }

  Future<void> _probeInternet() async {
    final reachable = await isOnline();
    if (reachable != _lastInternetReachable) {
      _lastInternetReachable = reachable;
      _internetController.add(reachable);
    }
  }

  Future<void> _probeServer() async {
    final url = _currentServerUrl;
    if (url == null) return;

    if (!_lastInternetReachable) {
      if (_lastServerReachable != false) {
        _lastServerReachable = false;
        _serverController.add(false);
      }
      return;
    }

    try {
      await ensureServerReachable(url);
      if (_lastServerReachable != true) {
        _lastServerReachable = true;
        _serverController.add(true);
      }
    } catch (_) {
      if (_lastServerReachable != false) {
        _lastServerReachable = false;
        _serverController.add(false);
      }
    }
  }

  /// Returns true if the device has any active network interface.
  Future<bool> isNetworkAvailable() async {
    final List<ConnectivityResult> results =
        await _connectivity.checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  }

  /// Performs a DNS probe to confirm real internet access.
  Future<bool> hasInternetAccess({String host = 'example.com'}) async {
    try {
      final result = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  /// Whether [host] is reached without public DNS: an IP address
  /// (`192.168.1.10`, `10.0.2.2`, `[::1]`), `localhost`, a single-label name
  /// or a local suffix such as `.local` / `.lan`.
  static bool isLocalHost(String host) {
    var h = host.trim().toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
    if (h.isEmpty) return false;
    if (InternetAddress.tryParse(h) != null) return true;
    if (h == 'localhost' || !h.contains('.')) return true;
    const suffixes = ['.local', '.lan', '.localdomain', '.home', '.internal', '.intranet', '.corp'];
    return suffixes.any(h.endsWith);
  }

  static String? _hostOf(String? serverUrl) {
    if (serverUrl == null || serverUrl.trim().isEmpty) return null;
    var url = serverUrl.trim();
    if (!url.contains('://')) url = 'http://$url';
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? null : host;
  }

  /// Whether the device can reach [serverUrl] (the configured server when
  /// omitted) as far as can be told without a request: a network interface is
  /// up and either the server is on the local network, its host resolves, or
  /// the public internet answers.
  ///
  /// The public probe ([hasInternetAccess]) alone is wrong for a server on a
  /// company LAN or a Wi-Fi without internet: `example.com` fails there while
  /// `http://192.168.x.x:8069` works, and sign-in used to stop with "no
  /// internet".
  Future<bool> isOnline({String? serverUrl}) async {
    if (!await isNetworkAvailable()) return false;
    final host = _hostOf(serverUrl ?? _currentServerUrl);
    if (host != null && isLocalHost(host)) return true;
    if (await hasInternetAccess()) return true;
    return host != null && await hasInternetAccess(host: host);
  }

  /// Throws [NoInternetException] if the device has no network, or — for a
  /// server that needs public DNS — neither the internet nor [serverUrl]'s
  /// host can be resolved. A server on the local network (an IP address,
  /// `localhost`, `*.local`) needs only the network.
  Future<void> ensureInternetOrThrow({String? serverUrl}) async {
    final net = await isNetworkAvailable();
    if (!net) {
      throw NoInternetException(
          'No network connection. Please check Wi‑Fi or mobile data.');
    }
    if (!await isOnline(serverUrl: serverUrl)) {
      throw NoInternetException(
          'Connected to a network but no internet access.');
    }
  }

  /// Throws [ServerUnreachableException] if [serverUrl]'s host cannot be
  /// resolved via DNS. An IP address needs no lookup.
  Future<void> ensureServerReachable(String serverUrl) async {
    try {
      final host = _hostOf(serverUrl) ?? serverUrl;
      if (InternetAddress.tryParse(host.replaceAll(RegExp(r'^\[|\]$'), '')) !=
          null) {
        return;
      }
      final res = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 3));
      if (res.isEmpty) {
        throw ServerUnreachableException(
            'Unable to reach server host: $host');
      }
    } on Exception {
      throw ServerUnreachableException(
          'Unable to reach server. Please verify the URL and network.');
    }
  }

  /// Sets the server URL to monitor for reachability. Pass null to clear.
  void setCurrentServerUrl(String? serverUrl) {
    _currentServerUrl = serverUrl;
    _probeServer();
  }

  /// Last known server reachability. Returns true when no server is configured.
  bool get lastKnownServerReachable =>
      _currentServerUrl == null ? true : _lastServerReachable;
}

/// Thrown when the device has no internet access.
class NoInternetException implements Exception {
  /// Description of the connectivity failure.
  final String message;

  NoInternetException(this.message);

  @override
  String toString() => 'NoInternetException: $message';
}

/// Thrown when the configured Odoo server cannot be reached.
class ServerUnreachableException implements Exception {
  /// Description of the reachability failure.
  final String message;

  ServerUnreachableException(this.message);

  @override
  String toString() => 'ServerUnreachableException: $message';
}
