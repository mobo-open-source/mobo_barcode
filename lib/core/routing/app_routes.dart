/// Centralised route name constants for the application.
class AppRoutes {
  AppRoutes._();

  /// Splash screen shown on app launch.
  static const String splash = '/';

  /// Server setup screen for configuring the Odoo connection.
  static const String serverSetup = '/server_setup';

  /// Credentials screen — requires arguments: `{'url': String, 'database': String}`.
  static const String login = '/login';

  /// Add-account screen for registering an additional Odoo account.
  static const String addAccount = '/add_account';

  /// App-lock screen for biometric or PIN authentication.
  static const String appLock = '/app_lock';

  /// Reset password screen.
  static const String resetPassword = '/reset_password';

  /// App entry point that resolves authentication state and routes accordingly.
  static const String app = '/app';

  /// Main scaffold with bottom navigation.
  static const String home = '/home';

  /// Dashboard screen.
  static const String dashboard = '/dashboard';

  /// Inventory products list screen.
  static const String inventory = '/inventory';

  /// Inventory product detail screen — requires arguments: `{'productId': int}`.
  static const String inventoryProductDetail = '/inventory_product_detail';

  /// Transfer home screen.
  static const String transfer = '/transfer';

  /// Transfer list screen.
  static const String transferList = '/transfer_list';

  /// Transfer detail screen.
  static const String transferDetail = '/transfer_detail';

  /// Transfer create/edit form screen.
  static const String transferForm = '/transfer_form';

  /// Inventory adjustment list screen.
  static const String adjustment = '/adjustment';

  /// Move history screen.
  static const String moveHistory = '/move_history';

  /// Move history detail screen.
  static const String moveHistoryDetail = '/move_history_detail';

  /// Profile screen.
  static const String profile = '/profile';

  /// Settings screen.
  static const String settings = '/settings';

  /// View stock screen — requires arguments: product data.
  static const String viewStock = '/view_stock';

  /// Replenishment screen — optional arguments: `{'initialSearchQuery': String}`.
  static const String replenishment = '/replenishment';
}
