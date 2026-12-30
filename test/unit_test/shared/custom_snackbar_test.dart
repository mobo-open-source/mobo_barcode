import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/snackbars/custom_snackbar.dart';

/// The app's notification, shown where it can be seen: over a sheet or dialog that
/// is open — the page's snack bar would be behind it — and on the page otherwise.
/// Either way it is at the bottom of the screen, where the page's snack bar is.
void main() {
  Future<void> frames(WidgetTester tester, [int count = 8]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  var bottomPresses = 0;

  Future<void> host(WidgetTester tester, {Size size = const Size(420, 900)}) async {
    bottomPresses = 0;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (pageContext) => Scaffold(
            body: Column(
              children: [
                const SizedBox(height: 140),
                ElevatedButton(
                  key: const Key('page-error'),
                  onPressed: () => CustomSnackbar.showError(pageContext, 'Raised from the page'),
                  child: const Text('page error'),
                ),
                ElevatedButton(
                  key: const Key('open-sheet'),
                  onPressed: () => showModalBottomSheet<void>(
                    context: pageContext,
                    isScrollControlled: true,
                    builder: (sheetContext) => SizedBox(
                      height: 600,
                      child: Column(
                        children: [
                          ElevatedButton(
                            key: const Key('sheet-error'),
                            onPressed: () => CustomSnackbar.showError(sheetContext, 'Raised from the sheet'),
                            child: const Text('sheet error'),
                          ),
                          ElevatedButton(
                            key: const Key('sheet-success-then-close'),
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              CustomSnackbar.showSuccess(sheetContext, 'Saved from the sheet');
                            },
                            child: const Text('save'),
                          ),
                          const Spacer(),
                          // At the bottom of the sheet, where the toast lies.
                          ElevatedButton(
                            key: const Key('sheet-bottom'),
                            onPressed: () => bottomPresses++,
                            child: const Text('confirm'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: const Text('open sheet'),
                ),
                ElevatedButton(
                  key: const Key('open-dialog'),
                  onPressed: () => showDialog<void>(
                    context: pageContext,
                    builder: (dialogContext) => AlertDialog(
                      content: ElevatedButton(
                        key: const Key('dialog-error'),
                        onPressed: () => CustomSnackbar.showError(dialogContext, 'Raised from the dialog'),
                        child: const Text('dialog error'),
                      ),
                    ),
                  ),
                  child: const Text('open dialog'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Finder key(String k) => find.byKey(Key(k));

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(key('open-sheet'));
    await frames(tester, 6);
  }

  testWidgets('from the page it is the snack bar, at the bottom, as ever', (tester) async {
    await host(tester);

    await tester.tap(key('page-error'));
    await frames(tester, 4);

    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Raised from the page'), findsOneWidget);
    expect(find.text('Error'), findsOneWidget);
  });

  testWidgets('from a sheet it is shown over the sheet, at the bottom, where it can be seen', (tester) async {
    await host(tester);
    await openSheet(tester);

    await tester.tap(key('sheet-error'));
    await frames(tester, 4);

    expect(find.text('Raised from the sheet'), findsOneWidget);
    expect(find.text('Error'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing, reason: 'the page\'s snack bar would be behind the sheet');
    // At the bottom of the screen (900 high), like the page's snack bar — not at
    // the top — and inside the screen, not slid off it.
    final message = tester.getRect(find.text('Raised from the sheet'));
    expect(message.top, greaterThan(700));
    expect(message.bottom, lessThanOrEqualTo(900));
    // And really on top: it can be tapped through the sheet's barrier.
    expect(tester.any(find.byIcon(Icons.close)), isTrue);
  });

  testWidgets('with the keyboard up it sits above the keyboard, not behind it', (tester) async {
    await host(tester);
    await openSheet(tester);
    // A 300px keyboard.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();

    await tester.tap(key('sheet-error'));
    await frames(tester, 4);

    final message = tester.getRect(find.text('Raised from the sheet'));
    expect(message.bottom, lessThanOrEqualTo(900 - 300));
    expect(message.top, greaterThan(400));
  });

  testWidgets('it slides up from the bottom edge rather than dropping from the top', (tester) async {
    await host(tester);
    await openSheet(tester);

    await tester.tap(key('sheet-error'));
    await tester.pump(const Duration(milliseconds: 60));

    // Just started: still below where it comes to rest, on its way up.
    final starting = tester.getRect(find.text('Raised from the sheet')).top;
    await frames(tester, 4);
    final resting = tester.getRect(find.text('Raised from the sheet')).top;

    expect(starting, greaterThan(resting));
  });

  testWidgets('it goes by itself after its time', (tester) async {
    await host(tester);
    await openSheet(tester);

    await tester.tap(key('sheet-error'));
    await frames(tester, 4);
    expect(find.text('Raised from the sheet'), findsOneWidget);

    await frames(tester, 60);

    expect(find.text('Raised from the sheet'), findsNothing);
  });

  testWidgets('a tap on it sends it away and does not press the button under it', (tester) async {
    await host(tester);
    await openSheet(tester);
    await tester.tap(key('sheet-error'));
    await frames(tester, 4);
    // The toast lies over the sheet's bottom button.
    final toast = tester.getRect(find.text('Raised from the sheet'));
    final button = tester.getRect(key('sheet-bottom'));
    expect(toast.overlaps(button), isTrue, reason: 'the case this guards');

    await tester.tapAt(button.center);
    await frames(tester, 5);

    expect(find.text('Raised from the sheet'), findsNothing);
    expect(bottomPresses, 0, reason: 'the tap went to the toast, not the button');

    // With the toast gone the button is there to press.
    await tester.tap(key('sheet-bottom'));
    expect(bottomPresses, 1);
  });

  testWidgets('its close button sends it away at once', (tester) async {
    await host(tester);
    await openSheet(tester);
    await tester.tap(key('sheet-error'));
    await frames(tester, 4);

    await tester.tap(find.byIcon(Icons.close));
    await frames(tester, 5);

    expect(find.text('Raised from the sheet'), findsNothing);
  });

  testWidgets('a swipe down sends it away', (tester) async {
    await host(tester);
    await openSheet(tester);
    await tester.tap(key('sheet-error'));
    await frames(tester, 4);

    await tester.fling(find.text('Raised from the sheet'), const Offset(0, 200), 800);
    await frames(tester, 5);

    expect(find.text('Raised from the sheet'), findsNothing);
  });

  testWidgets('a newer one replaces it, rather than stacking', (tester) async {
    await host(tester);
    await openSheet(tester);

    await tester.tap(key('sheet-error'));
    await frames(tester, 3);
    await tester.tap(key('sheet-error'));
    await frames(tester, 3);

    expect(find.text('Raised from the sheet'), findsOneWidget);
  });

  testWidgets('from a dialog it is shown above the dialog too', (tester) async {
    await host(tester);
    await tester.tap(key('open-dialog'));
    await frames(tester, 4);

    await tester.tap(key('dialog-error'));
    await frames(tester, 4);

    expect(find.text('Raised from the dialog'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a message sent as the sheet closes is the page\'s, shown at the bottom', (tester) async {
    await host(tester);
    await openSheet(tester);

    await tester.tap(key('sheet-success-then-close'));
    await frames(tester, 6);

    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Saved from the sheet'), findsOneWidget);
  });

  testWidgets('a page message after one over a sheet clears the old one', (tester) async {
    await host(tester);
    await openSheet(tester);
    await tester.tap(key('sheet-error'));
    await frames(tester, 3);
    await tester.tapAt(const Offset(200, 200));
    await frames(tester, 6);
    await tester.tap(key('page-error'));
    await frames(tester, 4);

    expect(find.text('Raised from the page'), findsOneWidget);
    expect(find.text('Raised from the sheet'), findsNothing);
  });
}
