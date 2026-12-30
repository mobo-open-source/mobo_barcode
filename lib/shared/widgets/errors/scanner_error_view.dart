import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

/// What to show in place of the camera preview when the scanner reports an
/// error, replacing mobile_scanner's own red-icon screen.
///
/// Pass as `MobileScanner(errorBuilder: ...)`. The package's default screen
/// leaks internal wording at the operator ("The MobileScannerController is
/// already running..."), including for the transient states the camera
/// recovers from on its own — a start that lost the race against another
/// screen's camera still shutting down. Those show as a plain "Starting
/// camera..." here instead, since a retry is already on its way.
class ScannerErrorView extends StatelessWidget {
  const ScannerErrorView({
    super.key,
    required this.error,
    this.onRetry,
    this.window,
  });

  final MobileScannerException error;

  /// Shown as a Retry button for errors that will not clear by themselves.
  final VoidCallback? onRetry;

  /// The scan frame drawn over the camera. When given, the message is laid
  /// out inside it (scaled down to fit) instead of centred on the whole screen,
  /// where it would spill across the frame's border.
  final Rect? window;

  /// Whether [error] is a state the camera gets out of without the operator
  /// doing anything.
  static bool isTransient(MobileScannerException error) {
    switch (error.errorCode) {
      case MobileScannerErrorCode.controllerAlreadyInitialized:
      case MobileScannerErrorCode.controllerUninitialized:
      case MobileScannerErrorCode.controllerDisposed:
        return true;
      default:
        return false;
    }
  }

  String get _message {
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'Camera permission is needed to scan.\n'
            'Enable it for this app in your device settings.';
      case MobileScannerErrorCode.unsupported:
        return 'Scanning is not supported on this device.';
      default:
        return 'The camera could not be started.';
    }
  }

  /// Retry. For a denied camera permission this asks for it again; if the OS
  /// will no longer show the prompt (denied "don't ask again", or on iOS after
  /// the first refusal) it opens the app's settings instead. The camera is only
  /// restarted once the permission is actually granted.
  Future<void> _retry() async {
    if (error.errorCode != MobileScannerErrorCode.permissionDenied) {
      onRetry?.call();
      return;
    }
    final status = await Permission.camera.request();
    if (status.isGranted) {
      onRetry?.call();
    } else if (status.isPermanentlyDenied || status.isRestricted) {
      await openAppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isTransient(error)) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white70,
                ),
              ),
              SizedBox(height: 16),
              Text(
                'Starting camera...',
                style: TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.videocam_off_outlined,
          color: Colors.white70,
          size: window != null ? 32 : 40,
        ),
        const SizedBox(height: 12),
        Text(
          _message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white70,
            fontSize: window != null ? 12 : 14,
          ),
        ),
        if (onRetry != null &&
            error.errorCode != MobileScannerErrorCode.unsupported) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _retry,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: Text(
              error.errorCode == MobileScannerErrorCode.permissionDenied
                  ? 'Allow camera'
                  : 'Try again',
            ),
          ),
        ],
      ],
    );

    final rect = window;
    if (rect != null) {
      final inner = rect.deflate(12);
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          children: [
            Positioned.fromRect(
              rect: inner,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(width: inner.width, child: content),
              ),
            ),
          ],
        ),
      );
    }

    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(padding: const EdgeInsets.all(24), child: content),
      ),
    );
  }
}
