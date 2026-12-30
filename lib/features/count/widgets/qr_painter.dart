import 'package:flutter/material.dart';

/// A [CustomPainter] that renders a QR-scanner viewfinder with rounded corner
/// brackets, a red scan line, and a semi-transparent dark overlay outside [scanRect].
class QrPainter extends CustomPainter {
  /// Normalised vertical position of the animated scan line (0.0 – 1.0).
  final double scanLinePosition;

  /// The rectangular region that remains unobscured for scanning.
  final Rect scanRect;

  QrPainter({
    required this.scanLinePosition,
    required this.scanRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double radius = 10.0;
    final double cornerSize = 30.0;
    final double strokeWidth = 3.0;
    final Color cornerColor = const Color(0xFFB71C1C);

    final Paint backgroundPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.5);

    final Path backgroundPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final Path holePath = Path()
      ..addRRect(RRect.fromRectAndRadius(scanRect, Radius.circular(radius)));

    final Path finalPath = Path.combine(
      PathOperation.difference,
      backgroundPath,
      holePath,
    );
    canvas.drawPath(finalPath, backgroundPaint);

    final Paint cornerPaint = Paint()
      ..color = cornerColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(
      Path()
        ..moveTo(scanRect.left, scanRect.top + cornerSize)
        ..lineTo(scanRect.left, scanRect.top + radius)
        ..arcToPoint(
          Offset(scanRect.left + radius, scanRect.top),
          radius: Radius.circular(radius),
        )
        ..lineTo(scanRect.left + cornerSize, scanRect.top),
      cornerPaint,
    );

    canvas.drawPath(
      Path()
        ..moveTo(scanRect.right - cornerSize, scanRect.top)
        ..lineTo(scanRect.right - radius, scanRect.top)
        ..arcToPoint(
          Offset(scanRect.right, scanRect.top + radius),
          radius: Radius.circular(radius),
        )
        ..lineTo(scanRect.right, scanRect.top + cornerSize),
      cornerPaint,
    );

    canvas.drawPath(
      Path()
        ..moveTo(scanRect.left, scanRect.bottom - cornerSize)
        ..lineTo(scanRect.left, scanRect.bottom - radius)
        ..arcToPoint(
          Offset(scanRect.left + radius, scanRect.bottom),
          radius: Radius.circular(radius),
          clockwise: false,
        )
        ..lineTo(scanRect.left + cornerSize, scanRect.bottom),
      cornerPaint,
    );

    canvas.drawPath(
      Path()
        ..moveTo(scanRect.right - cornerSize, scanRect.bottom)
        ..lineTo(scanRect.right - radius, scanRect.bottom)
        ..arcToPoint(
          Offset(scanRect.right, scanRect.bottom - radius),
          radius: Radius.circular(radius),
          clockwise: false,
        )
        ..lineTo(scanRect.right, scanRect.bottom - cornerSize),
      cornerPaint,
    );

    final double lineY = scanRect.top + (scanRect.height * scanLinePosition);
    final Paint linePaint = Paint()
      ..color = cornerColor
      ..strokeWidth = 2.0;

    canvas.drawLine(
      Offset(scanRect.left + 10, lineY),
      Offset(scanRect.right - 10, lineY),
      linePaint,
    );

    final Paint gradientPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [cornerColor.withValues(alpha: 0.5), cornerColor.withValues(alpha: 0.0)],
      ).createShader(Rect.fromLTWH(scanRect.left, lineY, scanRect.width, 40));

    canvas.drawRect(
      Rect.fromLTWH(scanRect.left + 10, lineY, scanRect.width - 20, 40),
      gradientPaint,
    );
  }

  @override
  bool shouldRepaint(covariant QrPainter oldDelegate) {
    return oldDelegate.scanLinePosition != scanLinePosition ||
        oldDelegate.scanRect != scanRect;
  }
}