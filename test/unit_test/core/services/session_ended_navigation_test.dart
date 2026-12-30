import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_barcode/core/const/keys/global_keys.dart';
import 'package:mobo_barcode/core/routing/route_generator.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/login/pages/server_setup_screen.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A refresh whose session Odoo has ended (db_name changed, Devices → Log out)
/// lands on the sign-in screen with a clean stack and says why — it used to
/// sign out silently and leave the user on the screen with "Couldn't refresh",
/// because the named route it pushed had no generator.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => ['wifi'],
    );
  });

  testWidgets('a refresh on an ended session opens sign-in with the message',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    // Odoo 20 after `db_name` moved: call_kw answers a JSON 404, the session
    // check answers "Session Expired".
    final server = (await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(_answerLikeOdooAfterDbNameMoved);
      return server;
    }))!;
    final url = 'http://127.0.0.1:${server.port}';


    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        onGenerateRoute: RouteGenerator.generateRoute,
        home: const Scaffold(body: Text('operations')),
      ),
    );

    final session = OdooSession(
      id: 'old-db-session',
      userId: 2,
      partnerId: 3,
      companyId: 1,
      allowedCompanies: const [],
      userLogin: 'admin',
      userName: 'Admin',
      userLang: 'en_US',
      userTz: 'UTC',
      isSystem: false,
      dbName: 'old_db',
      serverVersion: '20.0',
    );
    await tester.runAsync(() async {
      await OdooSessionManager.saveSessionFromExistingSession(
        OdooClient(url, sessionId: session),
        session,
        url,
        'secret',
      );
      await expectLater(
        OperationsService().fetchPickingTypes(),
        throwsA(isA<OdooSessionExpiredException>()),
      );
      // The sign-in screen restores the last server and looks up its
      // databases, which this fake server cannot answer from a widget test's
      // fake clock; on a real server that lookup succeeds.
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('lastServerUrl');
      await prefs.remove('previous_server_urls');
    });
    await tester.pumpAndSettle();

    expect(find.byType(ServerSetupScreen), findsOneWidget);
    // The snackbar says why, whatever the form shows.
    expect(
      find.text(OdooSessionManager.sessionExpiredMessage),
      findsAtLeastNWidgets(1),
    );
    expect(find.text('operations'), findsNothing);
    expect(navigatorKey.currentState!.canPop(), isFalse);
    expect(await tester.runAsync(OdooSessionManager.getCurrentSession), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => server.close(force: true));
  });

  test('the app resolves its named sign-in route', () {
    final route = RouteGenerator.generateRoute(
      const RouteSettings(name: '/server_setup'),
    );
    expect(route, isA<MaterialPageRoute>());
  });
}

Future<void> _answerLikeOdooAfterDbNameMoved(HttpRequest request) async {
  await utf8.decoder.bind(request).join();
  final expired = request.uri.path == '/web/session/get_session_info';
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode({
    'jsonrpc': '2.0',
    'error': expired
        ? {'code': 100, 'message': 'Odoo Session Expired'}
        : {'code': 404, 'message': '404: Not Found'},
  }));
  await request.response.close();
}
