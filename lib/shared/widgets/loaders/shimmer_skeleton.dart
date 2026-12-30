import 'package:flutter/material.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// A widget that applies an animated shimmer gradient effect to its child.
class Shimmer extends StatefulWidget {
  final Widget child;
  final Duration duration;
  const Shimmer({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 1200),
  });

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final base = surfaces.shimmerBase;
    final highlight = surfaces.shimmerHighlight;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return ShaderMask(
          shaderCallback: (rect) {
            final gradient = LinearGradient(
              colors: [base, highlight, base],
              stops: const [0.3, 0.5, 0.7],
              begin: Alignment(-1 - 2, 0),
              end: Alignment(1 + 2, 0),
              transform: _SlidingGradientTransform(
                slidePercent: _controller.value,
              ),
            );
            return gradient.createShader(rect);
          },
          blendMode: BlendMode.srcATop,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// Moves the shimmer gradient across the placeholder.
class _SlidingGradientTransform extends GradientTransform {
  final double slidePercent;
  const _SlidingGradientTransform({required this.slidePercent});

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    return Matrix4.translationValues(
      bounds.width * (slidePercent * 2 - 1),
      0.0,
      0.0,
    );
  }
}

/// A rectangular shimmer placeholder with configurable dimensions and border radius.
class SkeletonBox extends StatelessWidget {
  final double height;
  final double width;
  final BorderRadiusGeometry borderRadius;
  const SkeletonBox({
    super.key,
    required this.height,
    required this.width,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
  });

  @override
  Widget build(BuildContext context) {
    final color = context.surfaces.shimmerBase;
    return ClipRRect(
      borderRadius: borderRadius,
      child: Shimmer(
        child: Container(height: height, width: width, color: color),
      ),
    );
  }
}

/// A single-line shimmer placeholder, typically used to mimic a text row.
class SkeletonLine extends StatelessWidget {
  final double width;
  final double height;
  const SkeletonLine({
    super.key,
    this.width = double.infinity,
    this.height = 14,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonBox(
      height: height,
      width: width,
      borderRadius: BorderRadius.circular(6),
    );
  }
}
