import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_barcode/core/odoo/database_expiry.dart';
import 'package:mobo_barcode/features/login/pages/credentials_screen.dart';
import 'package:mobo_barcode/features/login/pages/login_layout.dart';
import 'package:mobo_barcode/features/login/pages/server_setup_screen.dart';
import 'package:mobo_barcode/features/login/providers/login_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where an expired database is explained: the server setup screen, which the
/// user is sent back to from the sign-in screens, from app start and from a
/// resumed session — and where they can pick another server or database.
void main() {
  const message = DatabaseExpiredException.message;

  Future<void> pumpScreen(WidgetTester tester, {String? initialError}) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    // Wide enough for the logo header: under the test font its text overflows
    // a phone-sized row, which has nothing to do with what is tested here.
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: ServerSetupScreen(initialError: initialError),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  LoginProvider providerOf(WidgetTester tester) => Provider.of<LoginProvider>(
        tester.element(find.byType(LoginLayout)),
        listen: false,
      );

  /// Ends the test with the screen gone, so its debounce timer is cancelled
  /// rather than left pending.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
  }

  /// Gets the screen to where Next is enabled, the way choosing a server and a
  /// database would.
  Future<void> chooseServerAndDatabase(WidgetTester tester) async {
    final provider = providerOf(tester);
    provider.setUrlFromFullUrl('https://odoo.example.com');
    provider.urlCheck = true;
    provider.dropdownItems = ['expired_db'];
    provider.setDatabase('expired_db');
    await tester.pump();
  }

  testWidgets('shows the message it was opened with', (tester) async {
    await pumpScreen(tester, initialError: message);

    expect(find.text(message), findsOneWidget);
    await leave(tester);
  });

  testWidgets('shows nothing when opened without one', (tester) async {
    await pumpScreen(tester);

    expect(find.text(message), findsNothing);
    await leave(tester);
  });

  testWidgets('drops the message when the server URL is edited',
      (tester) async {
    await pumpScreen(tester, initialError: message);

    await tester.enterText(find.byType(TextField).first, 'odoo.example.com');
    await tester.pump();

    expect(find.text(message), findsNothing);
    await leave(tester);
  });

  testWidgets('drops the message when the protocol is changed',
      (tester) async {
    await pumpScreen(tester, initialError: message);

    tester
        .widget<LoginUrlTextField>(find.byType(LoginUrlTextField))
        .onProtocolChanged!('http://');
    await tester.pump();

    expect(find.text(message), findsNothing);
    await leave(tester);
  });

  testWidgets('drops the message when another database is picked',
      (tester) async {
    await pumpScreen(tester, initialError: message);
    await chooseServerAndDatabase(tester);
    // Restoring the server did not take it away.
    expect(find.text(message), findsOneWidget);

    tester
        .widget<LoginDropdownField>(find.byType(LoginDropdownField))
        .onChanged!('another_db');
    await tester.pump();

    expect(find.text(message), findsNothing);
    await leave(tester);
  });

  testWidgets('keeps the message while the last-used server is restored',
      (tester) async {
    await pumpScreen(tester, initialError: message);
    final provider = providerOf(tester);

    // What the provider does by itself when the screen opens: fills in the
    // last-used server and database, and clears its own error while it loads
    // the database list. None of it is the user changing anything.
    provider.setUrlFromFullUrl('https://restored.example.com');
    provider.errorMessage = null;
    provider.setDatabase('restored_db');
    await tester.pump();
    await tester.pump();

    expect(find.text(message), findsOneWidget);
    await leave(tester);
  });

  group('after the sign-in screens', () {
    testWidgets('shows the message they pop with', (tester) async {
      await pumpScreen(tester);
      await chooseServerAndDatabase(tester);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      // The URL screen says it is the one that can show the answer.
      final credentials = tester.widget<CredentialsScreen>(
        find.byType(CredentialsScreen),
      );
      expect(credentials.fromServerSetup, isTrue);
      expect(credentials.database, 'expired_db');

      Navigator.of(tester.element(find.byType(CredentialsScreen)))
          .pop(message);
      await tester.pumpAndSettle();

      expect(find.byType(CredentialsScreen), findsNothing);
      expect(find.text(message), findsOneWidget);
      await leave(tester);
    });

    testWidgets('shows nothing when they are left with Back', (tester) async {
      await pumpScreen(tester);
      await chooseServerAndDatabase(tester);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(CredentialsScreen))).pop();
      await tester.pumpAndSettle();

      expect(find.text(message), findsNothing);
      await leave(tester);
    });

    testWidgets('forgets an older message when Next is pressed again',
        (tester) async {
      await pumpScreen(tester, initialError: message);
      await chooseServerAndDatabase(tester);
      expect(find.text(message), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(CredentialsScreen))).pop();
      await tester.pumpAndSettle();

      expect(find.text(message), findsNothing);
      await leave(tester);
    });
  });
}
