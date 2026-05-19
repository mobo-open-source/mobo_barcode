import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

/// Utility service for requesting runtime permissions and directing users to
/// app settings when a permission has been permanently denied.
class RuntimePermissionService {
  /// Requests microphone permission, optionally showing a rationale dialog
  /// when the permission is permanently denied. Returns true if granted.
  static Future<bool> requestMicrophonePermission(
    BuildContext context, {
    bool showRationale = true,
  }) async {
    final status = await Permission.microphone.status;

    if (status.isGranted) return true;

    if (status.isDenied) {
      final result = await Permission.microphone.request();
      return result.isGranted;
    }

    if (status.isPermanentlyDenied) {
      if (showRationale && context.mounted) {
        await _showPermissionDialog(
          context,
          'Permission Required',
          'This permission is permanently denied. Please enable it in settings to use this feature.',
        );
      }
      return false;
    }

    return false;
  }

  /// Requests camera permission, optionally showing a rationale dialog when
  /// the permission is permanently denied. Returns true if granted.
  static Future<bool> requestCameraPermission(
    BuildContext context, {
    bool showRationale = true,
  }) async {
    final status = await Permission.camera.status;

    if (status.isGranted) return true;

    if (status.isDenied) {
      final result = await Permission.camera.request();
      return result.isGranted;
    }

    if (status.isPermanentlyDenied) {
      if (showRationale && context.mounted) {
        await _showPermissionDialog(
          context,
          'Permission Required',
          'This permission is permanently denied. Please enable it in settings to use this feature.',
        );
      }
      return false;
    }

    return false;
  }

  static Future<void> _showPermissionDialog(
    BuildContext context,
    String title,
    String message,
  ) async {
    final shouldOpenSettings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not Now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );

    if (shouldOpenSettings == true) {
      await openAppSettings();
    }
  }
}
