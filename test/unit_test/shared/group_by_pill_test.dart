import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/filters/group_by_pill.dart';

void main() {
  Future<void> show(WidgetTester tester, ThemeData theme) {
    return tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                GroupByPill(label: 'Status', theme: Theme.of(context)),
          ),
        ),
      ),
    );
  }

  ShapeDecoration decoration(WidgetTester tester) {
    final box = tester.widget<Container>(
      find.ancestor(of: find.text('Status'), matching: find.byType(Container)),
    );
    return box.decoration as ShapeDecoration;
  }

  testWidgets('is black with white text and icon in light mode',
      (tester) async {
    await show(tester, AppTheme.lightTheme);

    expect(decoration(tester).color, AppSurfaces.light.inverseSurface);
    expect(
      tester.widget<Text>(find.text('Status')).style?.color,
      AppSurfaces.light.onInverseSurface,
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.layers_outlined)).color,
      AppSurfaces.light.onInverseSurface,
    );
  });

  testWidgets('is white with black text and icon in dark mode',
      (tester) async {
    await show(tester, AppTheme.darkTheme);

    expect(decoration(tester).color, AppSurfaces.dark.inverseSurface);
    expect(
      tester.widget<Text>(find.text('Status')).style?.color,
      AppSurfaces.dark.onInverseSurface,
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.layers_outlined)).color,
      AppSurfaces.dark.onInverseSurface,
    );
  });

  testWidgets('has round ends, a 16px icon, a 6px gap and 13px w600 text',
      (tester) async {
    await show(tester, AppTheme.lightTheme);

    expect(decoration(tester).shape, const StadiumBorder());
    expect(tester.widget<Icon>(find.byIcon(Icons.layers_outlined)).size, 16);

    final text = tester.widget<Text>(find.text('Status'));
    expect(text.style?.fontSize, 13);
    expect(text.style?.fontWeight, FontWeight.w600);

    final gap = tester.widget<SizedBox>(
      find.descendant(
        of: find.byType(GroupByPill),
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 6 && w.child == null,
        ),
      ),
    );
    expect(gap.width, 6);
  });
}
