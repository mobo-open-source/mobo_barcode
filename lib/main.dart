import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mobo_barcode/features/product_listing/services/product_services.dart';
import 'package:mobo_barcode/features/splash/splash_screen.dart';
import 'package:provider/provider.dart';
import 'core/const/keys/global_keys.dart';
import 'core/routing/route_generator.dart';
import 'core/network/device_user_agent.dart';
import 'core/providers/logout_view_model.dart';
import 'core/security/app_lock.dart';
import 'core/security/server_trust.dart';
import 'core/security/untrusted_certificate_dialog.dart';
import 'core/services/session_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'features/company/providers/company_provider.dart';
import 'features/count/providers/count_provider.dart';
import 'features/count/services/count_inventory_service.dart';
import 'features/login/providers/login_provider.dart';
import 'features/operations/providers/operations_provider.dart';
import 'features/profile/providers/profile_provider.dart';

import 'features/review/services/review_service.dart';
import 'features/settings/providers/settings_provider.dart';

/// Global route observer for tracking navigation events.
final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();

/// Application entry point. Initialises Flutter bindings and mounts the
/// provider tree before running [MyApp].
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before the first request, so Odoo's Devices list names this phone.
  await DeviceUserAgent.init();
  // Also before it: a certificate the device does not trust is refused unless
  // the user approves it.
  ServerTrust.onUntrusted = askToTrustCertificate;
  await ServerTrust.install();

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => SettingsProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ChangeNotifierProvider(create: (_) => ProfileProvider()),
      ChangeNotifierProvider(create: (_) => LogoutViewModel()),
      ChangeNotifierProvider(
        create: (_) => OperationsProvider()..loadPickingTypes(),
      ),
      ChangeNotifierProvider(create: (_) => CountProvider(CountInventoryService())),
      ChangeNotifierProvider(create: (_) => ProductProvider(
        services: ProductServices(),
      )),
      ChangeNotifierProvider<LoginProvider>(
        create: (_) => LoginProvider(),
      ),
      ChangeNotifierProvider<SessionService>.value(
        value: SessionService.instance,
      ),
      ChangeNotifierProvider(
        create: (_) {
          final p = CompanyProvider();
          p.initialize();
          return p;
        },
      ),
    ],
    child: const MyApp(),
  ));
}

/// Root application widget that wires up theming and global navigation keys.
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final AppLock _appLock = AppLock();

  @override
  void initState() {
    super.initState();
    // Before MaterialApp adds its own, so a locked app gets Back first.
    WidgetsBinding.instance.addObserver(_appLock);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 2), () {
        ReviewService().trackAppOpen();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_appLock);
    _appLock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<ThemeProvider>(
      builder: (context, provider, child) {
        return MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [routeObserver],
          scaffoldMessengerKey: scaffoldMessengerKey,
          title: 'mobo barcode',
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: provider.themeMode,
          debugShowCheckedModeBanner: false,
          // A tap anywhere that is not a field drops the keyboard, on every
          // screen, instead of each page wiring its own unfocus. The app lock
          // covers all of it, dialogs included.
          builder: (context, child) => AppLockGate(
            lock: _appLock,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: child,
            ),
          ),
          home: SplashScreen(),
          // Named routes ('/server_setup' and the rest) had no generator, so
          // every pushNamed threw and left the user where they were.
          onGenerateRoute: RouteGenerator.generateRoute,
        );
      },
    );
  }
}
