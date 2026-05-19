import 'package:flutter/material.dart';

/// Global key for the root [Navigator], used for imperative navigation outside
/// the widget tree.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Global key for the root [ScaffoldMessenger], used to show snackbars from
/// outside the widget tree.
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();
