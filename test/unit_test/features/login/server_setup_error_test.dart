import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_barcode/features/login/pages/login_layout.dart';
import 'package:mobo_barcode/features/login/pages/server_setup_screen.dart';
import 'package:mobo_barcode/features/login/providers/login_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The server-error line under the URL field while the user keeps typing.
///
/// The screen mirrors the provider's error into its own state on every
/// rebuild, so an error left over from the last attempt came straight back
/// after each keystroke had cleared it: the line faded out and in again with
/// every character.
void main() {
  const error = 'Connection timed out. Please check your internet connection '
      'and try again.';

  Future<void> pumpScreen(WidgetTester tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const ServerSetupScreen(),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  LoginProvider providerOf(WidgetTester tester) => Provider.of<LoginProvider>(
        tester.element(find.byType(LoginLayout)),
        listen: false,
      );

  /// A failed fetch, as the provider leaves things for the screen to show.
  Future<void> failLastFetch(WidgetTester tester) async {
    final provider = providerOf(tester);
    provider.errorMessage = error;
    provider.setProtocol('https://'); // notifies the screen
    await tester.pump();
    await tester.pump();
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('shows the error from the last fetch', (tester) async {
    await pumpScreen(tester);
    await failLastFetch(tester);

    expect(find.text(error), findsOneWidget);
    await leave(tester);
  });

  testWidgets('drops the error for good once the URL is edited',
      (tester) async {
    await pumpScreen(tester);
    await failLastFetch(tester);

    await tester.enterText(find.byType(TextField).first, 'odoo.example.com');
    // Past the fade-out, with room for anything that would bring it back.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(error), findsNothing);
    await leave(tester);
  });

  testWidgets('does not bring the error back on the next keystroke',
      (tester) async {
    await pumpScreen(tester);
    await failLastFetch(tester);

    final field = find.byType(TextField).first;
    await tester.enterText(field, 'odoo.example.co');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(error), findsNothing);

    await tester.enterText(field, 'odoo.example.com');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(error), findsNothing);
    await leave(tester);
  });
}
