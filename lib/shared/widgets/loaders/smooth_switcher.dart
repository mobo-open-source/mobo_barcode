import 'package:flutter/material.dart';

/// Cross-fades between the stages of a screen — loading shimmer, error, content —
/// instead of swapping them in a single frame.
///
/// [stage] says which stage is showing; the fade runs when it changes, and
/// changes of [child] within one stage (a list updating) are not animated, so a
/// refresh does not flicker. Honours the system's "remove animations" setting.
class SmoothSwitcher extends StatelessWidget {
  /// Identifies the stage being shown — `'loading'`, `'content'`, and so on.
  final Object stage;

  /// What the current stage shows.
  final Widget child;

  /// How long the fade takes.
  final Duration duration;

  const SmoothSwitcher({
    super.key,
    required this.stage,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
  });

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return AnimatedSwitcher(
      duration: reduce ? Duration.zero : duration,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      // The outgoing stage stays underneath while the new one fades in, both
      // filling the same space, so nothing jumps.
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(stage), child: child),
    );
  }
}
