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
    final reachable = await hasInternetAccess();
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

  /// Throws [NoInternetException] if the device has no internet access.
  Future<void> ensureInternetOrThrow() async {
    final net = await isNetworkAvailable();
    if (!net) {
      throw NoInternetException(
          'No network connection. Please check Wi‑Fi or mobile data.');
    }
    final online = await hasInternetAccess();
    if (!online) {
      throw NoInternetException(
          'Connected to a network but no internet access.');
    }
  }

  /// Throws [ServerUnreachableException] if [serverUrl]'s host cannot be
  /// resolved via DNS.
  Future<void> ensureServerReachable(String serverUrl) async {
    try {
      final uri = Uri.parse(serverUrl);
      final host = uri.host.isNotEmpty ? uri.host : serverUrl;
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
