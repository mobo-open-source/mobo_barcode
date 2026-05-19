import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// A camera-preview card with an animated scan line that invokes [onDetect] when a barcode is captured.
class ScannerCard extends StatefulWidget {
  final void Function(BarcodeCapture)? onDetect;

  const ScannerCard({super.key, this.onDetect});

  @override
  State<ScannerCard> createState() => _ScannerCardState();
}

class _ScannerCardState extends State<ScannerCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  final MobileScannerController _scannerController = MobileScannerController();

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(seconds: 2),
      vsync: this,
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0, end: 1).animate(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    _scannerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: AspectRatio(
        aspectRatio: 1.2,
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: MobileScanner(
                controller: _scannerController,
                onDetect: widget.onDetect ?? (_) {},
                fit: BoxFit.cover,

              ),
            ),

            Positioned(
              top: 0,
              left: 0,
              child: _CornerBracket(angle: 0, color: primary),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: _CornerBracket(angle: 1.5708, color: primary),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              child: _CornerBracket(angle: -1.5708, color: primary),
            ),
            Positioned(
              bottom: 0,
              right: 0,
              child: _CornerBracket(angle: 3.14159, color: primary),
            ),

            AnimatedBuilder(
              animation: _animation,
              builder: (context, child) {
                return Positioned(
                  top:
                  20 +
                      (160 *
                          _animation
                              .value),
                  left: 20,
                  right: 20,
                  child: Column(
                    children: [
                      Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: primary,
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: [
                            BoxShadow(
                              color: primary.withOpacity(0.5),
                              blurRadius: 8,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                      ),
                      Container(
                        height: 40,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              primary.withOpacity(0.3),
                              primary.withOpacity(0.0),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _CornerBracket extends StatelessWidget {
  final double angle;
  final Color color;

  const _CornerBracket({required this.angle, required this.color});

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: color, width: 4),
            left: BorderSide(color: color, width: 4),
          ),
        ),
      ),
    );
  }
}
