import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/theme/app_surfaces.dart';
import '../loaders/list_shimmer.dart';
import 'app_input.dart';

/// A field that searches as it is typed and offers what it finds — the product,
/// lot, location, package and owner fields of the line form and the Scrap form.
/// One look for all of them: the app's text field (see [AppInput]) with its icon on
/// the left and a button to clear it, and under it a list of results in a card.
///
/// The list is **part of the form**, not a layer floating over it: it opens in the
/// space under the field, pushing what is below it down, and the form scrolls to
/// keep both in sight. That makes it behave in a sheet with the keyboard up — where
/// a floating list has to guess how much room there is while the keyboard is still
/// moving — as it does anywhere else:
///
/// * **It is always in view.** When the field is focused it brings itself up the
///   screen — again once the keyboard has risen, and once the results are in — so
///   the field and the start of its list are above the keyboard.
/// * **It scrolls on its own.** The list is a few rows tall and scrolls inside
///   itself; dragging it never counts as dragging the form around it, so the
///   keyboard and the list stay while it is scrolled.
/// * **It shows what is chosen.** Tapping a field that already has a choice lists
///   the options — not just what matches the chosen text — with the choice first
///   and marked, and the text selected so typing replaces it.
/// * **Rows shimmer where the results will be**, instead of a lone spinner.
class AppSearchField<T> extends StatefulWidget {
  final TextEditingController controller;

  /// The field's icon.
  final List<List<dynamic>> icon;

  /// What the empty field says.
  final String hint;

  /// Finds what matches [query]; called with an empty query when the field is
  /// opened, to list the first few.
  final Future<List<T>> Function(String query) search;

  /// The line a result is shown as.
  final String Function(T item) title;

  /// Called with the chosen result.
  final ValueChanged<T> onSelected;

  /// Called when the text is edited or cleared, so what was chosen no longer
  /// stands. Null for a field with no choice to forget.
  final VoidCallback? onCleared;

  /// What is chosen now, if one thing is: listed first and marked when the field
  /// is opened.
  final T? selected;

  /// Whether a result is chosen — for a field that takes several, where the
  /// chosen ones are marked among the rest. Defaults to comparing with [selected].
  final bool Function(T item)? isSelected;

  /// What the list says when nothing matches.
  final String emptyText;

  /// A second line under [emptyText] — what to do about it. Defaults to naming
  /// what was typed.
  final String? emptyHint;

  /// Whether a result is the "Create …" offer for what was typed, shown as an
  /// action rather than as a record.
  final bool Function(T item)? isCreate;

  /// Whether the field takes input; false greys it.
  final bool enabled;

  /// What the keys of the field's parts start with: `<prefix>-clear` for its
  /// clear button, `<prefix>-list` for its list and `<prefix>-chosen` for the
  /// marked row of it.
  final String keyPrefix;

  const AppSearchField({
    super.key,
    required this.controller,
    required this.icon,
    required this.hint,
    required this.search,
    required this.title,
    required this.onSelected,
    this.onCleared,
    this.selected,
    this.isSelected,
    this.emptyText = 'Nothing found',
    this.emptyHint,
    this.isCreate,
    this.enabled = true,
    this.keyPrefix = 'field',
  });

  @override
  State<AppSearchField<T>> createState() => _AppSearchFieldState<T>();
}

