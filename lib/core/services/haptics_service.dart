import 'dart:io' show Platform;
import 'package:flutter/services.dart';

/// Centralised haptic feedback helpers that keep usage consistent across the
/// app and allow per-platform adjustments in one place.
class HapticsService {
  HapticsService._();

  /// Subtle feedback for UI selection events.
  static Future<void> selection() async {
    await HapticFeedback.selectionClick();
  }

  /// Light impact feedback.
  static Future<void> light() async {
    await HapticFeedback.lightImpact();
  }

  /// Medium impact feedback.
  static Future<void> medium() async {
    await HapticFeedback.mediumImpact();
  }

  /// Heavy impact feedback.
  static Future<void> heavy() async {
    await HapticFeedback.heavyImpact();
  }

  /// Emulates a success pattern with a medium impact followed by a selection
  /// click.
  static Future<void> success() async {
    await HapticFeedback.mediumImpact();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await HapticFeedback.selectionClick();
  }

  /// Light impact used for warning feedback.
  static Future<void> warning() async {
    await HapticFeedback.lightImpact();
  }

  /// Heavy impact used for error feedback.
  static Future<void> error() async {
    await HapticFeedback.heavyImpact();
  }

  /// Short vibration on barcode scan, matching the Odoo OWL scanner behaviour.
  static Future<void> vibrateScan() async {
    if (!isSupported) return;
    await HapticFeedback.lightImpact();
  }

  /// True when the platform supports haptic feedback (Android and iOS).
  static bool get isSupported => Platform.isAndroid || Platform.isIOS;
}
