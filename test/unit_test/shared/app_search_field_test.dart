import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/forms/app_search_field.dart';

/// The search field's list over a form that puts the keyboard away when it is
/// dragged: scrolling the list must not count as dragging the form.
void main() {
  final names = [for (var i = 1; i <= 40; i++) 'Option $i'];
  final picked = <String>[];

  setUp(picked.clear);

  Future<void> host(WidgetTester tester, TextEditingController controller) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                AppSearchField<String>(
                  key: const Key('field'),
                  controller: controller,
                  icon: HugeIcons.strokeRoundedPackage,
                  hint: 'Search',
                  search: (q) async => [
                    for (final n in names)
                      if (n.toLowerCase().contains(q.toLowerCase())) n,
                  ],
                  title: (s) => s,
                  onSelected: picked.add,
                ),
                const SizedBox(key: Key('below'), height: 900),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Taps the field and lets its list open: the results arrive a frame after the
  /// tap, and the list grows in over the frames after that.
  Future<void> openList(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('field')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the list opens right under the field, and pushes what is below it down', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await host(tester, controller);
    double height() => tester.getSize(find.byKey(const Key('field'))).height;
    final heightBefore = height();

    await openList(tester);

    final field = tester.getRect(find.byType(TextField));
    final first = tester.getRect(find.text('Option 1'));
    expect(first.top, greaterThan(field.bottom), reason: 'under the field');
    expect(first.top - field.bottom, lessThan(60), reason: 'right under it, not floating elsewhere');
    expect(height(), greaterThan(heightBefore + 100),
        reason: 'it is part of the form, so the form makes room for it');
  });

  testWidgets('a tap on a row chooses it, fills the field and closes the list', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await host(tester, controller);
    await openList(tester);

    await tester.tap(find.text('Option 3'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(picked, ['Option 3']);
    expect(controller.text, 'Option 3');
    expect(find.text('Option 4'), findsNothing, reason: 'the list is closed');
  });

  testWidgets('a tap elsewhere closes the list and puts the keyboard away', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await host(tester, controller);
    await openList(tester);

    await tester.tapAt(const Offset(340, 620));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Option 1'), findsNothing);
    expect(picked, isEmpty);
  });

  testWidgets('typing narrows the list, and the choice is forgotten', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await host(tester, controller);
    await openList(tester);

    await tester.enterText(find.byType(TextField), 'Option 3');
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Option 2'), findsNothing);
    // The row, and the text typed.
    expect(find.text('Option 3'), findsWidgets);
  });

  testWidgets('nothing found says so', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await host(tester, controller);
    await openList(tester);

    await tester.enterText(find.byType(TextField), 'zzz');
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Nothing found'), findsOneWidget);
  });

  testWidgets('dragging the list scrolls it, and leaves the keyboard and the list open', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await host(tester, controller);

    await openList(tester);
    expect(find.text('Option 1'), findsOneWidget);
    final onList = tester.getCenter(find.text('Option 2'));
    final formOffset = tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

    for (var i = 0; i < 4; i++) {
      await tester.dragFrom(onList, const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 300));
    }

    expect(find.text('Option 1'), findsNothing, reason: 'the list scrolled');
    expect(find.textContaining('Option '), findsWidgets, reason: 'and is still open');
    expect(
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels,
      formOffset,
      reason: 'the form behind it did not move',
    );
    expect(
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() ??
          FocusManager.instance.primaryFocus?.context?.widget,
      isA<EditableText>(),
      reason: 'the field keeps the focus, so the keyboard stays',
    );
  });

  testWidgets('dragging the form behind still puts the keyboard away', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await host(tester, controller);
    await openList(tester);

    await tester.dragFrom(const Offset(340, 500), const Offset(0, -150));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      FocusManager.instance.primaryFocus?.context?.widget,
      isNot(isA<EditableText>()),
      reason: 'a drag on the form is still a drag on the form',
    );
  });
}
