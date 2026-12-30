import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/count/widgets/quantity_stepper.dart';

/// The "− 3 +" control shared by the item cards and the Producing card.
void main() {
  Future<void> pump(
    WidgetTester tester, {
    double value = 2,
    FutureOr<void> Function(double)? onChanged,
    bool canIncrement = true,
    bool enabled = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme.copyWith(
          splashFactory: InkRipple.splashFactory,
        ),
        home: Scaffold(
          body: Center(
            child: QuantityStepper(
              value: value,
              onChanged: onChanged,
              canIncrement: canIncrement,
              enabled: enabled,
              keyPrefix: 's',
            ),
          ),
        ),
      ),
    );
  }

  /// The haptic tick is awaited before the callback runs.
  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  }

  testWidgets('shows the value between − and +', (tester) async {
    await pump(tester, value: 3, onChanged: (_) {});

    expect(find.text('3'), findsOneWidget);
    expect(find.byIcon(Icons.remove), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
  });

  testWidgets('a decimal keeps its digits, a whole number loses its .0',
      (tester) async {
    await pump(tester, value: 1.5, onChanged: (_) {});
    expect(find.text('1.5'), findsOneWidget);

    await pump(tester, value: 2.0, onChanged: (_) {});
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('− and + report one less and one more', (tester) async {
    final values = <double>[];
    await pump(tester, value: 2, onChanged: values.add);

    await tap(tester, 's-minus');
    await tap(tester, 's-plus');

    expect(values, [1, 3]);
  });

  testWidgets('− does nothing at zero', (tester) async {
    final values = <double>[];
    await pump(tester, value: 0, onChanged: values.add);

    await tap(tester, 's-minus');

    expect(values, isEmpty);
  });

  testWidgets('+ does nothing once it is not allowed', (tester) async {
    final values = <double>[];
    await pump(tester, value: 4, onChanged: values.add, canIncrement: false);

    await tap(tester, 's-plus');
    await tap(tester, 's-minus');

    expect(values, [3], reason: 'only − is still allowed');
  });

  testWidgets('neither button reacts while it is not enabled', (tester) async {
    final values = <double>[];
    await pump(tester, value: 2, onChanged: values.add, enabled: false);

    await tap(tester, 's-plus');
    await tap(tester, 's-minus');

    expect(values, isEmpty);
  });

  testWidgets('without a callback it is inert', (tester) async {
    await pump(tester, value: 2);

    await tap(tester, 's-plus');

    expect(tester.takeException(), isNull);
  });

  testWidgets('a second tap is ignored until the save has finished',
      (tester) async {
    final values = <double>[];
    final save = Completer<void>();
    await pump(tester, value: 2, onChanged: (v) {
      values.add(v);
      return save.future;
    });

    await tap(tester, 's-plus');
    await tap(tester, 's-plus');

    expect(values, [3], reason: 'the second tap would be worked from a stale 2');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('2'), findsNothing);

    save.complete();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tap(tester, 's-plus');
    expect(values, [3, 3]);
  });

  testWidgets('a failed save unlocks the stepper', (tester) async {
    var calls = 0;
    await pump(tester, value: 2, onChanged: (_) async {
      calls++;
      throw StateError('write failed');
    });

    await tap(tester, 's-plus');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('2'), findsOneWidget);

    await tap(tester, 's-plus');
    expect(calls, 2);
  });
}
