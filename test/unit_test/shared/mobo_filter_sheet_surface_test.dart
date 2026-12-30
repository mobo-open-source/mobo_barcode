import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/design/mobo_tokens.dart';
import 'package:mobo_barcode/shared/search/mobo_search_catalog.dart';
import 'package:mobo_barcode/shared/widgets/mobo/mobo_filter_sheet.dart';

/// The filter sheet stands off from the cards behind it: a near-white grey in the
/// light theme and `#1E1E1E` in the dark one.
void main() {
  Future<void> open(WidgetTester tester, ThemeData theme) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        themeAnimationDuration: Duration.zero,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showMoboFilterSheet(
                context: context,
                filters: [
                  MoboSearchFilter(
                    id: 'draft',
                    label: 'Draft',
                    section: 0,
                    leaves: (_) => const [],
                  ),
                ],
                groupBys: const [
                  MoboGroupByOption(
                    field: 'state',
                    label: 'Status',
                    description: 'Status',
                    icon: Icons.flag_outlined,
                  ),
                ],
                selectedFilterIds: const {},
                groupBy: null,
                onApply: (_) {},
                onClearAll: () {},
                dateSectionLabel: 'Date',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('is darker than the cards in dark mode', (tester) async {
    await open(tester, AppTheme.darkTheme);

    final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
    expect(sheet.backgroundColor, const Color(0xFF1E1E1E));
  });

  testWidgets('and a light grey in light mode', (tester) async {
    await open(tester, AppTheme.lightTheme);

    final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
    expect(sheet.backgroundColor, Colors.grey[50]);
  });

  /// The Mobo palette the given theme resolves to.
  Future<MoboColors> moboColors(WidgetTester tester, ThemeData theme) async {
    late MoboColors colors;
    await tester.pumpWidget(
      MaterialApp(
        // Distinct keys so a second theme is a fresh tree, not a theme change
        // the app would animate towards.
        key: UniqueKey(),
        theme: theme,
        themeAnimationDuration: Duration.zero,
        home: Builder(
          builder: (context) {
            colors = context.mobo;
            return const SizedBox();
          },
        ),
      ),
    );
    return colors;
  }

  testWidgets('the Mobo surface token is the card colour in both themes',
      (tester) async {
    final light = await moboColors(tester, AppTheme.lightTheme);
    final dark = await moboColors(tester, AppTheme.darkTheme);

    expect(light.surface, AppSurfaces.light.card);
    expect(dark.surface, AppSurfaces.dark.card);
  });
}
