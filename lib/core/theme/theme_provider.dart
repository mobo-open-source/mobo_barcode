import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Manages the application theme mode and persists the user's preference.
class ThemeProvider extends ChangeNotifier {
  bool _disposed = false;

  /// Notifies listeners unless this object has already been disposed.
  ///
  /// Async work can outlive the widget that owns this notifier; calling
  /// [notifyListeners] after dispose throws, so notifications go through here.
  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  bool _isDarkMode = false;

  /// Whether dark mode is currently active.
  bool get isDarkMode => _isDarkMode;

  /// The [ThemeMode] corresponding to the current dark/light preference.
  ThemeMode get themeMode => _isDarkMode ? ThemeMode.dark : ThemeMode.light;

  ThemeProvider() {
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    _isDarkMode = prefs.getBool('dark_mode') ?? false;
    _safeNotify();
  }

  /// Toggles between dark and light mode and persists the choice.
  Future<void> toggleTheme() async {
    _isDarkMode = !_isDarkMode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dark_mode', _isDarkMode);
    _safeNotify();
  }

  /// Sets dark mode to [isDark] and persists the choice.
  Future<void> setDarkMode(bool isDark) async {
    _isDarkMode = isDark;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dark_mode', _isDarkMode);
    _safeNotify();
  }
}
