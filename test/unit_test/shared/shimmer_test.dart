import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/loaders/list_shimmer.dart';
import 'package:mobo_barcode/shared/widgets/loaders/pending_cards.dart';
import 'package:mobo_barcode/shared/widgets/loaders/shimmer_overlay.dart';
import 'package:mobo_barcode/shared/widgets/loaders/smooth_switcher.dart';
import 'package:shimmer/shimmer.dart';

/// Loading placeholders: one soft block the size of the card it stands for — the
/// whole card shimmers, nothing is drawn inside it — and a list of them runs a
/// single sweep, so the light travels across all the cards together.
void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget Function(BuildContext) build, {
    Size size = const Size(360, 800),
    ThemeData? theme,
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: size, disableAnimations: disableAnimations),
        child: MaterialApp(
          theme: theme ?? AppTheme.lightTheme,
          home: Scaffold(body: Builder(builder: build)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The placeholder blocks: containers inside a shimmer that are a card-sized
  /// rounded rectangle in the shimmer colour.
  Finder blocks(Color base) => find.descendant(
    of: find.byType(Shimmer),
    matching: find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == base,
    ),
  );

  final base = AppSurfaces.light.shimmerBase;

  group('the skeleton of a form', () {
    testWidgets('is one sweep over every field, labels and all', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildFormShimmer(
          c,
          fields: const [
            FormShimmerField(label: 70, height: 50, trailing: 50),
            FormShimmerField(label: 80, height: 50),
            FormShimmerField(label: 60, height: 62),
          ],
        ),
      );

      // Not a shimmer for each field: the whole form moves with one light.
      expect(find.byType(Shimmer), findsOneWidget);
      // Three labels, three fields, and the scan button's square.
      expect(blocks(base), findsNWidgets(7));
    });

    testWidgets('fields are as high as the ones they stand for', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildFormShimmer(
          c,
          fields: const [FormShimmerField(height: 50), FormShimmerField(height: 62)],
        ),
      );

      final heights = [
        for (final e in blocks(base).evaluate())
          tester.getSize(find.byWidget(e.widget)).height,
      ];
      expect(heights, [50, 62]);
      expect(tester.getSize(blocks(base).first).width, 360,
          reason: 'a field takes the width it is given');
    });

    testWidgets('a trailing square sits beside its field', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildFormShimmer(
          c,
          fields: const [FormShimmerField(height: 50, trailing: 50)],
        ),
      );

      final field = tester.getRect(blocks(base).first);
      final square = tester.getRect(blocks(base).last);
      expect(square.size, const Size(50, 50));
      expect(square.left, greaterThan(field.right));
      expect(square.right, 360);
      expect(square.top, field.top);
    });

    testWidgets('a line is a small block of the width asked for', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildFormShimmer(
          c,
          fields: const [FormShimmerField.line(width: 130)],
        ),
      );

      expect(tester.getSize(blocks(base)), const Size(130, 16));
    });

    testWidgets('the gap before a field is the form\'s, unless it says its own',
        (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildFormShimmer(
          c,
          fields: const [
            FormShimmerField(height: 40),
            FormShimmerField(height: 40),
            FormShimmerField(height: 40, gapBefore: 48),
          ],
        ),
      );

      final rects = [
        for (final e in blocks(base).evaluate())
          tester.getRect(find.byWidget(e.widget)),
      ];
      expect(rects[1].top - rects[0].bottom, 24);
      expect(rects[2].top - rects[1].bottom, 48);
    });

    testWidgets('stands still under "remove animations"', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildFormShimmer(
          c,
          fields: const [FormShimmerField(height: 50)],
        ),
        disableAnimations: true,
      );

      expect(tester.widget<Shimmer>(find.byType(Shimmer)).enabled, isFalse);
    });
  });

  group('suggestion placeholders', () {
    testWidgets('are rows under one sweep', (tester) async {
      await pump(tester, (c) => ListShimmer.buildSuggestionShimmer(c, rows: 3));

      expect(find.byType(Shimmer), findsOneWidget);
      expect(blocks(base), findsNWidgets(3));
      // A 44-high row and the 8 between it and the next.
      expect(tester.getSize(blocks(base).first).height, 44 + 8);
      expect(tester.getSize(blocks(base).last).height, 44);
    });
  });

  group('a placeholder is one whole-card block', () {
    final variants = <String, (Widget Function(BuildContext), double)>{
      // Height of the card plus the vertical margin around it.
      'standard': (ListShimmer.buildListItemShimmer, 96 + 16),
      'simple': (ListShimmer.buildSimpleListItemShimmer, 70 + 12),
      'product': (ListShimmer.buildProductListItemShimmer, 96 + 16),
      'item card': ((c) => ListShimmer.buildItemCardShimmer(c), 122 + 16),
      'item card without progress': (
        (c) => ListShimmer.buildItemCardShimmer(c, withProgress: false),
        104 + 16,
      ),
    };

    for (final entry in variants.entries) {
      testWidgets('${entry.key}: the card shimmers, nothing inside it',
          (tester) async {
        await pump(tester, entry.value.$1);

        expect(find.byType(Shimmer), findsOneWidget);
        expect(blocks(base), findsOneWidget);
        // Nothing drawn inside the card: no rows, columns or text.
        for (final inner in [Row, Column, Text, Icon]) {
          expect(
            find.descendant(
              of: find.byType(Shimmer),
              matching: find.byType(inner),
            ),
            findsNothing,
            reason: '$inner inside the placeholder',
          );
        }
        // It is as tall as the card it stands for, so nothing jumps.
        expect(tester.getSize(blocks(base)).height, entry.value.$2);
      });
    }

    testWidgets('in the dark theme too', (tester) async {
      await pump(
        tester,
        ListShimmer.buildProductListItemShimmer,
        theme: AppTheme.darkTheme,
      );

      expect(blocks(AppSurfaces.dark.shimmerBase), findsOneWidget);
    });
  });

  group('a list of placeholders shares one sweep', () {
    testWidgets('the list', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildListShimmer(
          c,
          itemCount: 5,
          type: ShimmerType.product,
        ),
      );

      expect(find.byType(Shimmer), findsOneWidget);
      expect(blocks(base), findsNWidgets(5));
    });

    testWidgets('the grouped list', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildGroupedListShimmer(
          c,
          groupCount: 2,
          itemsPerGroup: 3,
        ),
      );

      expect(find.byType(Shimmer), findsOneWidget);
    });

    testWidgets('the manufacturing screen: the Producing card, then the rows',
        (tester) async {
      await pump(tester, ListShimmer.buildManufacturingShimmer);

      expect(find.byType(Shimmer), findsOneWidget);
      expect(blocks(base), findsNWidgets(5));
      expect(tester.takeException(), isNull);
    });

    for (final size in const [Size(360, 640), Size(320, 480), Size(900, 1200)]) {
      testWidgets('fits ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await pump(tester, ListShimmer.buildManufacturingShimmer, size: size);
        expect(tester.takeException(), isNull);

        await pump(
          tester,
          (c) => ListShimmer.buildListShimmer(c, itemCount: 10),
          size: size,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('stands still under "remove animations"', (tester) async {
      await pump(
        tester,
        (c) => ListShimmer.buildListShimmer(c, itemCount: 3),
        disableAnimations: true,
      );

      expect(tester.widget<Shimmer>(find.byType(Shimmer)).direction,
          ShimmerDirection.ltr);
      // Still drawn — just not moving.
      expect(blocks(base), findsNWidgets(3));
    });
  });

  group('pending cards', () {
    testWidgets('none shows nothing', (tester) async {
      await pump(tester, (c) => const PendingCards(count: 0));

      expect(find.byType(Shimmer), findsNothing);
    });

    testWidgets('each pending thing is a card under one sweep', (tester) async {
      await pump(tester, (c) => const PendingCards(count: 3));

      expect(find.byType(Shimmer), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('pending-card-')),
        findsNWidgets(3),
      );
    });

    testWidgets('appear and go away smoothly, easing the rows below',
        (tester) async {
      var count = 0;
      late StateSetter set;
      await pump(
        tester,
        (c) => StatefulBuilder(
          builder: (context, setState) {
            set = setState;
            return Column(
              children: [PendingCards(count: count), const Text('row')],
            );
          },
        ),
      );
      final rowAtRest = tester.getTopLeft(find.text('row')).dy;

      set(() => count = 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final midway = tester.getTopLeft(find.text('row')).dy;
      // The shimmer never settles; advance past the 220 ms ease instead.
      await tester.pump(const Duration(milliseconds: 500));
      final settled = tester.getTopLeft(find.text('row')).dy;

      expect(midway, greaterThan(rowAtRest));
      expect(midway, lessThan(settled), reason: 'eased, not jumped');
      expect(settled, rowAtRest + 122 + 16, reason: 'one card, with its margin');

      set(() => count = 0);
      await tester.pump();
      // The cards fade out first (180 ms), then the block eases shut (220 ms).
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getTopLeft(find.text('row')).dy, rowAtRest);
    });
  });

  group('ShimmerOverlay', () {
    var taps = 0;

    Future<void> show(
      WidgetTester tester, {
      required bool active,
      bool disableAnimations = false,
    }) {
      return tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 200,
                  height: 100,
                  child: ShimmerOverlay(
                    active: active,
                    baseColor: AppSurfaces.light.shimmerBase,
                    highlightColor: AppSurfaces.light.shimmerHighlight,
                    borderRadius: BorderRadius.circular(16),
                    child: Material(
                      color: Colors.white,
                      child: InkWell(
                        onTap: () => taps++,
                        child: const Center(child: Text('card')),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    setUp(() => taps = 0);

    testWidgets('inactive: nothing over the card, taps reach it',
        (tester) async {
      await show(tester, active: false);

      expect(find.byType(Shimmer), findsNothing);
      await tester.tap(find.text('card'));
      expect(taps, 1);
    });

    testWidgets('active: the card keeps its content and size, a sheen is over it',
        (tester) async {
      await show(tester, active: false);
      final size = tester.getSize(find.byType(ShimmerOverlay));

      await show(tester, active: true);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('card'), findsOneWidget);
      expect(find.byType(Shimmer), findsOneWidget);
      expect(tester.getSize(find.byType(ShimmerOverlay)), size);
    });

    testWidgets('active: taps are held off until it is done', (tester) async {
      await show(tester, active: true);
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('card'), warnIfMissed: false);
      expect(taps, 0);

      await show(tester, active: false);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('card'));
      expect(taps, 1);
    });

    testWidgets('fades away rather than vanishing', (tester) async {
      await show(tester, active: true);
      await tester.pump(const Duration(milliseconds: 200));
      await show(tester, active: false);
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.byType(Shimmer), findsOneWidget, reason: 'still fading');

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(Shimmer), findsNothing);
    });

    testWidgets('stays still under "remove animations"', (tester) async {
      await show(tester, active: true, disableAnimations: true);
      await tester.pump();

      expect(find.byType(Shimmer), findsOneWidget);
      await show(tester, active: false, disableAnimations: true);
      await tester.pump();
      expect(find.byType(Shimmer), findsNothing);
    });
  });

  group('SmoothSwitcher', () {
    Future<void> show(
      WidgetTester tester,
      String stage,
      String text, {
      bool disableAnimations = false,
    }) => tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: MaterialApp(
          home: Scaffold(
            body: SmoothSwitcher(stage: stage, child: Text(text)),
          ),
        ),
      ),
    );

    testWidgets('fades from one stage to the next, both present on the way',
        (tester) async {
      await show(tester, 'loading', 'shimmer');
      await show(tester, 'content', 'list');
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('shimmer'), findsOneWidget);
      expect(find.text('list'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('shimmer'), findsNothing);
      expect(find.text('list'), findsOneWidget);
    });

    testWidgets('does not animate a change within one stage', (tester) async {
      await show(tester, 'content', 'one');
      await show(tester, 'content', 'two');
      await tester.pump();

      expect(find.text('one'), findsNothing);
      expect(find.text('two'), findsOneWidget);
    });

    testWidgets('honours "remove animations"', (tester) async {
      await show(tester, 'loading', 'shimmer', disableAnimations: true);
      await show(tester, 'content', 'list', disableAnimations: true);
      await tester.pump();

      expect(find.text('shimmer'), findsNothing);
      expect(find.text('list'), findsOneWidget);
    });
  });
}
