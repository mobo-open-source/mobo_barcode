import 'package:flutter/material.dart';

import 'empty_state.dart';

/// What a list screen shows when it has nothing to list.
///
/// Two different situations, and they need different words and a different
/// way out:
///
/// * a filter or search is narrowing the list to nothing — the way out is to
///   clear it, and the list is not really empty;
/// * there is genuinely nothing there yet — the way out is to try again.
///
/// Telling someone "something went wrong" when their filter simply matched
/// nothing sends them looking for a fault that is not there.
///
/// Sized to the full viewport and wrapped in a scroll view, so pull-to-refresh
/// still works on an empty list and the content sits centered on screen
/// instead of pinned under the search bar.
class ListEmptyState extends StatelessWidget {
  const ListEmptyState({
    super.key,
    required this.entityPlural,
    required this.isFiltered,
    this.onClearFilters,
    this.onRetry,
  });

  /// Capitalised and plural: "Transfers", "Products", "Manufacturing Orders".
  final String entityPlural;

  /// True when a filter, group-by or search is in force.
  final bool isFiltered;

  final VoidCallback? onClearFilters;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final lower = entityPlural.toLowerCase();

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: EmptyState(
                lottieAsset: 'assets/lotties/empty ghost.json',
                title: 'No $entityPlural Found',
                subtitle: isFiltered
                    ? 'Try adjusting your filters or search query'
                    : 'There are no $lower to show right now',
                actionLabel: isFiltered ? 'Clear All Filters' : 'Retry',
                onAction: isFiltered ? onClearFilters : onRetry,
              ),
            ),
          ),
        );
      },
    );
  }
}
