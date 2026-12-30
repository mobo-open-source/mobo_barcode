import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/widgets/count_action_bar.dart';
import 'package:provider/provider.dart';

import '../services/mock_count_services.dart';
import '../../../helpers/spinner.dart';

/// Put in Pack and Validate, side by side, fixed to the foot of a transfer's
/// screen.
class _SpyProvider extends CountProvider {
  _SpyProvider() : super(MockCountServices());

  Completer<Map<String, dynamic>>? packing;
  int packed = 0;

  @override
  Future<Map<String, dynamic>> putInPack() {
    packed++;
    return (packing = Completer<Map<String, dynamic>>()).future;
  }
}

void main() {
  late _SpyProvider provider;
  var validated = 0;

  setUp(() {
    provider = _SpyProvider();
    validated = 0;
  });

  Future<void> bar(
    WidgetTester tester, {
    bool showPutInPack = true,
    bool canValidate = true,
    bool isValidating = false,
    Size size = const Size(360, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<CountProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme.copyWith(
            splashFactory: InkRipple.splashFactory,
          ),
          home: Scaffold(
            body: const SizedBox.expand(),
            bottomNavigationBar: CountActionBar(
              showPutInPack: showPutInPack,
              canValidate: canValidate,
              isValidating: isValidating,
              onValidate: () => validated++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  ElevatedButton validate(WidgetTester tester) =>
      tester.widget<ElevatedButton>(find.byKey(const Key('validate')));
  OutlinedButton pack(WidgetTester tester) =>
      tester.widget<OutlinedButton>(find.byKey(const Key('put-in-pack')));

  testWidgets('Put in Pack and Validate share one row, fixed to the bottom',
      (tester) async {
    await bar(tester);

    expect(find.text('Put in Pack'), findsOneWidget);
    expect(find.text('Validate'), findsOneWidget);
    expect(
      tester.getCenter(find.byKey(const Key('put-in-pack'))).dy,
      tester.getCenter(find.byKey(const Key('validate'))).dy,
      reason: 'one row',
    );
    // Side by side, sharing the width.
    final left = tester.getRect(find.byKey(const Key('put-in-pack')));
    final right = tester.getRect(find.byKey(const Key('validate')));
    expect(left.right, lessThan(right.left));
    expect((left.width - right.width).abs(), lessThan(1));
    expect(right.bottom, greaterThan(640 - 90), reason: 'at the screen foot');
  });

  testWidgets('without packing, Validate takes the whole bar', (tester) async {
    await bar(tester, showPutInPack: false);

    expect(find.byKey(const Key('put-in-pack')), findsNothing);
    final width = tester.getSize(find.byKey(const Key('validate'))).width;
    expect(width, greaterThan(360 - 40));
  });

  testWidgets('Put in Pack is the outlined primary button, Validate the filled one',
      (tester) async {
    await bar(tester);

    expect(find.byType(OutlinedButton), findsOneWidget);
    expect(find.byType(ElevatedButton), findsOneWidget);
    expect(AppTheme.lightTheme.outlinedButtonTheme.style!.foregroundColor!.resolve({}),
        AppTheme.primaryColor);
  });

  testWidgets('Validate runs the screen\'s validation', (tester) async {
    await bar(tester);

    await tester.tap(find.byKey(const Key('validate')));

    expect(validated, 1);
  });

  testWidgets('Validate waits when there is nothing to validate', (tester) async {
    await bar(tester, canValidate: false);

    await tester.tap(find.byKey(const Key('validate')));

    expect(validated, 0);
    expect(validate(tester).onPressed, isNull);
    expect(pack(tester).onPressed, isNotNull, reason: 'Put in Pack is separate');
  });

  testWidgets('while validating it spins, says so, and nothing can be pressed',
      (tester) async {
    await bar(tester, isValidating: true);

    expect(find.text('Validating...'), findsOneWidget);
    expect(find.text('Validate'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('validate')),
        matching: findSpinner(),
      ),
      findsOneWidget,
    );
    expect(validate(tester).onPressed, isNull);
    expect(pack(tester).onPressed, isNull);
  });

  testWidgets('Put in Pack spins while it runs and holds both buttons',
      (tester) async {
    await bar(tester);

    await tester.tap(find.byKey(const Key('put-in-pack')));
    await tester.pump();

    expect(provider.packed, 1);
    expect(
      find.descendant(
        of: find.byKey(const Key('put-in-pack')),
        matching: findSpinner(),
      ),
      findsOneWidget,
    );
    expect(pack(tester).onPressed, isNull);
    expect(validate(tester).onPressed, isNull);

    provider.packing!.complete({'success': true, 'message': 'Packed'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(pack(tester).onPressed, isNotNull);
    expect(validate(tester).onPressed, isNotNull);
  });

  testWidgets('a failing Put in Pack releases the buttons', (tester) async {
    await bar(tester);

    await tester.tap(find.byKey(const Key('put-in-pack')));
    await tester.pump();
    provider.packing!.completeError(Exception('refused'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(pack(tester).onPressed, isNotNull);
    expect(validate(tester).onPressed, isNotNull);
  });

  testWidgets('fits a compact phone', (tester) async {
    await bar(tester, size: const Size(320, 480));

    expect(tester.takeException(), isNull);
  });
}
