import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_barcode/core/const/keys/global_keys.dart';
import 'package:mobo_barcode/core/odoo/database_expiry.dart';
import 'package:mobo_barcode/core/services/database_expiry_guard.dart';
import 'package:mobo_barcode/features/login/pages/server_setup_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the guard does for real once the database has expired: ends this
/// session, empties the stack, and says why on the server setup screen.
void main() {
  final otherAccount = {
    'userId': '9',
    'username': 'other@example.com',
    'serverUrl': 'https://other.example.com',
    'database': 'other',
  };

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    DatabaseExpiryGuard.reset();
    SharedPreferences.setMockInitialValues({
      'isLoggedIn': true,
      'stored_accounts': [jsonEncode(otherAccount)],
    });
  });

  tearDown(DatabaseExpiryGuard.reset);

  testWidgets('signs out and lands on the server setup screen with the '
      'message', (tester) async {
    // Wide enough for the logo header under the test font.
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const Scaffold(body: Text('home')),
      ),
    );
    // Something on top of home, to show the whole stack goes.
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('a screen in the app')),
      ),
    );
    await tester.pumpAndSettle();

    DatabaseExpiryGuard.check = () async => true;
    await tester.runAsync(() => DatabaseExpiryGuard.onAppResumed());
    await tester.pumpAndSettle();

    expect(find.byType(ServerSetupScreen), findsOneWidget);
    expect(find.text(DatabaseExpiredException.message), findsOneWidget);
    expect(find.text('home'), findsNothing);
    expect(find.text('a screen in the app'), findsNothing);
    expect(navigatorKey.currentState!.canPop(), isFalse);

    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    // This session is gone…
    expect(prefs!.getBool('isLoggedIn'), isNot(true));
    // …but not the other accounts saved on the device, which a full logout
    // would have wiped.
    expect(prefs.getStringList('stored_accounts'), [jsonEncode(otherAccount)]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a valid database leaves the screen alone', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('home')),
      ),
    );

    DatabaseExpiryGuard.check = () async => false;
    await tester.runAsync(() => DatabaseExpiryGuard.onAppResumed());
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(find.byType(ServerSetupScreen), findsNothing);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getBool('isLoggedIn'), isTrue);
  });
}
