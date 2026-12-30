import 'package:flutter/material.dart';

import 'list_shimmer.dart';

/// The shimmering cards a list shows at its head while something is on its way —
/// a scan being processed, a product being added, a refresh after either.
///
/// [count] cards shimmer under one sweep; zero shows nothing. The block grows and
/// shrinks in place, easing the rows below it down and back up, instead of the
/// list jumping when an operation starts or ends.
class PendingCards extends StatelessWidget {
  /// How many cards are pending; zero hides the block.
  final int count;

  const PendingCards({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return AnimatedSize(
      duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 180),
        child: count <= 0
            ? const SizedBox(key: ValueKey('none'), width: double.infinity)
            : KeyedSubtree(
                key: const ValueKey('pending'),
                child: ListShimmer.buildPendingCards(context, count: count),
              ),
      ),
    );
  }
}
