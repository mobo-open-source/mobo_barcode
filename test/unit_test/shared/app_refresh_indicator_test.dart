import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/loaders/app_refresh_indicator.dart';
import 'package:mobo_barcode/shared/widgets/navigation/app_back_button.dart';

/// Pull to refresh: a short list can be pulled, the spinner stays long enough to
/// be seen, and a refresh that failed says so.
void main() {
  /// Long enough for the minimum spinner time and the indicator's own hide.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Widget host({
    required Future<bool> Function() onRefresh,
    int rows = 3,
    ScrollPhysics? physics = const AlwaysScrollableScrollPhysics(),
    ScrollController? controller,
    Duration minimum = const Duration(milliseconds: 600),
  }) => MaterialApp(
    theme: AppTheme.lightTheme,
    home: Scaffold(
      body: AppRefreshIndicator(
        onRefresh: onRefresh,
        minimum: minimum,
        failureMessage: 'No luck',
        child: ListView(
          controller: controller,
          physics: physics,
          children: [for (var i = 0; i < rows; i++) ListTile(title: Text('Row $i'))],
        ),
      ),
    ),
  );

  testWidgets('a short list can be pulled', (tester) async {
    var refreshed = 0;
    await tester.pumpWidget(host(onRefresh: () async => ++refreshed > 0));

    await pull(tester);
    await settle(tester);

    expect(refreshed, 1);
  });

  testWidgets('a list with its own controller needs the physics to be pulled',
      (tester) async {
    var refreshed = 0;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(
        onRefresh: () async => ++refreshed > 0,
        physics: null,
        controller: controller,
      ),
    );

    await pull(tester);
    await settle(tester);
    expect(refreshed, 0, reason: 'short, and left to default, it cannot be pulled');

    await tester.pumpWidget(
      host(onRefresh: () async => ++refreshed > 0, controller: controller),
    );
    await pull(tester);
    await settle(tester);
    expect(refreshed, 1, reason: 'with the physics it can — as the transfers list is');
  });

  testWidgets('shows a spinner while it refreshes', (tester) async {
    final gate = Completer<bool>();
    await tester.pumpWidget(host(onRefresh: () => gate.future));

    await pull(tester);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);

    gate.complete(true);
    await settle(tester);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('a quick refresh still keeps the spinner up for a moment',
      (tester) async {
    await tester.pumpWidget(host(onRefresh: () async => true));

    await pull(tester);
    // Answered at once, yet the spinner is still there well after.
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);

    await settle(tester);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('a refresh that fails says so', (tester) async {
    await tester.pumpWidget(host(onRefresh: () async => false));

    await pull(tester);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }

    expect(find.text('No luck'), findsOneWidget);
  });

  testWidgets('a refresh that worked says nothing', (tester) async {
    await tester.pumpWidget(host(onRefresh: () async => true));

    await pull(tester);
    await settle(tester);

    expect(find.text('No luck'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('the rows stay while it refreshes', (tester) async {
    final gate = Completer<bool>();
    await tester.pumpWidget(host(onRefresh: () => gate.future));

    await pull(tester);

    expect(find.text('Row 0'), findsOneWidget);
    expect(find.text('Row 2'), findsOneWidget);
    gate.complete(true);
    await settle(tester);
  });

  group('the back arrow', () {
    Future<void> pushed(WidgetTester tester, Widget appBar) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: appBar is AppBar ? appBar : null,
                      body: const Text('second'),
                    ),
                  ),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
    }

    testWidgets('an app bar with no leading of its own gets the app\'s arrow',
        (tester) async {
      await pushed(tester, AppBar(title: const Text('Page')));

      expect(find.byType(HugeIcon), findsOneWidget);
      expect(tester.widget<HugeIcon>(find.byType(HugeIcon)).icon,
          HugeIcons.strokeRoundedArrowLeft01);
      expect(find.byIcon(Icons.arrow_back), findsNothing);
      expect(find.byIcon(Icons.arrow_back_ios), findsNothing);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('second'), findsNothing, reason: 'it went back');
    });

    testWidgets('AppBackButton is that arrow, and goes back', (tester) async {
      await pushed(
        tester,
        AppBar(leading: const AppBackButton(), title: const Text('Page')),
      );

      expect(
        tester.widget<HugeIcon>(find.byType(HugeIcon)).icon,
        HugeIcons.strokeRoundedArrowLeft01,
      );
      await tester.tap(find.byType(AppBackButton));
      await tester.pumpAndSettle();

      expect(find.text('second'), findsNothing);
    });

    testWidgets('it can ask first, instead of going back', (tester) async {
      var asked = 0;
      await pushed(
        tester,
        AppBar(
          leading: AppBackButton(onPressed: () => asked++),
          title: const Text('Page'),
        ),
      );

      await tester.tap(find.byType(AppBackButton));
      await tester.pumpAndSettle();

      expect(asked, 1);
      expect(find.text('second'), findsOneWidget, reason: 'it stayed');
    });

    testWidgets('it takes the app bar\'s colour in either theme', (tester) async {
      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              appBar: AppBar(leading: const AppBackButton(), title: const Text('P')),
            ),
          ),
        );
        final icon = tester.widget<HugeIcon>(find.byType(HugeIcon));
        expect(icon.color, isNotNull);
        expect(icon.size, 24);
      }
    });
  });
}
