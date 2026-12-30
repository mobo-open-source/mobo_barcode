import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../design/mobo_tokens.dart';
import '../../search/mobo_search_catalog.dart';
import '../pickers/mobo_date_picker.dart';

/// What the user chose in the sheet.
class MoboFilterResult {
  const MoboFilterResult({
    required this.filterIds,
    required this.groupBy,
    this.dateFrom,
    this.dateTo,
  });

  final Set<String> filterIds;
  final String? groupBy;
  final DateTime? dateFrom;
  final DateTime? dateTo;
}

/// A list screen's search panel: Odoo's own filters on one tab, its Group By
/// options on the other.
///
/// Both lists come from the connected server's own search view via a catalog,
/// so a 17 server offers "Can be Sold" and a 19 one offers "Sales" — whichever
/// that server actually understands.
///
/// Everything is held as a draft until Apply. Changing the grouping re-fetches
/// the whole list, so it must not happen while the user is still choosing.
Future<void> showMoboFilterSheet({
  required BuildContext context,
  required List<MoboSearchFilter> filters,
  required List<MoboGroupByOption> groupBys,
  required Set<String> selectedFilterIds,
  required String? groupBy,
  required ValueChanged<MoboFilterResult> onApply,
  required VoidCallback onClearAll,
  String title = 'Filter & Group By',

  /// Heading per separator group, keyed by [MoboSearchFilter.section]. A
  /// section with no entry renders its chips unheaded.
  Map<int, String> sectionLabels = const {},

  /// Null hides the date section entirely — a list with no date to filter on
  /// should not show two empty date buttons.
  String? dateSectionLabel,
  DateTime? dateFrom,
  DateTime? dateTo,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF1E1E1E)
        : Colors.grey[50],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetContext) => _MoboFilterSheet(
      filters: filters,
      groupBys: groupBys,
      selectedFilterIds: selectedFilterIds,
      groupBy: groupBy,
      onApply: onApply,
      onClearAll: onClearAll,
      title: title,
      sectionLabels: sectionLabels,
      dateSectionLabel: dateSectionLabel,
      dateFrom: dateFrom,
      dateTo: dateTo,
    ),
  );
}

/// The sheet where filters and grouping are chosen.
class _MoboFilterSheet extends StatefulWidget {
  const _MoboFilterSheet({
    required this.filters,
    required this.groupBys,
    required this.selectedFilterIds,
    required this.groupBy,
    required this.onApply,
    required this.onClearAll,
    required this.title,
    required this.sectionLabels,
    required this.dateSectionLabel,
    required this.dateFrom,
    required this.dateTo,
  });

  final List<MoboSearchFilter> filters;
  final List<MoboGroupByOption> groupBys;
  final Set<String> selectedFilterIds;
  final String? groupBy;
  final ValueChanged<MoboFilterResult> onApply;
  final VoidCallback onClearAll;
  final String title;
  final Map<int, String> sectionLabels;
  final String? dateSectionLabel;
  final DateTime? dateFrom;
  final DateTime? dateTo;

  @override
  State<_MoboFilterSheet> createState() => _MoboFilterSheetState();
}

