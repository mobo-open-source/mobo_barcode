import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/shared/widgets/mobo/mobo_logo_header.dart';

/// The icon and the name read as one line: the icon is as tall as the letters and
/// stands on the same baseline. Checked against the laid-out text, so it holds for
/// whatever font the app ships — the font itself is not loaded under test.
void main() {
  const name = 'mobo barcode';

  // The text engine rounds a line's metrics, so the foot of the icon and the
  // baseline can differ by a fraction of a pixel; half a pixel is not visible.
  const halfPixel = 0.5;

  /// [width] is how much room the screen gives the header; null is a wide one.
  Future<void> pump(
    WidgetTester tester, {
    double textScale = 1,
    double fontSize = 28,
    double? width,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: MoboLogoHeader(fontSize: fontSize),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// What is drawn of the icon: the artwork cropped to the drawing.
  Rect icon(WidgetTester tester) => tester.getRect(
    find.descendant(
      of: find.byType(MoboLogoHeader),
      matching: find.byType(ClipRect),
    ),
  );

  RenderParagraph paragraph(WidgetTester tester) =>
      tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(MoboLogoHeader),
          matching: find.byType(RichText),
        ),
      );

  /// Where the letters stand, on the screen.
  double baseline(WidgetTester tester) {
    final p = paragraph(tester);
    // A render box answers for its baseline to its parent while laying out; asked
    // directly, as a test has to, this is the same answer.
    // ignore: invalid_use_of_protected_member
    final distance = p.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    // Through the paragraph's own transform, which shrinks it on a narrow screen.
    return p.localToGlobal(Offset(0, distance)).dy;
  }

  /// The box of the letters themselves, on the screen — the icon is the first
  /// character of the paragraph, so the name starts after it.
  Rect letters(WidgetTester tester) {
    final p = paragraph(tester);
    final boxes = p.getBoxesForSelection(
      const TextSelection(baseOffset: 1, extentOffset: 1 + name.length),
    );
    final box = boxes.first;
    return Rect.fromPoints(
      p.localToGlobal(Offset(box.left, box.top)),
      p.localToGlobal(Offset(boxes.last.right, boxes.last.bottom)),
    );
  }

  testWidgets('the icon is as tall as the letters', (tester) async {
    await pump(tester);

    final rect = icon(tester);
    expect(rect.height, closeTo(28 * MoboLogoHeader.letterHeight, 0.01));
    expect(
      rect.width,
      closeTo(rect.height, 0.01),
      reason: 'the drawing is square',
    );
  });

  testWidgets('and stands on the baseline the letters are set on', (
    tester,
  ) async {
    await pump(tester);

    expect(icon(tester).bottom, closeTo(baseline(tester), halfPixel));
  });

  testWidgets('the icon is shown whole, with no transparent margin around it', (
    tester,
  ) async {
    await pump(tester);

    // The visible box is the drawing: the artwork is drawn larger and cropped to it.
    final image = tester.getRect(find.byType(Image));
    expect(
      image.width,
      closeTo(icon(tester).width / MoboLogoHeader.artworkFill, 0.01),
    );
    expect(image.center.dx, closeTo(icon(tester).center.dx, 0.01));
    expect(image.center.dy, closeTo(icon(tester).center.dy, 0.01));
  });

  testWidgets('it keeps to the name at another font size', (tester) async {
    await pump(tester, fontSize: 40);

    expect(
      icon(tester).height,
      closeTo(40 * MoboLogoHeader.letterHeight, 0.01),
    );
    expect(icon(tester).bottom, closeTo(baseline(tester), halfPixel));
  });

  testWidgets('and when the user enlarges the text', (tester) async {
    await pump(tester, textScale: 1.5);

    expect(
      icon(tester).height,
      closeTo(28 * 1.5 * MoboLogoHeader.letterHeight, 0.01),
    );
    expect(icon(tester).bottom, closeTo(baseline(tester), halfPixel));
  });

  testWidgets('the icon is on the left of the name, on the same line', (
    tester,
  ) async {
    await pump(tester);

    final text = letters(tester);
    expect(icon(tester).right, lessThan(text.left));
    // One line: the icon lies within the vertical span the letters occupy, give or
    // take the few pixels a tall letter rises above the font's own ascent.
    expect(icon(tester).bottom, lessThanOrEqualTo(text.bottom));
    expect(icon(tester).top, greaterThan(text.top - 28 * 0.25));
  });

  testWidgets('the header is centred, as the two copies of it used to be', (
    tester,
  ) async {
    await pump(tester);

    final screen = tester.getRect(find.byType(Scaffold));
    final header = Rect.fromLTRB(
      icon(tester).left,
      0,
      letters(tester).right,
      0,
    );
    expect(header.center.dx, closeTo(screen.center.dx, 1));
  });

  group('on every screen size and text size', () {
    // Phones from the smallest in use to a tablet, with the text from reduced to the
    // largest the system offers. At the narrow ones the header does not fit at its
    // own size, which is where a row of the two ran off the edge.
    const widths = [240.0, 280.0, 320.0, 360.0, 412.0, 600.0, 1024.0];
    const scales = [0.8, 1.0, 1.3, 1.5, 2.0];

    for (final width in widths) {
      for (final scale in scales) {
        testWidgets('${width.toInt()}px wide, text x$scale', (tester) async {
          await pump(tester, width: width, textScale: scale);

          // Nothing overflowed (a layout overflow fails the test) and it all shows.
          expect(tester.takeException(), isNull);
          final shown = Rect.fromLTRB(
            icon(tester).left,
            0,
            letters(tester).right,
            0,
          );
          expect(
            shown.left,
            greaterThanOrEqualTo(MoboLogoHeader.sideMargin - halfPixel),
          );
          expect(
            shown.right,
            lessThanOrEqualTo(width - MoboLogoHeader.sideMargin + halfPixel),
          );

          // Matched, whatever the size: stands on the baseline, and is the same
          // share of the letters' height as at the default size.
          expect(icon(tester).bottom, closeTo(baseline(tester), halfPixel));
          expect(
            icon(tester).height / letters(tester).height,
            closeTo(MoboLogoHeader.letterHeight, 0.01),
          );
        });
      }
    }

    testWidgets('a wide screen leaves it at its own size', (tester) async {
      await pump(tester, width: 1024, textScale: 1);

      expect(
        icon(tester).height,
        closeTo(28 * MoboLogoHeader.letterHeight, 0.01),
      );
    });

    testWidgets('a narrow one shrinks it, never beyond the room it has', (
      tester,
    ) async {
      await pump(tester, width: 240, textScale: 2);

      expect(
        icon(tester).height,
        lessThan(28 * 2 * MoboLogoHeader.letterHeight),
      );
      expect(
        letters(tester).right,
        lessThanOrEqualTo(240 - MoboLogoHeader.sideMargin + halfPixel),
      );
    });

    testWidgets('in a row that gives it no width limit', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Row(children: [MoboLogoHeader()])),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(icon(tester).bottom, closeTo(baseline(tester), halfPixel));
    });
  });

  group('every screen that shows it', () {
    // The login, server-setup and app-lock screens all show the app's name with
    // its icon. They each drew their own copy, which is how one got fixed and the
    // others did not; this keeps them on the one widget.
    String source(String path) => File(path).readAsStringSync();

    test('the login layout (server setup and credentials) uses it', () {
      expect(
        source('lib/features/login/pages/login_layout.dart'),
        contains('MoboLogoHeader()'),
      );
    });

    test('the app lock screen uses it', () {
      expect(
        source('lib/features/login/pages/app_lock_screen.dart'),
        contains('MoboLogoHeader()'),
      );
    });

    test('and nothing else draws the icon or the name beside it', () {
      final offenders = [
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File &&
              file.path.endsWith('.dart') &&
              !file.path.endsWith('mobo_logo_header.dart') &&
              (file.readAsStringSync().contains('barcode-app-removebg') ||
                  file.readAsStringSync().contains("'mobo barcode'") &&
                      !file.path.endsWith('main.dart')))
            file.path,
      ];

      expect(
        offenders,
        isEmpty,
        reason: 'use MoboLogoHeader instead of drawing it',
      );
    });
  });
}
