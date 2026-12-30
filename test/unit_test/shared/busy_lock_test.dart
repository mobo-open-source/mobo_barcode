import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/shared/widgets/forms/busy_lock.dart';

/// A form that is saving must not be changeable: not by tapping, not by typing,
/// and not through a field that already has focus.
void main() {
  late FocusNode focus;
  late TextEditingController text;
  late int taps;

  setUp(() {
    focus = FocusNode();
    text = TextEditingController();
    taps = 0;
  });

  tearDown(() {
    focus.dispose();
    text.dispose();
  });

  Future<void> pump(WidgetTester tester, {required bool busy}) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BusyLock(
            busy: busy,
            child: Column(
              children: [
                TextField(key: const Key('field'), controller: text, focusNode: focus),
                ElevatedButton(
                  key: const Key('button'),
                  onPressed: () => taps++,
                  child: const Text('tap'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('not busy: the contents work as they do anywhere', (tester) async {
    await pump(tester, busy: false);

    await tester.tap(find.byKey(const Key('button')));
    await tester.enterText(find.byKey(const Key('field')), 'abc');

    expect(taps, 1);
    expect(text.text, 'abc');
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('busy: a tap does nothing', (tester) async {
    await pump(tester, busy: true);

    await tester.tap(find.byKey(const Key('button')), warnIfMissed: false);

    expect(taps, 0);
  });

  testWidgets('busy: a field cannot be given focus', (tester) async {
    await pump(tester, busy: true);

    await tester.tap(find.byKey(const Key('field')), warnIfMissed: false);
    await tester.pump();
    focus.requestFocus();
    await tester.pump();

    expect(focus.hasFocus, isFalse);
  });

  testWidgets('a field being typed in lets go of focus the moment it locks, '
      'so the keyboard goes', (tester) async {
    await pump(tester, busy: false);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    await pump(tester, busy: true);
    await tester.pump();

    expect(focus.hasFocus, isFalse);
  });

  testWidgets('what was typed stays while locked', (tester) async {
    await pump(tester, busy: false);
    await tester.enterText(find.byKey(const Key('field')), '42');

    await pump(tester, busy: true);
    await tester.pump();

    expect(text.text, '42');
  });

  testWidgets('it works again once the lock is off', (tester) async {
    await pump(tester, busy: true);
    await pump(tester, busy: false);
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byKey(const Key('button')));
    await tester.enterText(find.byKey(const Key('field')), 'x');

    expect(taps, 1);
    expect(text.text, 'x');
  });

  testWidgets('the contents dim while locked and come back after', (tester) async {
    await pump(tester, busy: true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      BusyLock.lockedOpacity,
    );

    await pump(tester, busy: false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 1);
  });
}
