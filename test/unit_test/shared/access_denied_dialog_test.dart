import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/barcode_access_service.dart';
import 'package:mobo_barcode/shared/widgets/dialogs/access_denied_dialog.dart';

/// An account the app refuses is told so in a blocking dialog with a
/// "Back to Login" button — the same as a server missing Inventory — rather than
/// a snackbar on the configuration screen that disappears unread.
void main() {
  group('the pending sign-out reason', () {
    setUp(() => BarcodeAccessService.consumePendingSignOutDenial());

    test('is nothing until an account has been signed out', () {
      expect(BarcodeAccessService.consumePendingSignOutDenial(), isNull);
    });

    test('keeps which kind of refusal it was', () {
      BarcodeAccessService.setPendingSignOutDenial(AccessDenial.portalUser);

      expect(
        BarcodeAccessService.consumePendingSignOutDenial(),
        AccessDenial.portalUser,
      );
    });

    test('is handed out once, so the dialog cannot come back', () {
      BarcodeAccessService.setPendingSignOutDenial(
        AccessDenial.noInventoryRole,
      );

      expect(
        BarcodeAccessService.consumePendingSignOutDenial(),
        AccessDenial.noInventoryRole,
      );
      expect(BarcodeAccessService.consumePendingSignOutDenial(), isNull);
    });

    test('the latest refusal wins', () {
      BarcodeAccessService.setPendingSignOutDenial(AccessDenial.portalUser);
      BarcodeAccessService.setPendingSignOutDenial(
        AccessDenial.noInventoryRole,
      );

      expect(
        BarcodeAccessService.consumePendingSignOutDenial(),
        AccessDenial.noInventoryRole,
      );
    });
  });

  group('the Access Denied dialog', () {
    Future<void> open(
      WidgetTester tester, {
      required AccessDenial denial,
      String? actionLabel,
      VoidCallback? onClose,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          // The default ripple loads a shader asset unit tests do not have.
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => actionLabel == null
                    ? showAccessDeniedDialog(
                        context,
                        denial: denial,
                        onClose: onClose,
                      )
                    : showAccessDeniedDialog(
                        context,
                        denial: denial,
                        actionLabel: actionLabel,
                        onClose: onClose,
                      ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('reads "Back to Login" unless told otherwise', (tester) async {
      await open(tester, denial: AccessDenial.noInventoryRole);

      expect(find.text('Back to Login'), findsOneWidget);
      expect(find.text('OK'), findsNothing);
    });

    testWidgets('says what is wrong with the account', (tester) async {
      await open(tester, denial: AccessDenial.noInventoryRole);

      expect(find.text('Access Denied — No Inventory Access'), findsOneWidget);
      expect(
        find.text(AccessDenial.noInventoryRole.message),
        findsOneWidget,
      );
    });

    testWidgets('names a portal user as one', (tester) async {
      await open(tester, denial: AccessDenial.portalUser);

      expect(find.text('Access Denied — Portal User'), findsOneWidget);
      expect(find.text(AccessDenial.portalUser.message), findsOneWidget);
    });

    testWidgets('the button closes it and then runs onClose', (tester) async {
      var closed = 0;
      await open(
        tester,
        denial: AccessDenial.noInventoryRole,
        onClose: () => closed++,
      );

      await tester.tap(find.text('Back to Login'));
      await tester.pumpAndSettle();

      expect(find.text(AccessDenial.noInventoryRole.title), findsNothing);
      expect(closed, 1);
    });

    testWidgets('closing it without onClose just closes it', (tester) async {
      await open(tester, denial: AccessDenial.noInventoryRole);

      await tester.tap(find.text('Back to Login'));
      await tester.pumpAndSettle();

      expect(find.text(AccessDenial.noInventoryRole.title), findsNothing);
    });

    testWidgets('cannot be dismissed by tapping outside it', (tester) async {
      await open(tester, denial: AccessDenial.noInventoryRole);

      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      expect(find.text(AccessDenial.noInventoryRole.title), findsOneWidget);
    });

    testWidgets('a server-refused account gets the plain heading', (tester) async {
      await open(tester, denial: AccessDenial.noInventoryAccess);

      expect(find.text('Access Denied'), findsOneWidget);
      expect(
        find.text(AccessDenial.noInventoryAccess.message),
        findsOneWidget,
      );
    });

    testWidgets('a flow that stays in the app can still say "OK"',
        (tester) async {
      await open(
        tester,
        denial: AccessDenial.noInventoryRole,
        actionLabel: 'OK',
      );

      expect(find.text('OK'), findsOneWidget);
      expect(find.text('Back to Login'), findsNothing);
    });
  });
}
