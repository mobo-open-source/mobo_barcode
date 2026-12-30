import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/services/connectivity_service.dart';

/// The record a detail screen was opened for is gone: deleted after it was
/// scanned, or the id never named one. Retrying cannot help, so the screen says
/// so instead of showing its failure screen.
class RecordNotFoundException implements Exception {
  const RecordNotFoundException(this.model, this.id);

  final String model;
  final int id;

  @override
  String toString() => 'RecordNotFoundException: $model $id does not exist';
}

/// Whether [error] is Odoo's answer for a record that is not there. `read` of a
/// deleted id raises `MissingError` rather than answering with nothing. The same
/// two phrases `readableOdooError` uses.
bool isMissingRecordError(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('does not exist or has been deleted') ||
      text.contains('missingerror');
}

/// What every detail screen (lot, package) does around its fetch: refuse at
/// once with no network, and give up when the server never answers.
class DetailLoadGuard {
  DetailLoadGuard._();

  /// Fails at once when the device has no network at all (airplane mode, Wi-Fi
  /// and mobile data both off), so the operator is told "You're offline"
  /// instead of waiting for a request that cannot leave the phone.
  ///
  /// Deliberately only the interface check, not `ensureInternetOrThrow`: that
  /// one also looks up `example.com`, which fails for a server on a company
  /// network with no internet. Everything else in the app still works there,
  /// so this must not stop a record opening either. Replaced in tests.
  @visibleForTesting
  static Future<void> Function() ensureNetwork = () async {
    if (!await ConnectivityService.instance.isNetworkAvailable()) {
      throw NoInternetException(
        'No network connection. Please check Wi-Fi or mobile data.',
      );
    }
  };

  /// Emits whenever real internet access is lost or comes back, so a screen
  /// that failed for want of it can try again by itself. Read by
  /// `AsyncDetailView`; replaced in tests.
  static Stream<bool> Function() onlineChanges =
      () => ConnectivityService.instance.onInternetChanged;

  /// How long [run] waits before giving up, so a server that accepts the
  /// connection and never answers cannot leave a screen loading for good.
  @visibleForTesting
  static Duration timeout = const Duration(seconds: 30);

  /// Runs [fetch] behind the network check and the timeout. Throws
  /// [NoInternetException] with no network and [TimeoutException] when the
  /// server does not answer; anything else is [fetch]'s own.
  static Future<T> run<T>(Future<T> Function() fetch) async {
    await ensureNetwork();
    return fetch().timeout(timeout);
  }
}
