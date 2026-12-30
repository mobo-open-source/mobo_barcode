import 'package:flutter/material.dart';

import '../../../core/theme/app_surfaces.dart';
import '../../design/mobo_tokens.dart';
import '../loaders/shimmer_skeleton.dart';

/// One section of a grouped list.
///
/// [count] and [total] come from the server's own aggregate, so a header
/// describes the whole group rather than the page that happens to be loaded.
class MoboListGroup<T> {
  const MoboListGroup({
    required this.key,
    required this.label,
    required this.count,
    this.total,
    this.records,
  });

  final String key;
  final String label;

  /// The group's full size, from the aggregate.
  final int count;

  /// Formatted total shown under the label.
  final String? total;

  /// Null until the section has been expanded and its records fetched.
  final List<T>? records;
}

/// A list split into collapsible sections, shown in place of the flat list
/// when a group-by is active.
class MoboGroupedList<T> extends StatelessWidget {
  const MoboGroupedList({
    super.key,
    required this.groups,
    required this.itemBuilder,
    required this.recordKey,
    this.onExpand,
    this.leadingBuilder,
    this.loadingKeys = const {},
    this.groupErrors = const {},
    this.emptyGroupMessage = 'Nothing to show in this group.',
    this.padding = const EdgeInsets.only(bottom: 20),
    this.showCountPill = true,
  });

  final List<MoboListGroup<T>> groups;
  final Widget Function(BuildContext context, T record) itemBuilder;

  /// Identity for a record within a group, used to key its card.
  final String Function(T record) recordKey;

  /// Fired the first time a section is expanded — fetch that group's records
  /// here rather than upfront, or opening the screen costs one request per
  /// group before anything appears.
  final void Function(MoboListGroup<T> group)? onExpand;

  /// An avatar or icon for a section header, as the schedule tab shows the
  /// product's picture. Omit it and the header starts at its label.
  final Widget? Function(BuildContext context, MoboListGroup<T> group)?
  leadingBuilder;

  /// Groups currently fetching.
  final Set<String> loadingKeys;

  /// Message per group whose fetch failed, keyed by [MoboListGroup.key].
  ///
  /// A failed section must say so and offer another go: silently showing
  /// "Nothing to show in this group" would report a network error as an empty
  /// group, which is the one reading the user cannot recover from.
  final Map<String, String> groupErrors;

  final String emptyGroupMessage;
  final EdgeInsets padding;

  /// False when the subtitle's own "N Item(s)" already says the count, so a
  /// pill repeating the same number next to the label would be redundant —
  /// the header then ends at its label, with only the leading icon and the
  /// tile's own expand arrow beside it.
  final bool showCountPill;

  @override
  Widget build(BuildContext context) {
    final colors = context.mobo;

    return ListView.separated(
      padding: padding,
      itemCount: groups.length,
      separatorBuilder: (_, _) => const SizedBox(height: MoboSpacing.listGap),
      itemBuilder: (context, index) {
        final group = groups[index];

        // Depth from a shadow rather than a border, and the card radius — the
        // same treatment the schedule tab's expandable tiles use, so every
        // collapsible section in the app reads as one component.
        //
        // The app-wide card colour, so a group card is the same as every other
        // card in dark mode rather than a lighter grey of its own.
        return Container(
          decoration: BoxDecoration(
            color: context.surfaces.card,
            borderRadius: BorderRadius.circular(MoboRadius.card),
            boxShadow: colors.isDark ? const [] : MoboShadows.card,
          ),
          clipBehavior: Clip.antiAlias,
          child: Theme(
            // The divider an open tile draws lands on top of the first card,
            // which already has its own edge.
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              // Expansion survives scrolling.
              key: PageStorageKey(group.key),
              // Both shapes, or the corners square off the moment it opens.
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(MoboRadius.card),
              ),
              collapsedShape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(MoboRadius.card),
              ),
              backgroundColor: Colors.transparent,
              collapsedBackgroundColor: Colors.transparent,
              // ExpansionTile recolours the arrow and title with the theme's
              // primary while open; pin both states to one colour so opening a
              // section doesn't change how its header looks.
              iconColor: colors.textSecondary,
              collapsedIconColor: colors.textSecondary,
              textColor: colors.textPrimary,
              collapsedTextColor: colors.textPrimary,
              tilePadding: const EdgeInsets.symmetric(horizontal: 14),
              childrenPadding: EdgeInsets.zero,
              onExpansionChanged: (expanded) {
                if (expanded) onExpand?.call(group);
              },
              leading: leadingBuilder?.call(context, group),
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      group.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MoboType.fieldValue(
                        colors.textPrimary,
                      ).copyWith(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (showCountPill) ...[
                    const SizedBox(width: 8),
                    _CountPill(count: group.count),
                  ],
                ],
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  // The aggregate where there is one, otherwise the plain
                  // count, worded as the schedule tab words it.
                  group.total ??
                      '${group.count} Item${group.count == 1 ? '' : 's'}',
                  style: MoboType.chip(colors.textSecondary),
                ),
              ),
              children: [
                // Separates the heading from the records once open.
                Divider(
                  height: 1,
                  thickness: 1,
                  color: context.surfaces.divider,
                ),
                // Room above the first card: the open section clips what is
                // painted outside it, so with no top padding the card's shadow
                // was cut off along its upper edge.
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                  child: _buildBody(context, group, colors),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    MoboListGroup<T> group,
    MoboColors colors,
  ) {
    if (loadingKeys.contains(group.key) && group.records == null) {
      // A shimmer of the section's own shape, rather than a spinner.
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: SkeletonBox(height: 120, width: double.infinity),
      );
    }

    final error = groupErrors[group.key];
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 18, color: colors.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(error, style: MoboType.body(colors.textSecondary)),
            ),
            if (onExpand != null)
              TextButton(
                onPressed: () => onExpand!(group),
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  'Retry',
                  style: MoboType.fieldValue(
                    colors.primary,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
      );
    }

    final records = group.records ?? const [];
    if (records.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        child: Text(
          emptyGroupMessage,
          style: MoboType.body(colors.textSecondary),
        ),
      );
    }

    return Column(
      children: [
        for (final record in records)
          // Cards carrying a fixed key of their own assert as duplicates once
          // they are siblings inside one expanded section.
          KeyedSubtree(
            key: ValueKey('${group.key}_${recordKey(record)}'),
            child: itemBuilder(context, record),
          ),
      ],
    );
  }
}

/// The number of records in a group.
class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.mobo;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: colors.isDark ? 0.28 : 0.12),
        borderRadius: BorderRadius.circular(MoboRadius.pill),
      ),
      child: Text(
        '$count',
        style: MoboType.meta(colors.isDark ? Colors.white : colors.primary),
      ),
    );
  }
}
