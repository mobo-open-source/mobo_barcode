import 'package:flutter/material.dart';

/// The app's mark beside its name, drawn as one line: the barcode icon is as tall
/// as the letters and stands on the same baseline.
///
/// Two things kept them apart when the icon was a plain 80px image next to the
/// text:
///
/// * The artwork is 500px square with the drawing in the middle half
///   (`124..376`) and the rest transparent, so an 80px image showed a 40px icon
///   beside letters about 20px tall, and no size could make the two match
///   without also changing the margin around it. The padding is cropped away
///   here, so the icon's box is the drawing.
/// * Centring that box on the text centres it on the line's box, not on the
///   letters: the app font's line box is shorter than its tallest letters, so the
///   two centres are several pixels apart. The icon is set inside the text
///   instead, as a character that stands on the baseline — the one line the
///   letters themselves are set on. A `Row` cannot do this: an image has no
///   baseline, and a row top-aligns a child that has none.
class MoboLogoHeader extends StatelessWidget {
  const MoboLogoHeader({super.key, this.fontSize = 28});

  /// The size of the name; the icon follows it, and so does the user's text size
  /// (the text scales an inline widget by the same ratio as the letters).
  final double fontSize;

  /// How far the tallest letters of the name (`b`, `d`) rise above the baseline,
  /// in ems, in the app font (`Manrope-Bold.ttf`: 720 of 1000). "mobo barcode" has no descender, so this is the height of the name.
  @visibleForTesting
  static const letterHeight = 0.72;

  /// The share of the artwork's side the drawing fills: `124..376` of 500.
  @visibleForTesting
  static const artworkFill = 0.504;

  /// The room kept free on each side of the header.
  @visibleForTesting
  static const sideMargin = 16.0;

  static const _artwork = 'assets/images/barcode-app-removebg.png';

  @override
  Widget build(BuildContext context) {
    final icon = fontSize * letterHeight;

    return Center(
      // On a narrow screen, or with the text enlarged, the whole line shrinks as
      // one — icon and name together, so they stay matched — instead of running
      // off the edge, as the row it replaces did. The margin keeps it off the
      // edges when it has shrunk to the full width; at its own size (about 260px)
      // a phone's width leaves more than that anyway.
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: sideMargin),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              style: TextStyle(
                fontFamily: 'Manrope',
                fontWeight: FontWeight.w700,
                color: Colors.white,
                fontSize: fontSize,
              ),
              children: [
                WidgetSpan(
                  // The icon's bottom edge is on the baseline, as the foot of a letter.
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: Padding(
                    padding: EdgeInsets.only(right: fontSize * 0.5),
                    child: ClipRect(
                      child: Align(
                        widthFactor: artworkFill,
                        heightFactor: artworkFill,
                        child: Image.asset(
                          _artwork,
                          width: icon / artworkFill,
                          height: icon / artworkFill,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                  ),
                ),
                const TextSpan(text: 'mobo barcode'),
              ],
            ),
            textAlign: TextAlign.center,
            softWrap: false,
          ),
        ),
      ),
    );
  }
}
