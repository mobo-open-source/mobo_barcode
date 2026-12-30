import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/shared/widgets/dialogs/data_loss_warning_dialog.dart';

/// "Keep Editing" is the safe answer on the Discard Changes dialog, and it is
/// drawn in the app's primary colour — text and border — rather than grey.
void main() {
  const primary = Color(0xFFC2385C);

  Future<void> pumpDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          primaryColor: primary,
          splashFactory: NoSplash.splashFactory,
          extensions: const [AppSurfaces.light],
        ),
        home: Scaffold(
          body: DataLossWarningDialog(
            title: 'Discard Changes?',
            message: 'You have unsaved changes.',
            confirmText: 'Discard',
            cancelText: 'Keep Editing',
            onConfirm: () {},
          ),
        ),
      ),
    );
  }

  testWidgets('Keep Editing is written in the primary colour', (tester) async {
    await pumpDialog(tester);

    final label = tester.widget<Text>(find.text('Keep Editing'));
    expect(label.style?.color, primary);
  });

  testWidgets('Keep Editing has a primary-coloured border', (tester) async {
    await pumpDialog(tester);

    final button = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('Keep Editing'),
        matching: find.byType(TextButton),
      ),
    );
    final shape = button.style!.shape!.resolve(<WidgetState>{})
        as RoundedRectangleBorder;
    expect(shape.side.color, primary);
  });

  testWidgets('Discard keeps its filled primary button', (tester) async {
    await pumpDialog(tester);

    final button = tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.text('Discard'),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(button.style!.backgroundColor!.resolve(<WidgetState>{}), primary);
  });
}
