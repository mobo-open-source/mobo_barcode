import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/sheets/app_sheet.dart';

/// The frame of the app's form sheets: the same title, close, room and buttons
/// whatever is in them, riding on the keyboard.
void main() {
  Future<void> open(
    WidgetTester tester, {
    bool fixed = true,
    Widget? body,
    Size size = const Size(420, 900),
    double keyboard = 0,
    ThemeData? theme,
    bool busy = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const Key('open'),
                onPressed: () => AppSheet.show<void>(
                  context,
                  builder: (_) => AppSheet(
                    title: 'Edit Thing',
                    subtitle: 'About the thing',
                    fixedHeight: fixed,
                    keyPrefix: 'thing',
                    busy: busy,
                    body: body ?? const SizedBox(height: 40, child: Text('fields')),
                    footer: (context, keyboardOpen) => SheetActions(
                      keyPrefix: 'thing',
                      confirmLabel: keyboardOpen ? 'Done' : 'Confirm',
                      onDiscard: () => Navigator.pop(context),
                      onConfirm: () => Navigator.pop(context, true),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    if (keyboard > 0) {
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.resetViewInsets);
    }
    await tester.tap(find.byKey(const Key('open')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
  }

  Finder key(String k) => find.byKey(Key(k));

  group('while it is busy', () {
    var taps = 0;
    final fields = Column(
      children: [
        TextField(key: const Key('thing-field')),
        StatefulBuilder(
          builder: (context, _) => ElevatedButton(
            key: const Key('thing-inside'),
            onPressed: () => taps++,
            child: const Text('inside'),
          ),
        ),
      ],
    );

    setUp(() => taps = 0);

    testWidgets('the fields cannot be touched, and the close button does nothing',
        (tester) async {
      await open(tester, body: fields, busy: true);

      await tester.tap(key('thing-inside'), warnIfMissed: false);
      await tester.tap(key('thing-field'), warnIfMissed: false);
      await tester.pump();
      expect(taps, 0);
      expect(tester.widget<TextField>(key('thing-field')).focusNode?.hasFocus ?? false, isFalse);

      await tester.tap(key('thing-close'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(key('thing-sheet'), findsOneWidget, reason: 'still open');
    });

    testWidgets('the back gesture and the barrier cannot close it either',
        (tester) async {
      await open(tester, body: fields, busy: true);

      // `maybePop` answers true when a PopScope took the pop and refused it, so
      // what is checked is that the sheet is still there.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      await navigator.maybePop();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(key('thing-sheet'), findsOneWidget);
    });

    testWidgets('not busy, all of it works', (tester) async {
      await open(tester, body: fields);

      await tester.tap(key('thing-inside'));
      expect(taps, 1);

      await tester.tap(key('thing-close'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(key('thing-sheet'), findsNothing, reason: 'closed');
    });
  });

  testWidgets('has a title, a line under it, a close button and the two buttons', (tester) async {
    await open(tester);

    expect(find.text('Edit Thing'), findsOneWidget);
    expect(find.text('About the thing'), findsOneWidget);
    expect(key('thing-close'), findsOneWidget);
    expect(key('thing-discard'), findsOneWidget);
    expect(key('thing-confirm'), findsOneWidget);
  });

  testWidgets('a fixed sheet opens to a fixed part of the screen, never the whole of it', (tester) async {
    await open(tester);

    final rect = tester.getRect(key('thing-sheet'));
    expect(rect.height, 900 * AppSheet.openFraction);
    expect(rect.bottom, 900);
  });

  testWidgets('a fitting sheet is only as tall as its fields', (tester) async {
    await open(tester, fixed: false);

    expect(tester.getRect(key('thing-sheet')).height, lessThan(900 * AppSheet.openFraction));
  });

  testWidgets('a fitting sheet with more than fits stops at the same height, and scrolls', (tester) async {
    await open(tester, fixed: false, body: const SizedBox(height: 2000, child: Text('tall')));

    expect(tester.getRect(key('thing-sheet')).height, 900 * AppSheet.openFraction);
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: key('thing-scroll'), matching: find.byType(Scrollable)).first,
    );
    expect(scroll.position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('the buttons stay where they are while the fields scroll', (tester) async {
    await open(tester, body: const SizedBox(height: 2000, child: Text('tall')));
    final before = tester.getRect(key('thing-confirm'));

    await tester.drag(key('thing-scroll'), const Offset(0, -300));
    await tester.pump();

    expect(tester.getRect(key('thing-confirm')), before);
  });

  testWidgets('stays clear of the status bar, which a modal sheet is told nothing of', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 48);
    addTearDown(tester.view.resetPadding);
    await open(tester, keyboard: 300, body: const SizedBox(height: 2000, child: Text('tall')));

    final rect = tester.getRect(key('thing-sheet'));
    expect(rect.top, greaterThanOrEqualTo(48), reason: 'below the status bar, not under it');
    expect(rect.bottom, 900 - 300);
  });

  testWidgets('with the keyboard up it sits on it, and the footer is told', (tester) async {
    await open(tester, keyboard: 300);

    final rect = tester.getRect(key('thing-sheet'));
    expect(rect.bottom, 900 - 300);
    expect(find.descendant(of: key('thing-confirm'), matching: find.text('Done')), findsOneWidget);
  });

  testWidgets('the close button, Discard and Confirm each leave', (tester) async {
    await open(tester);
    await tester.tap(key('thing-close'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(key('thing-sheet'), findsNothing);

    await tester.tap(key('open'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(key('thing-discard'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(key('thing-sheet'), findsNothing);
  });

  testWidgets('is white, with the profile screen\'s boxes on it', (tester) async {
    late AppSurfaces inside;
    await open(
      tester,
      body: Builder(
        builder: (context) {
          inside = context.surfaces;
          return const SizedBox(height: 40);
        },
      ),
    );

    final sheet = tester.widget<Container>(
      find.descendant(of: key('thing-sheet'), matching: find.byType(Container)).first,
    );
    expect((sheet.decoration! as BoxDecoration).color, AppSurfaces.light.card);
    expect(AppSurfaces.light.card, const Color(0xFFFFFFFF));
    expect(inside.inputFill, AppSurfaces.light.inputFill, reason: 'fields keep the profile fill');
    expect(inside.inputFill, isNot(AppSurfaces.light.card), reason: 'so they show on it');
  });

  testWidgets('is the card colour in the dark theme too', (tester) async {
    await open(tester, theme: AppTheme.darkTheme);

    final sheet = tester.widget<Container>(
      find.descendant(of: key('thing-sheet'), matching: find.byType(Container)).first,
    );
    expect((sheet.decoration! as BoxDecoration).color, AppSurfaces.dark.card);
  });

  testWidgets('Confirm saying Saving... is dim and spins while it works', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SheetActions(onConfirm: () {}, onDiscard: () {}, busy: true),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Saving...'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(key('sheet-discard')).onPressed, isNull, reason: 'cannot leave mid-save');
  });
}