class _AppSearchFieldState<T> extends State<AppSearchField<T>>
    with WidgetsBindingObserver {
  final FocusNode _focus = FocusNode();

  Timer? _reveal;
  Timer? _debounce;

  /// Set when the field has just been focused: the tap that did it is about to put
  /// the caret where the finger was, and what the operator expects is the whole
  /// choice selected, to type over.
  bool _selectOnTap = false;

  /// Whether the list is open: while the field has the focus.
  bool _open = false;

  /// Whether a search is out.
  bool _loading = false;

  List<T> _results = const [];

  /// Which search the answer is for: an answer to an older one is dropped.
  int _request = 0;

  /// Set when the field has just been focused, until its list has been brought into
  /// view — once, so the form does not move under a thumb that is typing.
  bool _revealList = false;

  /// How tall the list may be at most: a handful of rows.
  static const double _listHeight = 240;

  /// How far the list is raised off the form.
  static const double elevation = 6;

  /// The least it is worth making it: two rows and a bit.
  static const double _minListHeight = 112;

  /// The field's own height and the gap under it, which the list shares the
  /// form's visible part with.
  static const double _fieldHeight = 48 + 8;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _reveal?.cancel();
    _debounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!_focus.hasFocus) {
      _selectOnTap = false;
      _debounce?.cancel();
      _request++;
      if (_open) setState(() => _open = false);
      return;
    }
    // What is there is the choice: selected, so typing replaces it.
    _selectAll();
    _selectOnTap = true;
    _revealList = true;
    setState(() => _open = true);
    _run(widget.controller.text);
    _bringIntoView();
  }

  void _selectAll() {
    widget.controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.controller.text.length,
    );
  }

  /// The keyboard rising (or the screen otherwise changing size) moves what is
  /// under the field: bring it up again, now that it is known how much room is
  /// left.
  @override
  void didChangeMetrics() {
    if (!_focus.hasFocus) return;
    // The room the list may take changes with the keyboard.
    if (mounted) setState(() {});
    _bringIntoView();
  }

  /// The height the list was last given.
  double _givenHeight = _listHeight;

  /// How tall the list can be now: what the form shows above the keyboard, less the
  /// field above it, so the field and the whole list are in view together.
  double _maxListHeight(BuildContext context) {
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null || !position.hasViewportDimension) return _listHeight;
    final room = position.viewportDimension - _fieldHeight - 8;
    return room.clamp(_minListHeight, _listHeight);
  }

  /// The form's visible part is only known once it has been laid out, which is
  /// after this field is built: so after the frame, if the room is not what the
  /// list was given, give it again.
  void _checkRoom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_open) return;
      if ((_maxListHeight(context) - _givenHeight).abs() > 0.5) {
        setState(() {});
      }
    });
  }

  /// Scrolls the form so the field is at the top of what is left above the
  /// keyboard, with its list under it. Waits a moment — the keyboard animates in
  /// and the list grows in, and it is the final size that matters.
  void _bringIntoView() {
    _reveal?.cancel();
    _reveal = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || !_focus.hasFocus) return;
      final box = context.findRenderObject();
      if (box == null) return;
      Scrollable.maybeOf(context)?.position.ensureVisible(
        box,
        alignment: 0.04,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  bool _chosen(T item) {
    final test = widget.isSelected;
    if (test != null) return test(item);
    final selected = widget.selected;
    return selected != null && widget.title(selected) == widget.title(item);
  }

  /// The options for what is typed. While the text is still the chosen item's own
  /// — the field was just opened — it is not a search: it lists the options as if
  /// the field were empty, with the chosen one first.
  Future<List<T>> _suggestions(String pattern) async {
    final selected = widget.selected;
    final showingSelection =
        selected != null && pattern.trim() == widget.title(selected);
    try {
      final results = List<T>.of(
        await widget.search(showingSelection ? '' : pattern),
      );
      if (showingSelection) {
        final index = results.indexWhere(_chosen);
        results.insert(0, index >= 0 ? results.removeAt(index) : selected);
      }
      return results;
    } catch (_) {
      return [];
    }
  }

  /// Searches for [pattern] and shows what comes back.
  Future<void> _run(String pattern) async {
    final request = ++_request;
    setState(() => _loading = true);
    final results = await _suggestions(pattern);
    if (!mounted || request != _request) return;
    setState(() {
      _results = results;
      _loading = false;
    });
    if (_revealList && _focus.hasFocus) {
      // The list has its size now: bring it, and the field above it, into view.
      _revealList = false;
      _bringIntoView();
    }
  }

  void _typed() {
    widget.onCleared?.call();
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 250),
      () => _run(widget.controller.text),
    );
  }

  void _select(T item) {
    widget.controller.text = widget.title(item);
    _focus.unfocus();
    widget.onSelected(item);
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: widget.controller,
          builder: (context, value, _) => AppInputBox(
            icon: widget.icon,
            muted: !widget.enabled,
            trailing: value.text.isNotEmpty && widget.enabled
                ? InkResponse(
                    key: Key('${widget.keyPrefix}-clear'),
                    radius: 18,
                    onTap: () {
                      widget.controller.clear();
                      widget.onCleared?.call();
                      if (_focus.hasFocus) _run('');
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedCancel01,
                        size: 16,
                        color: surfaces.textSecondary,
                      ),
                    ),
                  )
                : HugeIcon(
                    icon: HugeIcons.strokeRoundedArrowDown01,
                    size: 16,
                    color: surfaces.textSecondary,
                  ),
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              enabled: widget.enabled,
              textInputAction: TextInputAction.done,
              // A tap anywhere else puts the list and the keyboard away — on a phone
              // a text field does not do that by itself, and a list left open covers
              // the form. (Taps on the list are inside the field's tap region.)
              onTapOutside: (_) => _focus.unfocus(),
              onTap: () {
                if (!_selectOnTap) return;
                _selectOnTap = false;
                _selectAll();
              },
              onChanged: (_) => _typed(),
              style: AppInput.textStyle(context),
              cursorColor: AppInput.iconColor(context),
              decoration: AppInput.bare(context, hint: widget.hint),
            ),
          ),
        ),
        // The list fades in under the field and is gone at once when it closes, so the
        // form below it is never held open by a list on its way out.
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          reverseDuration: Duration.zero,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: _open
              ? KeyedSubtree(key: const ValueKey('open'), child: _list(context))
              : const SizedBox(key: ValueKey('closed'), width: double.infinity),
        ),
      ],
    );
  }

  Widget _list(BuildContext context) {
    final surfaces = context.surfaces;
    final primary = Theme.of(context).primaryColor;
    final maxHeight = _maxListHeight(context);
    _givenHeight = maxHeight;
    _checkRoom();
    final Widget content;
    if (_loading && _results.isEmpty) {
      // Rows shimmer where the results will be, instead of a lone spinner.
      content = ListShimmer.buildSuggestionShimmer(context, rows: 3);
    } else if (_results.isEmpty) {
      final typed = widget.controller.text.trim();
      content = Padding(
        key: Key('${widget.keyPrefix}-empty'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: surfaces.cardMuted,
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedSearchRemove,
                size: 16,
                color: surfaces.iconMuted,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.emptyText,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: surfaces.textPrimary,
                    ),
                  ),
                  if (widget.emptyHint != null || typed.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      widget.emptyHint ?? 'Nothing matches "$typed"',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: surfaces.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      content = ListView.builder(
        key: Key('${widget.keyPrefix}-list'),
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: _results.length,
        itemBuilder: (context, index) {
          final item = _results[index];
          if (widget.isCreate?.call(item) ?? false) {
            return _createRow(context, item, divided: index > 0);
          }
          final chosen = _chosen(item);
          return InkWell(
            onTap: () => _select(item),
            child: Container(
              key: chosen ? Key('${widget.keyPrefix}-chosen') : null,
              color: chosen ? primary.withValues(alpha: 0.08) : null,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title(item),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: chosen ? FontWeight.w700 : FontWeight.w600,
                        color: chosen ? primary : surfaces.textPrimary,
                      ),
                    ),
                  ),
                  if (chosen) ...[
                    const SizedBox(width: 12),
                    Icon(Icons.check_circle, size: 20, color: primary),
                  ],
                ],
              ),
            ),
          );
        },
      );
    }

    // Full width of the field whatever it holds: in the switcher's Stack the
    // constraints are loose, and a short "nothing found" card shrank to its text.
    return Container(
      width: double.infinity,
      // Room above for the gap under the field, and below for the shadow to fall.
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      // The list belongs to the field: a finger on it is not a tap outside it.
      child: TextFieldTapRegion(
        // White, like the sheet it is on, and raised off it by elevation: no fill of
        // another colour, no outline, no lines between its rows.
        child: Material(
          type: MaterialType.card,
          elevation: elevation,
          color: surfaces.dialog,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.black,
          borderRadius: BorderRadius.circular(AppInput.radius),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            // The list scrolls on its own. Its scroll notifications do not go up to
            // the form around it: a form that puts the keyboard away when it is
            // dragged would take dragging the list for dragging the form, and close
            // the list.
            child: NotificationListener<ScrollNotification>(
              onNotification: (_) => true,
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  /// The "Create …" offer: an action in the accent colour with a plus, set off
  /// from the records above it.
  Widget _createRow(BuildContext context, T item, {required bool divided}) {
    final surfaces = context.surfaces;
    final primary = Theme.of(context).primaryColor;
    return InkWell(
      key: Key('${widget.keyPrefix}-create'),
      onTap: () => _select(item),
      child: Container(
        decoration: BoxDecoration(
          border: divided
              ? Border(top: BorderSide(color: surfaces.border))
              : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: Icon(Icons.add, size: 18, color: primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.title(item),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
