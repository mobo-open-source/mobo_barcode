import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/count/model/validation_choice.dart';
import 'package:mobo_barcode/features/count/widgets/validation_choice_dialog.dart';

/// The unfulfilled-items prompt is shared by the picking screen, the count
/// list and the manufacturing screen. Cancel lives in the title row as an X,
/// and the two real choices sit side by side in one row.
void main() {
  // The sentinel distinguishes "dialog returned null" from "still open".
  const pending = Object();

  Future<void> open(
    WidgetTester tester,
    void Function(Object? result) onResult, {
    Size size = const Size(360, 640),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        // InkSparkle (the M3 default splash) loads a shader that fails to decode
        // under some local SDK builds; the ripple has the same layout.
        theme: AppTheme.lightTheme.copyWith(
          splashFactory: InkRipple.splashFactory,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async => onResult(
                  await showValidationChoiceDialog(
                    context,
                    title: 'Unfulfilled Items',
                    message: 'You have 1 unfulfilled item(s).',
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('X sits at the right end of the title row; no Cancel button',
      (tester) async {
    await open(tester, (_) {});

    expect(find.text('Cancel'), findsNothing);

    final title = tester.getRect(find.text('Unfulfilled Items'));
    final close = tester.getRect(find.byIcon(Icons.close));
    // The visible card, not the Dialog's full-width inset wrapper.
    final dialog = tester.getRect(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first,
    );

    expect(close.left, greaterThan(title.right));
    expect(close.center.dy, closeTo(title.center.dy, 4));
    // Right-aligned inside the dialog padding.
    expect(dialog.right - close.right, lessThan(30));
  });

  testWidgets('Create Backorder and Validate Anyway share one row',
      (tester) async {
    await open(tester, (_) {});

    final backorder = tester.getRect(
      find.widgetWithText(OutlinedButton, 'Create Backorder'),
    );
    final validate = tester.getRect(
      find.widgetWithText(ElevatedButton, 'Validate Anyway'),
    );

    expect(backorder.center.dy, closeTo(validate.center.dy, 0.5));
    expect(backorder.right, lessThan(validate.left));
    expect(backorder.width, closeTo(validate.width, 0.5));
  });

  testWidgets('Create Backorder is outlined with brand-coloured border + text',
      (tester) async {
    await open(tester, (_) {});

    final button = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Create Backorder'),
    );
    final side = button.style!.side!.resolve({})!;
    expect(side.color, const Color(0xFFC03355));

    final label = tester.widget<Text>(find.text('Create Backorder'));
    expect(label.style!.color, const Color(0xFFC03355));

    // Validate Anyway stays the filled primary action.
    final validate = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Validate Anyway'),
    );
    expect(validate.style!.backgroundColor!.resolve({}),
        const Color(0xFFC03355));
  });

  testWidgets('no overflow on a narrow screen with large text', (tester) async {
    await open(tester, (_) {},
        size: const Size(320, 568), textScale: 1.4);

    expect(tester.takeException(), isNull);
    expect(find.text('Create Backorder'), findsOneWidget);
    expect(find.text('Validate Anyway'), findsOneWidget);
  });

  testWidgets('X returns cancel', (tester) async {
    Object? result = pending;
    await open(tester, (r) => result = r);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(result, ValidationChoice.cancel);
  });

  testWidgets('buttons return their own choice', (tester) async {
    Object? result = pending;
    await open(tester, (r) => result = r);
    await tester.tap(find.text('Create Backorder'));
    await tester.pumpAndSettle();
    expect(result, ValidationChoice.createBackorder);

    result = pending;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Validate Anyway'));
    await tester.pumpAndSettle();
    expect(result, ValidationChoice.validateAnyway);
  });

  testWidgets('tapping outside returns null, never a validating choice',
      (tester) async {
    Object? result = pending;
    await open(tester, (r) => result = r);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
