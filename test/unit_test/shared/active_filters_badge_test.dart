import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/filters/active_filters_badge.dart';

void main() {
  Future<void> show(WidgetTester tester, ThemeData theme, int count) {
    return tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                ActiveFiltersBadge(count: count, theme: Theme.of(context)),
          ),
        ),
      ),
    );
  }

  /// The capsule's fill and its label colour.
  (Color?, Color?) capsule(WidgetTester tester) {
    final box = tester.widget<Container>(
      find.ancestor(
        of: find.text('2 Active'),
        matching: find.byType(Container),
      ),
    );
    final text = tester.widget<Text>(find.text('2 Active'));
    return (
      (box.decoration as ShapeDecoration).color,
      text.style?.color,
    );
  }

  testWidgets('is black with white text in light mode', (tester) async {
    await show(tester, AppTheme.lightTheme, 2);

    final (fill, label) = capsule(tester);
    expect(fill, AppSurfaces.light.inverseSurface);
    expect(fill, const Color(0xFF000000));
    expect(label, AppSurfaces.light.onInverseSurface);
  });

  testWidgets('is a 36px capsule with 14px sides and 13px w600 text',
      (tester) async {
    await show(tester, AppTheme.lightTheme, 2);

    final box = tester.widget<Container>(
      find.ancestor(
        of: find.text('2 Active'),
        matching: find.byType(Container),
      ),
    );
    expect(box.padding, const EdgeInsets.symmetric(horizontal: 14));
    expect((box.decoration as ShapeDecoration).shape, const StadiumBorder());
    expect(tester.getSize(find.byWidget(box)).height, 36);

    final text = tester.widget<Text>(find.text('2 Active'));
    expect(text.style?.fontSize, 13);
    expect(text.style?.fontWeight, FontWeight.w600);
  });

  testWidgets('is white with black text in dark mode', (tester) async {
    await show(tester, AppTheme.darkTheme, 2);

    final (fill, label) = capsule(tester);
    expect(fill, AppSurfaces.dark.inverseSurface);
    expect(fill, const Color(0xFFFFFFFF));
    expect(label, AppSurfaces.dark.onInverseSurface);
  });

  testWidgets('says nothing is applied when there are no filters',
      (tester) async {
    await show(tester, AppTheme.lightTheme, 0);

    expect(find.text('No filters applied'), findsOneWidget);
    expect(find.textContaining('active'), findsNothing);
  });
}
