import 'package:flutter/material.dart';

/// Manages the currently selected bottom-navigation tab index.
class HomeTabProvider extends ChangeNotifier {
  int _currentIndex = 0;

  /// The index of the currently active tab.
  int get currentIndex => _currentIndex;

  /// Switches to [index] and notifies listeners if the tab changed.
  void setTab(int index) {
    if (_currentIndex != index) {
      _currentIndex = index;
      notifyListeners();
    }
  }
}
