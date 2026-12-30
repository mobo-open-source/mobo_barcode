import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/routing/app_routes.dart';
import 'package:mobo_barcode/features/login/utils/sign_in_navigation.dart';

/// "Back to Login" closes the sign-in screens and nothing else. Whatever is
/// beneath them — the configuration screen with the server the user typed, or
/// the app screen a re-sign-in was started from — stays exactly as it was.
void main() {
  final navigatorKey = GlobalKey<NavigatorState>();
  late BuildContext top;

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const Scaffold(body: Text('home')),
      ),
    );
  }

  Future<void> push(
    WidgetTester tester,
    Widget page, {
    String? name,
  }) async {
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        settings: name == null ? null : RouteSettings(name: name),
        builder: (context) {
          top = context;
          return page;
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    closeSignInScreens(top);
    await tester.pumpAndSettle();
  }

  const server = _ServerScreen();

  testWidgets('a first sign-in goes back to the configuration screen',
      (tester) async {
    await start(tester);
    await push(tester, server);
    await push(tester, const _Page('credentials'),
        name: SignInRoutes.credentials);

    await close(tester);

    expect(find.byType(_ServerScreen), findsOneWidget);
    expect(find.text('credentials'), findsNothing);
  });

  testWidgets('and keeps what was typed there', (tester) async {
    await start(tester);
    await push(tester, server);
    await tester.enterText(find.byType(TextField), 'odoo.example.com:8069');
    await push(tester, const _Page('credentials'),
        name: SignInRoutes.credentials);

    await close(tester);

    expect(find.text('odoo.example.com:8069'), findsOneWidget);
  });

  testWidgets('with the two-factor page open it closes both', (tester) async {
    await start(tester);
    await push(tester, server);
    await tester.enterText(find.byType(TextField), 'odoo.example.com:8069');
    await push(tester, const _Page('credentials'),
        name: SignInRoutes.credentials);
    await push(tester, const _Page('totp'), name: SignInRoutes.totp);

    await close(tester);

    expect(find.text('totp'), findsNothing);
    expect(find.text('credentials'), findsNothing);
    expect(find.text('odoo.example.com:8069'), findsOneWidget);
  });

  testWidgets('the screens beneath the configuration screen are kept',
      (tester) async {
    await start(tester);
    await push(tester, server);
    await push(tester, const _Page('credentials'),
        name: SignInRoutes.credentials);

    await close(tester);

    // The app's own screen is still underneath: popping the configuration
    // screen reveals it.
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('a re-sign-in started from inside the app returns there',
      (tester) async {
    await start(tester);
    await push(tester, const _Page('account list'));
    await push(tester, const _Page('credentials'),
        name: SignInRoutes.credentials);

    await close(tester);

    expect(find.text('account list'), findsOneWidget);
    expect(find.byType(_ServerScreen), findsNothing);
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('the named-route form of the credentials screen counts too',
      (tester) async {
    await start(tester);
    await push(tester, server);
    await push(tester, const _Page('credentials'), name: AppRoutes.login);

    await close(tester);

    expect(find.byType(_ServerScreen), findsOneWidget);
    expect(find.text('credentials'), findsNothing);
  });

  testWidgets('a route that is not a sign-in screen is never closed',
      (tester) async {
    await start(tester);
    await push(tester, const _Page('credentials'),
        name: SignInRoutes.credentials);
    await push(tester, const _Page('something else'));

    await close(tester);

    expect(find.text('something else'), findsOneWidget);
  });

  testWidgets('never closes the last screen, which would leave nothing',
      (tester) async {
    // The only route on the stack is a sign-in screen, as when the app is
    // launched straight onto one.
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        initialRoute: SignInRoutes.credentials,
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (context) {
            top = context;
            return const _Page('credentials');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('credentials'), findsOneWidget);

    closeSignInScreens(top);
    await tester.pumpAndSettle();

    expect(find.text('credentials'), findsOneWidget);
  });

  testWidgets('does nothing once the screen is gone', (tester) async {
    await start(tester);
    await push(tester, const _Page('credentials'),
        name: SignInRoutes.credentials);
    final gone = top;
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();

    expect(() => closeSignInScreens(gone), returnsNormally);
  });

  group('SignInRoutes.isSignIn', () {
    Route<dynamic> route(String? name) => MaterialPageRoute<void>(
          settings: RouteSettings(name: name),
          builder: (_) => const SizedBox(),
        );

    test('knows the sign-in screens by name', () {
      expect(SignInRoutes.isSignIn(route(SignInRoutes.credentials)), isTrue);
      expect(SignInRoutes.isSignIn(route(SignInRoutes.totp)), isTrue);
      expect(SignInRoutes.isSignIn(route(AppRoutes.login)), isTrue);
    });

    test('is not fooled by anything else', () {
      expect(SignInRoutes.isSignIn(route(null)), isFalse);
      expect(SignInRoutes.isSignIn(route(AppRoutes.serverSetup)), isFalse);
      expect(SignInRoutes.isSignIn(route('/home')), isFalse);
    });
  });
}

class _Page extends StatelessWidget {
  const _Page(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Scaffold(body: Text(label));
}

/// Stands in for the configuration screen: it holds typed text in State, which
/// is lost if the screen is rebuilt instead of returned to.
class _ServerScreen extends StatefulWidget {
  const _ServerScreen();

  @override
  State<_ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends State<_ServerScreen> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: TextField(controller: controller));
}
