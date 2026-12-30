import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Singleton service for securely storing sensitive data such as passwords.
///
/// Uses platform-specific secure storage: Keychain on iOS and encrypted
/// SharedPreferences on Android.
class SecureStorageService {
  static final SecureStorageService instance =
      SecureStorageService._internal();

  SecureStorageService._internal();

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    // What older versions saved is read and moved over by the plugin itself.
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  /// Stores [password] under [key]. No-ops if [password] is empty.
  Future<void> storePassword(String key, String password) async {
    if (password.isEmpty) return;
    await _storage.write(key: key, value: password);
  }

  /// Retrieves the password stored under [key], or null if not found.
  Future<String?> getPassword(String key) async {
    return await _storage.read(key: key);
  }

  /// Deletes the entry stored under [key].
  Future<void> deletePassword(String key) async {
    await _storage.delete(key: key);
  }

  /// Deletes all entries whose keys contain [pattern].
  Future<void> deletePasswordsByPattern(String pattern) async {
    final allKeys = await _storage.readAll();
    for (final key in allKeys.keys) {
      if (key.contains(pattern)) {
        await _storage.delete(key: key);
      }
    }
  }

  /// Removes all entries from secure storage.
  Future<void> clearAll() async {
    await _storage.deleteAll();
  }

  /// Returns true if a non-empty value is stored under [key].
  Future<bool> hasPassword(String key) async {
    final value = await _storage.read(key: key);
    return value != null && value.isNotEmpty;
  }
}
