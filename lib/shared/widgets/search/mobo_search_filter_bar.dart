import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// Search field plus filter button, matching the Mobo Help Desk list header.
///
/// A direct port of that app's `ListKanbanHeaderWidget`, so the two products
/// present the same bar: a 48pt card-coloured rounded field carrying the
/// offset shadow, an SVG search glyph, and a separate 48×48 filter button
/// beside it — rather than a filter icon tucked inside the field.
///
/// The row underneath carries the active-filter summary on the left and
/// whatever pagination controls the caller supplies on the right.
class MoboSearchFilterBar extends StatelessWidget {
  /// Completes the "Search by …" hint shown while the field is unfocused.
  final String title;

  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Opens the filter sheet. The button is rendered regardless so the bar
  /// keeps its shape; pass null only to disable it.
  final VoidCallback? onFilterPressed;

  /// Left of the summary row — the caller's own active-filters badge and any
  /// group-by pill. Supplied rather than built here so each screen keeps the
  /// badge it already uses (§18 of the style guide) instead of this widget
  /// imposing a second, competing chip style.
  final Widget? leading;

  /// Spinner in place of the field's trailing edge while a search runs.
  final bool isSearchLoading;

  /// Placed at the right of the summary row — the caller's own pagination
  /// controls, so this widget stays independent of how a page counts itself.
  final Widget? trailing;

  const MoboSearchFilterBar({
    super.key,
    required this.title,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onFilterPressed,
    this.leading,
    this.isSearchLoading = false,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: _SearchField(
                  controller: controller,
                  title: title,
                  isDark: isDark,
                  isSearchLoading: isSearchLoading,
                  onChanged: onChanged,
                  onSubmitted: onSubmitted,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF424242) : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: isDark
                      ? []
                      : [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            offset: const Offset(3, 11),
                            blurRadius: 8.5,
                            spreadRadius: -3,
                          ),
                        ],
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    splashColor: Colors.transparent,
                    highlightColor: Colors.transparent,
                    onTap: onFilterPressed,
                    child: Center(
                      child: Icon(
                        Icons.filter_alt_outlined,
                        size: 22,
                        color: isDark ? Colors.grey[400] : Colors.grey[600],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 16.0, right: 16.0),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: MediaQuery.of(context).size.width - 32,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    leading ?? const SizedBox.shrink(),
                    ?trailing,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The search field itself.
///
/// Owns a [FocusNode] so the hint ("Search by …") is hidden as soon as the
/// field is focused (tapped), and restored when focus is lost while empty.
class _SearchField extends StatefulWidget {
  final TextEditingController? controller;
  final String title;
  final bool isDark;
  final bool isSearchLoading;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  const _SearchField({
    required this.controller,
    required this.title,
    required this.isDark,
    required this.isSearchLoading,
    required this.onChanged,
    required this.onSubmitted,
  });

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  /// How long typing has to pause before the search runs by itself.
  static const _typingPause = Duration(milliseconds: 500);

  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;

  /// Only created when the caller passes no controller, so the clear button
  /// still has a text value to watch and empty.
  TextEditingController? _ownController;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted) setState(() {});
  }

  /// Searches once typing has paused, so the list follows the field without a
  /// request per keystroke. Enter still searches at once and cancels the wait.
  void _onTextChanged(String value) {
    widget.onChanged?.call(value);
    _debounce?.cancel();
    _debounce = Timer(_typingPause, () => widget.onSubmitted?.call(value));
  }

  void _onSubmitted(String value) {
    _debounce?.cancel();
    widget.onSubmitted?.call(value);
  }

  /// Empties the field and runs the now-empty search straight away, so the
  /// list is not left filtered by a term that is no longer on screen.
  void _clear() {
    final hadFocus = _focusNode.hasFocus;
    _debounce?.cancel();
    _controller.clear();
    widget.onChanged?.call('');
    widget.onSubmitted?.call('');
    // Tapping the icon must not drop the cursor: the next thing the user does
    // after clearing is usually type a new term.
    if (hadFocus) _focusNode.requestFocus();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _ownController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;

    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF424242) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: isDark
            ? []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  offset: const Offset(3, 11),
                  blurRadius: 8.5,
                  spreadRadius: -3,
                ),
              ],
      ),
      // Rebuilds with the text so the clear button appears on the first
      // character typed and goes away when the field is empty again.
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) => TextField(
          controller: _controller,
          focusNode: _focusNode,
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF101010),
            fontWeight: FontWeight.w400,
            fontSize: 14,
          ),
          onChanged: _onTextChanged,
          onSubmitted: _onSubmitted,
          decoration: InputDecoration(
            isCollapsed: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 14,
            ),
            // Hide the hint the moment the field is focused (tapped).
            hintText: _focusNode.hasFocus ? '' : 'Search by ${widget.title}',
            hintStyle: TextStyle(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.55)
                  : const Color(0xFF939BA6),
              fontWeight: FontWeight.w400,
              fontSize: 14,
            ),
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 14, right: 8),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedSearch01,
                size: 20,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.70)
                    : const Color(0xFF939BA6),
              ),
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 0,
              minHeight: 0,
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 40,
              minHeight: 40,
            ),
            suffixIcon: widget.isSearchLoading
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation(
                          isDark
                              ? Colors.white
                              : Theme.of(context).primaryColor,
                        ),
                      ),
                    ),
                  )
                : value.text.isEmpty
                ? null
                : IconButton(
                    onPressed: _clear,
                    tooltip: 'Clear search',
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      size: 18,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.70)
                          : const Color(0xFF939BA6),
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 40,
                    ),
                  ),
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
        ),
      ),
    );
  }
}
