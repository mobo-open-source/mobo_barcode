import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/features/operations/widgets/manufacturing_action_bar.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:provider/provider.dart';

import '../../features/count/services/mock_count_services.dart';

/// An outlined button is the brand colour — text and border — in light and
/// dark alike, with no screen choosing its own grey, black or white.
void main() {
  const primary = AppTheme.primaryColor;

  // Built inside each test: the theme loads fonts, which needs the test binding.
  for (final entry in <String, ThemeData Function()>{
    'light': () => AppTheme.lightTheme,
    'dark': () => AppTheme.darkTheme,
  }.entries) {
    group('${entry.key} theme', () {
      testWidgets('a plain OutlinedButton is primary, text and border',
          (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: entry.value(),
            home: Scaffold(
              body: Center(
                child: OutlinedButton(onPressed: () {}, child: const Text('Go')),
              ),
            ),
          ),
        );

        final style = tester.widget<OutlinedButton>(find.byType(OutlinedButton))
            .style;
        // The widget carries no style of its own: it takes the theme's.
        expect(style, isNull);

        final themed = entry.value().outlinedButtonTheme.style!;
        expect(themed.foregroundColor!.resolve({}), primary);
        expect(themed.side!.resolve({})!.color, primary);
        expect(
          themed.side!.resolve({WidgetState.disabled})!.color,
          primary.withValues(alpha: 0.4),
          reason: 'disabled keeps the hue and fades',
        );
        expect(
          themed.foregroundColor!.resolve({WidgetState.disabled}),
          primary.withValues(alpha: 0.4),
        );

        // And what is painted: the label is primary.
        final text = tester.widget<DefaultTextStyle>(
          find.descendant(
            of: find.byType(OutlinedButton),
            matching: find.byType(DefaultTextStyle),
          ).first,
        );
        expect(text.style.color, primary);
      });

      testWidgets('Add Component is primary, text and border', (tester) async {
        await tester.pumpWidget(
          ChangeNotifierProvider<CountProvider>.value(
            value: CountProvider(MockCountServices()),
            child: MaterialApp(
              theme: entry.value(),
              home: Scaffold(
                bottomNavigationBar: ManufacturingActionBar(
                  moId: 5,
                  pickingTypeId: 3,
                  canProduce: true,
                  isBusy: false,
                  onProduce: () {},
                ),
              ),
            ),
          ),
        );

        final button = tester.widget<OutlinedButton>(
          find.byKey(const Key('add-component')),
        );
        // No colour of its own that could differ from the primary one: either
        // none (the theme's applies) or the primary itself.
        expect(button.style?.foregroundColor, isNull);
        final side = button.style?.side?.resolve({});
        if (side != null) expect(side.color, primary);
        expect(entry.value().outlinedButtonTheme.style!.foregroundColor!.resolve({}), primary);
      });
    });
  }
}
