import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Static service for biometric authentication, providing availability checks,
/// preference persistence, and the authenticate call.
class BiometricService {
  static LocalAuthentication? _localAuth;
  static bool _isInitialized = false;

  static Future<void> _ensureInitialized() async {
    if (!_isInitialized) {
      _localAuth = LocalAuthentication();
      _isInitialized = true;
    }
  }

  /// Returns true if the device supports and has biometrics enrolled.
  static Future<bool> isBiometricAvailable() async {
    try {
      await _ensureInitialized();
      if (_localAuth == null) return false;

      final bool isDeviceSupported = await _localAuth!.isDeviceSupported();
      if (!isDeviceSupported) return false;

      return await _localAuth!.canCheckBiometrics;
    } on PlatformException {
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Returns the list of biometric types available on the device.
  static Future<List<BiometricType>> getAvailableBiometrics() async {
    try {
      await _ensureInitialized();
      if (_localAuth == null) return [];
      return await _localAuth!.getAvailableBiometrics();
    } catch (e) {
      return [];
    }
  }

  /// Returns whether biometric authentication is enabled in app preferences.
  static Future<bool> isBiometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('biometric_enabled') ?? false;
  }

  /// Persists the biometric enabled/disabled preference.
  static Future<void> setBiometricEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('biometric_enabled', enabled);
  }

  /// Prompts the user for biometric (or fallback PIN/pattern) authentication.
  ///
  /// Returns true on success, false on failure or if biometrics are unavailable.
  static Future<bool> authenticateWithBiometrics({
    String reason = 'Please authenticate to access the app',
  }) async {
    try {
      await _ensureInitialized();
      if (_localAuth == null) return false;

      final bool isAvailable = await isBiometricAvailable();
      if (!isAvailable) return false;

      return await _localAuth!.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
    } on PlatformException {
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Returns a human-readable label for a [BiometricType].
  static String getBiometricTypeName(BiometricType type) {
    switch (type) {
      case BiometricType.face:
        return 'Face ID';
      case BiometricType.fingerprint:
        return 'Fingerprint';
      case BiometricType.iris:
        return 'Iris';
      case BiometricType.weak:
        return 'PIN/Pattern';
      case BiometricType.strong:
        return 'Strong Biometric';
    }
  }

  /// Returns human-readable names for all available biometric types.
  static Future<List<String>> getAvailableBiometricNames() async {
    final types = await getAvailableBiometrics();
    return types.map((type) => getBiometricTypeName(type)).toList();
  }

  /// Returns true if biometric authentication is both enabled in preferences
  /// and available on the device.
  static Future<bool> shouldPromptBiometric() async {
    try {
      final isEnabled = await isBiometricEnabled();
      if (!isEnabled) return false;
      return await isBiometricAvailable();
    } catch (e) {
      return false;
    }
  }

  /// Returns a user-friendly error message for a [PlatformException] from
  /// the local_auth plugin.
  static String getErrorMessage(PlatformException e) {
    switch (e.code) {
      case 'NotAvailable':
        return 'Biometric authentication is not available on this device';
      case 'NotEnrolled':
        return 'No biometric credentials enrolled. Please set up biometric authentication in your device settings';
      case 'LockedOut':
        return 'Too many failed attempts. Please try again later';
      case 'PermanentlyLockedOut':
        return 'Biometric authentication is locked. Please use your device password';
      case 'PasscodeNotSet':
        return 'Please set up a device passcode first';
      case 'OtherOperatingSystem':
        return 'Biometric authentication is not supported on this platform';
      default:
        return 'Biometric authentication failed: ${e.message ?? 'Unknown error'}';
    }
  }

  /// Pre-warms the local authentication instance.
  static Future<void> initialize() async {
    try {
      await _ensureInitialized();
      await _localAuth?.isDeviceSupported();
    } catch (_) {
    }
  }
}
