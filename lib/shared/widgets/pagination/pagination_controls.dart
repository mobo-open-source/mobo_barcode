import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// The "1-15/15" counter pill: 36px tall, fully rounded, bordered, no shadow.
/// Shared by [PaginationControls] and any view that shows a count without
/// paging, so the two never drift apart.
class PaginationCounterPill extends StatelessWidget {
  final String text;

  const PaginationCounterPill({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[800] : Colors.grey[100],
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: isDark ? Colors.white70 : Colors.black87,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Reusable pagination controls widget with prev/next buttons and page info
class PaginationControls extends StatelessWidget {
  final bool canGoToPreviousPage;
  final bool canGoToNextPage;
  final VoidCallback onPreviousPage;
  final VoidCallback onNextPage;
  final String paginationText;
  final bool isDark;
  final ThemeData theme;

  const PaginationControls({
    super.key,
    required this.canGoToPreviousPage,
    required this.canGoToNextPage,
    required this.onPreviousPage,
    required this.onNextPage,
    required this.paginationText,
    required this.isDark,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    // Black arrows vanish on the dark background, so they flip with the theme.
    final Color iconActive = isDark ? Colors.white : Colors.black;
    // An arrow with nowhere to go dims to grey[400] / grey[600].
    final Color iconInactive = isDark ? Colors.grey[600]! : Colors.grey[400]!;

    // Arrows only appear when there is more than one page; once they do, an
    // unusable one stays on screen, dimmed.
    final showArrows = canGoToPreviousPage || canGoToNextPage;

    // A 32x36 tap target with a circular ripple. With no `onTap` the InkWell
    // neither ripples nor reports itself as a button.
    Widget arrow(List<List<dynamic>> icon, bool enabled, VoidCallback onTap) {
      return InkWell(
        onTap: enabled ? onTap : null,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 32,
          height: 36,
          child: Center(
            child: HugeIcon(
              icon: icon,
              size: 20,
              color: enabled ? iconActive : iconInactive,
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PaginationCounterPill(text: paginationText),

        if (showArrows) ...[
          const SizedBox(width: 4),
          arrow(
            HugeIcons.strokeRoundedArrowLeft01,
            canGoToPreviousPage,
            onPreviousPage,
          ),
          arrow(
            HugeIcons.strokeRoundedArrowRight01,
            canGoToNextPage,
            onNextPage,
          ),
        ],
      ],
    );
  }
}
