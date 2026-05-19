import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mobo_barcode/features/product_listing/services/product_services.dart';
import 'package:mobo_barcode/features/splash/splash_screen.dart';
import 'package:provider/provider.dart';
import 'app/app_entry.dart';
import 'core/const/keys/global_keys.dart';
import 'core/providers/logout_view_model.dart';
import 'core/services/session_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'features/company/providers/company_provider.dart';
import 'features/count/providers/count_provider.dart';
import 'features/count/services/count_inventory_service.dart';
import 'features/example_field_delay/providers/example_field_delay_provider.dart';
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
void main() {
  WidgetsFlutterBinding.ensureInitialized();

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
      ChangeNotifierProvider(create: (_) => ExampleFieldDelayProvider()),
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 2), () {
        ReviewService().trackAppOpen();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<ThemeProvider>(
      builder: (context, provider, child) {
        return MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [routeObserver],
          scaffoldMessengerKey: scaffoldMessengerKey,
          title: 'mobo events',
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: provider.themeMode,
          debugShowCheckedModeBanner: false,
          home: SplashScreen(),
        );
      },
    );
  }
}
