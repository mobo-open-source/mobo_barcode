import 'dart:async';

import 'package:mobile_scanner/mobile_scanner.dart';

/// Stops the camera the caller currently owns and waits until the native
/// session is actually released.
typedef CameraRelease = Future<void> Function();

/// One camera user — a screen, a bottom sheet, a card — as seen by
/// [ScannerCameraLock].
///
/// Create one per camera-owning widget (or per controller, when a widget
/// builds a fresh controller each time it turns its camera on) and pass it to
/// [ScannerCameraLock.acquire] *before* the `MobileScanner` widget is built,
/// since that widget starts the camera itself from its `initState`.
class ScannerCameraOwner {
  ScannerCameraOwner(this.debugLabel, this._release);

  /// Names the owner in debugging only; never shown to the user.
  final String debugLabel;

  final CameraRelease _release;

  Future<void>? _releasing;

  /// Releases the shared camera, at most once per acquisition.
  ///
  /// The future is memoised, so a widget that fires this from its `dispose`
  /// (which cannot await) and the next screen that takes the lock both wait
  /// on the *same* teardown instead of racing it.
  Future<void> release() => _releasing ??= _guardedRelease();

  Future<void> _guardedRelease() async {
    try {
      await _release();
    } catch (_) {
      // A camera that fails to stop is already unusable to us; the next
      // owner's own start retries are what recover from that.
    }
  }
}

/// Arbitrates the single native camera session that mobile_scanner shares
/// across the whole app.
///
/// `MobileScannerPlatform.instance` is a singleton: every
/// `MobileScannerController` in the app talks to the same native camera. So a
/// second screen that starts scanning while an earlier screen's camera is
/// still on gets the platform's "already running" failure, which
/// `MobileScanner` renders as its own red error screen — and, worse, the
/// abandoned controller's `dispose()` tears down the native session out from
/// under whoever started it last.
///
/// Routing every camera start through [acquire] serialises that: the previous
/// owner is asked to release and is awaited before the new owner starts.
class ScannerCameraLock {
  ScannerCameraLock._();

  static ScannerCameraOwner? _current;

  /// Makes [owner] the sole camera user, after the previous owner has fully
  /// released the camera. Await this before building a `MobileScanner`.
  static Future<void> acquire(ScannerCameraOwner owner) async {
    final previous = _current;
    _current = owner;
    // Re-arm: an owner that was asked to release earlier (returning to a scan
    // screen that was pushed over) can hold the camera again.
    owner._releasing = null;

    if (previous == null || identical(previous, owner)) return;
    await previous.release();
  }

  /// Drops [owner]'s claim without asking it to release — for an owner that
  /// has already stopped its own camera.
  static void abandon(ScannerCameraOwner owner) {
    if (identical(_current, owner)) _current = null;
  }

  /// Tears [controller] down on [owner]'s behalf, for a widget that is going
  /// away.
  ///
  /// Safe to fire without awaiting from a `State.dispose` (which cannot be
  /// async): [owner] stays registered while the teardown runs, so the next
  /// screen to start a camera awaits it instead of racing it.
  static Future<void> disposeOwner(
    ScannerCameraOwner owner,
    MobileScannerController controller,
  ) {
    final teardown = _teardown(owner, controller);
    owner._releasing = teardown;
    return teardown;
  }

  static Future<void> _teardown(
    ScannerCameraOwner owner,
    MobileScannerController controller,
  ) async {
    if (!identical(_current, owner)) {
      // Another screen owns the live native session by now, and it was
      // handed over cleanly through [acquire] — which means this controller
      // is already stopped. Disposing it here would still reach the platform
      // singleton and stop *that* screen's camera, so the stopped controller
      // is simply left to be garbage collected instead.
      return;
    }

    try {
      await controller.stop();
    } catch (_) {
      // Already stopped, or never finished starting.
    }
    try {
      await controller.dispose();
    } catch (_) {
      // Already disposed.
    }

    if (identical(_current, owner)) _current = null;
  }
}
