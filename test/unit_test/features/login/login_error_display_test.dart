import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/database_expiry.dart';
import 'package:mobo_barcode/features/login/pages/login_layout.dart';

/// The error row under the sign-in forms keeps the button where it is when
/// there is nothing to say (a minimum height), but a message that needs three
/// lines on a narrow phone — the expired-database one does — has to be able to
/// grow rather than overflow.
void main() {
  Future<Size> rowSize(
    WidgetTester tester,
    String? error, {
    double width = 280,
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: LoginErrorDisplay(error: error),
            ),
          ),
        ),
      ),
    );
    // The row fades its message in and out.
    await tester.pumpAndSettle();
    return tester.getSize(find.byType(LoginErrorDisplay));
  }

  for (final brightness in Brightness.values) {
    group('in the ${brightness.name} theme', () {
      testWidgets('is 40 high when there is nothing to say', (tester) async {
        final size = await rowSize(tester, null, brightness: brightness);

        expect(size.height, 40);
        expect(tester.takeException(), isNull);
      });

      testWidgets('stays 40 high for a short message', (tester) async {
        final size = await rowSize(
          tester,
          'Wrong password',
          brightness: brightness,
        );

        expect(find.text('Wrong password'), findsOneWidget);
        expect(size.height, 40);
        expect(tester.takeException(), isNull);
      });

      testWidgets('grows for the expired-database message at 280 px without '
          'overflowing', (tester) async {
        final size = await rowSize(
          tester,
          DatabaseExpiredException.message,
          brightness: brightness,
        );

        expect(find.text(DatabaseExpiredException.message), findsOneWidget);
        expect(size.height, greaterThan(40));
        expect(size.width, 280);
        // A fixed-height row throws a RenderFlex overflow here.
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('goes back to its minimum when the message is cleared',
      (tester) async {
    await rowSize(tester, DatabaseExpiredException.message);
    final cleared = await rowSize(tester, null);

    expect(cleared.height, 40);
    expect(find.text(DatabaseExpiredException.message), findsNothing);
  });
}