class _MoboFilterSheetState extends State<_MoboFilterSheet>
    with SingleTickerProviderStateMixin {
  // Created in initState rather than lazily. With no Group By tab nothing in
  // build ever touches it, so a lazy one would first be created inside
  // dispose() — starting a ticker on an element that is already being torn
  // down, which asserts.
  late final TabController _tabController;

  late Set<String> _filterIds = {...widget.selectedFilterIds};
  late String? _groupBy = widget.groupBy;
  late DateTime? _dateFrom = widget.dateFrom;
  late DateTime? _dateTo = widget.dateTo;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  /// Only the selected tab is built, so the sheet can size itself to that
  /// tab's content. A `TabBarView` needs a bounded height, which is what forced
  /// the fixed 70% and left a dead gap above the buttons on the shorter tab.
  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  /// Whether the list can be grouped at all. A list with nothing to group by
  /// (Products) gets the Filter tab alone, without a tab bar that would lead
  /// to a single "None" option.
  bool get _canGroup => widget.groupBys.isNotEmpty;

  /// Ticked filters, in the catalog's own order rather than tap order — a
  /// row that reshuffles itself as you tap is hard to aim at.
  List<MoboSearchFilter> get _activeFilters =>
      widget.filters.where((f) => _filterIds.contains(f.id)).toList();

  void _toggle(String id) {
    setState(() {
      if (!_filterIds.remove(id)) _filterIds.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.mobo;
    final isDark = colors.isDark;
    // Same fixed 80% height as the Field Service sheet.
    final height = MediaQuery.sizeOf(context).height * 0.8;

    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHandle(isDark),
          _buildHeader(isDark),
          if (_canGroup) _buildTabBar(isDark),
          Expanded(
            child: !_canGroup || _tabController.index == 0
                ? _buildFilterTab(colors)
                : _buildGroupByTab(colors),
          ),
          _buildActions(),
        ],
      ),
    );
  }

  Widget _buildHandle(bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[700] : Colors.grey[300],
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.title,
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(
              Icons.close,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
            splashRadius: 20,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar(bool isDark) {
    final primary = context.mobo.primary;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.grey[100],
        borderRadius: BorderRadius.circular(12),
      ),
      child: TabBar(
        controller: _tabController,
        indicator: BoxDecoration(
          color: primary,
          borderRadius: BorderRadius.circular(10),
        ),
        indicatorPadding: const EdgeInsets.all(4),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        labelColor: Colors.white,
        unselectedLabelColor: isDark ? Colors.grey[500] : Colors.grey[600],
        labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        unselectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.w500,
          fontSize: 14,
        ),
        splashFactory: NoSplash.splashFactory,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        tabs: const [
          Tab(height: 48, text: 'Filter'),
          Tab(height: 48, text: 'Group By'),
        ],
        onTap: (_) => setState(() {}),
      ),
    );
  }

  Widget _buildFilterTab(MoboColors colors) {
    // Odoo's separators, kept because they are what decides whether two filters
    // widen the list or narrow it.
    final sections = <int, List<MoboSearchFilter>>{};
    for (final filter in widget.filters) {
      sections.putIfAbsent(filter.section, () => []).add(filter);
    }
    final sectionKeys = sections.keys.toList()..sort();

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.filters.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  'No filters for this list',
                  style: MoboType.body(colors.textSecondary),
                ),
              ),
            ),
          // What is on, before what could be — so the user can see and undo
          // their selection without hunting for the lit chips among the rest.
          if (_activeFilters.isNotEmpty) ...[
            Text(
              'Active Filters',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colors.primary,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final filter in _activeFilters)
                  _ActiveFilterChip(
                    label: filter.label,
                    onRemove: () => _toggle(filter.id),
                  ),
              ],
            ),
            const SizedBox(height: 4),
          ],
          for (final key in sectionKeys) ...[
            // A heading per separator group. Without one the tab reads as a
            // loose bag of pills breaking at arbitrary points, when each group
            // is actually a different question being asked of the record.
            if (widget.sectionLabels[key] != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 24, 0, 12),
                child: Text(
                  widget.sectionLabels[key]!,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.isDark ? Colors.grey[400] : Colors.grey[600],
                  ),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final filter in sections[key]!)
                  _FilterChip(
                    label: filter.label,
                    selected: _filterIds.contains(filter.id),
                    onTap: () => _toggle(filter.id),
                  ),
              ],
            ),
            // Sections are spaced, not ruled: a divider between every pair of
            // chip rows turned the tab into a stack of boxes.
          ],
          if (widget.dateSectionLabel != null) ...[
            const SizedBox(height: 24),
            Text(
              widget.dateSectionLabel!,
              style: MoboType.fieldValue(
                colors.textPrimary,
              ).copyWith(fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _DateButton(
                    label: 'Start Date',
                    value: _dateFrom,
                    onPicked: (value) => setState(() => _dateFrom = value),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _DateButton(
                    label: 'End Date',
                    value: _dateTo,
                    onPicked: (value) => setState(() => _dateTo = value),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGroupByTab(MoboColors colors) {
    final options = widget.groupBys;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Group by',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: colors.isDark ? Colors.white : Colors.grey[800],
            ),
          ),
          const SizedBox(height: 16),
          // One choice, so one radio list. These were cards with icons and
          // borders, which read as five separate things you could each turn
          // on — when picking one always turns the others off.
          _GroupOption(
            title: 'None',
            description: 'Show every record in one list',
            selected: _groupBy == null,
            onTap: () => setState(() => _groupBy = null),
          ),
          const SizedBox(height: 8),
          Divider(color: colors.isDark ? Colors.grey[800] : Colors.grey[200]),
          for (final option in options) ...[
            _GroupOption(
              title: option.label,
              description: option.description,
              selected: _groupBy == option.field,
              onTap: () => setState(() => _groupBy = option.field),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActions() {
    final isDark = context.mobo.isDark;
    final primary = context.mobo.primary;

    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.grey[50],
        border: Border(
          top: BorderSide(
            color: isDark ? Colors.grey[800]! : Colors.grey[200]!,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 52,
              child: OutlinedButton(
                onPressed: () {
                  setState(() {
                    _filterIds = {};
                    _groupBy = null;
                    _dateFrom = null;
                    _dateTo = null;
                  });
                  widget.onClearAll();
                  Navigator.pop(context);
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: primary,
                  side: BorderSide(color: primary, width: 1.5),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Clear All',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 16),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: SizedBox(
              height: 52,
              child: ElevatedButton(
                onPressed: () {
                  widget.onApply(
                    MoboFilterResult(
                      filterIds: {..._filterIds},
                      groupBy: _groupBy,
                      dateFrom: _dateFrom,
                      dateTo: _dateTo,
                    ),
                  );
                  Navigator.pop(context);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Apply',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A ticked filter in the Active Filters row, with its own remove target.
class _ActiveFilterChip extends StatelessWidget {
  const _ActiveFilterChip({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final primary = context.mobo.primary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: primary.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: primary,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: onRemove,
            child: Icon(Icons.close, size: 14, color: primary),
          ),
        ],
      ),
    );
  }
}

/// One of Odoo's filters, as a toggle — a Material [ChoiceChip] styled exactly
/// like the Field Service filter sheet.
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.mobo;
    final isDark = colors.isDark;
    final primary = colors.primary;

    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected
              ? Colors.white
              : (isDark ? Colors.grey[300] : Colors.black87),
        ),
      ),
      selected: selected,
      selectedColor: primary,
      backgroundColor: primary.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: selected
              ? primary
              : (isDark ? Colors.grey[800]! : Colors.grey[300]!),
        ),
      ),
      onSelected: (_) => onTap(),
      showCheckmark: false,
    );
  }
}

/// A group-by choice, as a [RadioListTile] like the Field Service sheet.
class _GroupOption extends StatelessWidget {
  const _GroupOption({
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.mobo;
    final isDark = colors.isDark;

    // ignore: deprecated_member_use
    return RadioListTile<bool>(
      title: Text(
        title,
        style: TextStyle(
          color: isDark ? Colors.white : Colors.black87,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        description,
        style: TextStyle(
          color: isDark ? Colors.grey[500] : Colors.grey[600],
          fontSize: 12,
        ),
      ),
      value: true,
      // ignore: deprecated_member_use
      groupValue: selected,
      // ignore: deprecated_member_use
      onChanged: (_) => onTap(),
      activeColor: colors.primary,
      contentPadding: EdgeInsets.zero,
    );
  }
}

/// A date-range end, shown as the picked date once there is one.
///
/// Once a date is picked a close icon appears at the field's right edge;
/// tapping it calls [onPicked] with null, which is how the sheet drops that
/// end of the range.
class _DateButton extends StatelessWidget {
  const _DateButton({
    required this.label,
    required this.value,
    required this.onPicked,
  });

  /// Width reserved on the right for the clear icon, so a long date never
  /// runs underneath it.
  static const double _clearSlot = 36;

  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onPicked;

  @override
  Widget build(BuildContext context) {
    final colors = context.mobo;
    final current = value;
    final hint = 'Select ${label.replaceAll(' Date', '').toLowerCase()} date';
    // Same tinted look as the filter chips above: a faint brand fill with a
    // light grey outline, turning brand-coloured once a date is picked.
    final border = BorderSide(
      color: current == null
          ? (colors.isDark ? Colors.grey[800]! : Colors.grey[300]!)
          : colors.primary,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: MoboType.hint(colors.textSecondary, size: 12)),
        const SizedBox(height: 6),
        Stack(
          // Passthrough keeps the field at the full width the Expanded gives
          // it; the default would shrink it to its content.
          fit: StackFit.passthrough,
          children: [
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () async {
                  final picked = await showMoboDatePicker(
                    context,
                    initialDate: current,
                    helpText: 'Select $label',
                  );
                  // Null means the picker was dismissed, which must leave the
                  // range be. Clearing is the close icon's job, not the
                  // picker's.
                  if (picked != null) onPicked(picked);
                },
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    12,
                    current == null ? 12 : _clearSlot,
                    12,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.fromBorderSide(border),
                  ),
                  child: Row(
                    children: [
                      HugeIcon(
                        icon: HugeIcons.strokeRoundedCalendar03,
                        size: 20,
                        color: colors.isDark
                            ? Colors.grey[400]!
                            : Colors.grey[600]!,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          current == null
                              ? hint
                              : '${current.day}-${current.month}-${current.year}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: current == null
                              ? MoboType.hint(colors.searchIcon, size: 14)
                              : MoboType.fieldValue(colors.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (current != null)
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    onPressed: () => onPicked(null),
                    tooltip: 'Clear $label',
                    icon: Icon(Icons.close, size: 16, color: colors.primary),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
