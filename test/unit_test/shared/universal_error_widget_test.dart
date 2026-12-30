import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/theme/app_theme.dart';
import 'package:mobo_barcode/shared/widgets/errors/universal_error_widget.dart';

/// The one error screen every server-loading page shows: robot animation, a
/// short title, a one-line reason and a Retry. It must fit any screen — the
/// old per-page versions overflowed by over a thousand pixels on a traceback.
void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(360, 640),
    double textScale = 1.0,
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: (theme ?? AppTheme.lightTheme).copyWith(
          splashFactory: InkRipple.splashFactory,
        ),
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: app!,
        ),
        home: Scaffold(body: child),
      ),
    );
    await tester.pump();
  }

  testWidgets('shows the robot, a title, the reason and Retry', (tester) async {
    var retried = 0;
    await pump(
      tester,
      UniversalErrorWidget(
        error: ServerUnreachableException('down'),
        onRetry: () => retried++,
      ),
    );

    expect(find.byType(Lottie), findsOneWidget);
    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.textContaining('server address'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    expect(retried, 1);
  });

  testWidgets('the animation is the bundled robot, and it loads', (tester) async {
    await pump(tester, const UniversalErrorWidget(error: 'x'));
    // Lottie parses the composition asynchronously.
    await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 300),
        ));
    await tester.pump();

    expect(find.byType(Lottie), findsOneWidget);
    expect(UniversalErrorWidget.lottieAsset, 'assets/lotties/error_404.json');
    // The icon fallback only appears when the asset fails to load.
    expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
  });

  testWidgets('no Retry button without a callback', (tester) async {
    await pump(tester, const UniversalErrorWidget(error: 'x'));

    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a raw Odoo traceback is never shown', (tester) async {
    const traceback =
        'OdooException: odoo.exceptions.AccessError: You are not allowed to '
        'access Transfer (stock.picking) records.\n'
        'Traceback (most recent call last):\n  File "odoo/http.py", line 1';
    await pump(tester, const UniversalErrorWidget(error: traceback));

    expect(find.text('Access denied'), findsOneWidget);
    expect(find.textContaining('Traceback'), findsNothing);
    expect(find.textContaining('odoo/http.py'), findsNothing);
  });

  group('fits without overflowing', () {
    for (final c in const [
      (name: 'small phone', size: Size(320, 480), scale: 1.0),
      (name: 'landscape', size: Size(640, 300), scale: 1.0),
      (name: 'large text', size: Size(360, 640), scale: 2.0),
      (name: 'tablet', size: Size(900, 1200), scale: 1.0),
    ]) {
      testWidgets(c.name, (tester) async {
        await pump(
          tester,
          UniversalErrorWidget(
            error: NoInternetException('offline'),
            onRetry: () {},
          ),
          size: c.size,
          textScale: c.scale,
        );

        expect(tester.takeException(), isNull);
        expect(find.text('Retry'), findsOneWidget);
      });
    }
  });

  testWidgets('is scrollable when the space is too short, so Retry is reachable',
      (tester) async {
    await pump(
      tester,
      UniversalErrorWidget(error: 'x', onRetry: () {}),
      size: const Size(640, 220),
      textScale: 1.5,
    );

    await tester.scrollUntilVisible(find.text('Retry'), 50);
    expect(tester.takeException(), isNull);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('works in the dark theme', (tester) async {
    await pump(
      tester,
      UniversalErrorWidget(error: 'x', onRetry: () {}),
      theme: AppTheme.darkTheme,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Something went wrong'), findsOneWidget);
  });
}
