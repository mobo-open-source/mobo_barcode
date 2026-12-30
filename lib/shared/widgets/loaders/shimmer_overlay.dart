import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

/// A sheen that sweeps over [child] while it is [active] — for a card that is
/// being saved and must stay on screen, where swapping it for a placeholder
/// would make it blink.
///
/// The card keeps its content and its size. A translucent veil in the shimmer
/// colours dims it, with a lighter band sweeping across that lets the content
/// show through — so it reads as "working" at a glance without hiding what is
/// there — and taps are held off until it is done. It fades in and out, and
/// stands still under the system's "remove animations" setting.
class ShimmerOverlay extends StatelessWidget {
  /// Whether the sheen is showing.
  final bool active;

  /// The card underneath.
  final Widget child;

  /// The card's corners, so the sheen does not spill past them.
  final BorderRadius borderRadius;

  /// The veil's colour, and the colour of the band that sweeps across it — the
  /// theme's shimmer base and highlight. (Not the card's own colour: that would
  /// be invisible on the card.)
  final Color baseColor;
  final Color highlightColor;

  const ShimmerOverlay({
    super.key,
    required this.active,
    required this.child,
    required this.baseColor,
    required this.highlightColor,
    this.borderRadius = BorderRadius.zero,
  });

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return Stack(
      children: [
        child,
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: reduce
                ? Duration.zero
                : const Duration(milliseconds: 160),
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, ?current],
            ),
            child: active
                ? ClipRRect(
                    key: const ValueKey('sheen'),
                    borderRadius: borderRadius,
                    child: Shimmer.fromColors(
                      baseColor: baseColor.withValues(alpha: 0.72),
                      highlightColor: highlightColor.withValues(alpha: 0.38),
                      enabled: !reduce,
                      // Whatever this paints takes the sweep's colour, so a plain
                      // block is all it needs to be.
                      child: Container(color: Colors.white),
                    ),
                  )
                : const SizedBox.shrink(key: ValueKey('clear')),
          ),
        ),
      ],
    );
  }
}
