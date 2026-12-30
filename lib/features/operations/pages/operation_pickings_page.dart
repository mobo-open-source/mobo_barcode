
import '../../../shared/widgets/navigation/app_back_button.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import '../../../shared/design/mobo_tokens.dart';
import '../../../shared/widgets/loaders/smooth_switcher.dart';
import '../../../shared/widgets/errors/universal_error_widget.dart';
import '../../../shared/widgets/filters/active_filters_badge.dart';
import '../../../shared/widgets/filters/group_by_pill.dart';
import '../../../shared/widgets/list_empty_state.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/loaders/app_refresh_indicator.dart';
import '../../../shared/widgets/mobo/mobo_filter_sheet.dart';
import '../../../shared/widgets/mobo/mobo_grouped_list.dart';
import '../../../shared/widgets/pagination/pagination_controls.dart';
import '../../../shared/widgets/search/mobo_search_filter_bar.dart';
import '../../count/pages/count_inventory_page.dart';
import '../models/picking_model.dart';
import '../models/picking_type_model.dart';
import '../providers/operation_pickings_provider.dart';
import '../services/operations_search_catalog.dart';
import '../widgets/operation_picking_list_tile.dart';
import '../services/operations_service.dart';
import '../../../core/exceptions/readable_error.dart';

/// Displays the list of stock pickings for a given operation type with search, filter, and group-by support.
class OperationPickingsPage extends StatefulWidget {
  final PickingType pickingType;

  const OperationPickingsPage({super.key, required this.pickingType});

  @override
  State<OperationPickingsPage> createState() => _OperationPickingsPageState();
}

class _OperationPickingsPageState extends State<OperationPickingsPage> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<OperationPickingsProvider>().load(clearExisting: true);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _showFilterBottomSheet() {
    final provider = context.read<OperationPickingsProvider>();
    showMoboFilterSheet(
      context: context,
      filters: OperationsSearchCatalog.pickingFilters,
      groupBys: OperationsSearchCatalog.pickingGroupBys,
      selectedFilterIds: provider.selectedStates.toSet(),
      groupBy: provider.selectedGroupBy,
      sectionLabels: OperationsSearchCatalog.pickingSectionLabels,
      dateSectionLabel: 'Scheduled Date',
      dateFrom: provider.startDate,
      dateTo: provider.endDate,
      onClearAll: () => _clearAllFilters(provider),
      onApply: (result) {
        provider.setGroupBy(result.groupBy);
        provider
            .load(
              clearExisting: true,
              states: result.filterIds.toList(),
              startDate: result.dateFrom,
              endDate: result.dateTo,
              updateFilters: true,
            )
            .then((_) {
              if (result.groupBy != null) provider.fetchGroupSummary();
            });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<OperationPickingsProvider>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final showEmptyState = _isEmptyState(state);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,

      floatingActionButton: FloatingActionButton(
        heroTag: 'createPickingFab',
        onPressed: () async {
          var opened = false;
          try {
            showDialog(
              context: context,
              barrierDismissible: false,
              // Back would close this, and the pop below the page behind it.
              builder: (ctx) => const PopScope(
                canPop: false,
                child: Center(child: CircularProgressIndicator()),
              ),
            );
            final pickingData = await OperationsService().createPickingViaAction(
              pickingTypeId: widget.pickingType.id,
            );

            if (context.mounted) {
              Navigator.pop(context);
              opened = true;

              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => CountInventoryPage(
                    pickingId: pickingData['id'] as int,
                    pickingName: pickingData['name'] as String,
                  ),
                ),
              );

              if (!context.mounted) return;
              context.read<OperationPickingsProvider>().refresh();
            }
          } catch (e) {
            if (context.mounted) {
              // The spinner is gone once the transfer is open; another pop
              // would close this page instead.
              if (!opened) Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    readableOdooError(
                      e,
                      generic: "Couldn't create the transfer. Please try again.",
                    ),
                  ),
                ),
              );
            }
          }
        },
        backgroundColor: theme.primaryColor,
        tooltip: 'Create Transfer',
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedFileAdd,
          color: Colors.white,
        ),
      ),
      appBar: AppBar(
        leading: const AppBackButton(),
        title: Text(widget.pickingType.name,style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white : Colors.black87,
        )),
        titleSpacing: 0,
      ),
      body: Stack(
        children: [
          // Sized to the full body (screen minus the app bar) so the empty
          // state's illustration centers on the whole screen rather than
          // just the space left under the search bar.
          if (showEmptyState) Positioned.fill(child: _buildEmptyState(state)),
          Column(
            children: [
              
              MoboSearchFilterBar(
                title: 'transfers',
                controller: _searchController,
                leading: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildActiveFiltersBadge(state, theme),
                      if (state.selectedGroupBy != null) ...[
                        const SizedBox(width: 8),
                        _buildGroupByPill(state, theme),
                      ],
                    ],
                  ),
                ),
                onFilterPressed: _showFilterBottomSheet,
                onChanged: (val) => state.setQuery(val),
                onSubmitted: (val) => _search(state),
                // The pages belong to the flat list; a grouped list has none.
                trailing: (!state.isGrouped &&
                        state.items.isNotEmpty &&
                        !state.isLoading)
                    ? PaginationControls(
                        canGoToPreviousPage: state.canGoToPreviousPage,
                        canGoToNextPage: state.canGoToNextPage,
                        onPreviousPage: () => state.goToPreviousPage(),
                        onNextPage: () => state.goToNextPage(),
                        paginationText: state.getPaginationText(),
                        isDark: isDark,
                        theme: theme,
                      )
                    : null,
              ),
              SizedBox(height: 10,),

              if (!showEmptyState)
                Expanded(
                  // Fades between the loading shimmer, the error and the list
                  // rather than snapping from one to the next.
                  child: SmoothSwitcher(
                    stage: state.isLoading || !state.hasLoadedOnce
                        ? 'loading'
                        : (_loadFailed(state)
                              ? 'error'
                              : 'content'),
                    child: _buildBody(state, theme, isDark),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Whether the current state should show the full-screen empty state —
  /// a successful load with nothing to show, either flat or grouped.
  bool _isEmptyState(OperationPickingsProvider state) {
    if (state.isLoading || !state.hasLoadedOnce) return false;
    if (_loadFailed(state)) return false;
    return state.isGrouped ? state.groups.isEmpty : state.items.isEmpty;
  }

  /// Whether there is an error to show in place of the list: nothing could be
  /// loaded, neither rows nor groups.
  bool _loadFailed(OperationPickingsProvider state) =>
      state.error != null &&
      (state.isGrouped ? state.groups.isEmpty : state.items.isEmpty);

  Widget _buildEmptyState(OperationPickingsProvider state) {
    final filtered = state.isGrouped ? true : _isNarrowed(state);
    return ListEmptyState(
      entityPlural: 'Transfers',
      isFiltered: filtered,
      onClearFilters: () => _clearAllFilters(state),
      onRetry: state.isGrouped ? null : () => state.load(clearExisting: true, updateFilters: false),
    );
  }

  Widget _buildBody(
    OperationPickingsProvider state,
    ThemeData theme,
    bool isDark,
  ) {
    if (state.isLoading || !state.hasLoadedOnce) {
      return ListShimmer.buildListShimmer(
        context,
        itemCount: 8,
        type: ShimmerType.product,
      );
    }

    if (_loadFailed(state)) {
      // The raw error for a server-side failure is Odoo's whole Python
      // traceback; the widget shows a plain-language reason instead.
      return UniversalErrorWidget(
        error: state.error!,
        onRetry: () => _search(state),
      );
    }

    if (state.isGrouped) {
      return _buildGroupedView(state, isDark);
    }

    // A snapshot, not `state.items` read again per row: while the list reloads
    // the outgoing stage is still laid out (the keyboard closing is enough),
    // and the provider has already emptied its list under it.
    final items = state.items;

    return AppRefreshIndicator(
      onRefresh: () => state.refresh(),
      child: ListView.builder(
        controller: _scrollController,
        // Pullable even when the rows do not fill the screen.
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final picking = items[index];
          return OperationPickingListTile(
            picking: picking,
            isDark: isDark,
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => CountInventoryPage(
                    pickingId: picking.id,
                    pickingName: picking.name,
                  ),
                ),
              );

              // Whatever was done in there — validated or only started — is shown
              // as the operator comes back, in place.
              if (mounted) state.refresh();
            },
          );
        },
      ),
    );
  }

  /// The list split into collapsible sections, one per group.
  ///
  /// Headers carry the server's own count from `read_group`, and a section's
  /// records are fetched the first time it is opened.
  Widget _buildGroupedView(OperationPickingsProvider state, bool isDark) {
    return MoboGroupedList<Picking>(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      showCountPill: false,
      leadingBuilder: (context, group) => _groupLeadingIcon(context),
      groups: [
        for (final group in state.groups)
          MoboListGroup<Picking>(
            key: group.key,
            label: group.label,
            count: group.count,
            records: state.loadedGroups[group.key],
          ),
      ],
      loadingKeys: state.loadingGroupKeys,
      groupErrors: state.groupErrors,
      recordKey: (picking) => '${picking.id}',
      onExpand: (listGroup) => state.loadGroupTransfers(listGroup.key),
      itemBuilder: (context, picking) => OperationPickingListTile(
        picking: picking,
        isDark: isDark,
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => CountInventoryPage(
                pickingId: picking.id,
                pickingName: picking.name,
              ),
            ),
          );

          if (mounted) state.refresh();
        },
      ),
    );
  }

  /// The circular icon beside each group's header.
  Widget _groupLeadingIcon(BuildContext context) {
    final colors = context.mobo;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(color: colors.primaryTint, shape: BoxShape.circle),
      child: Center(
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedPackage,
          size: 20,
          color: colors.primary,
        ),
      ),
    );
  }

  Widget _buildGroupByPill(
    OperationPickingsProvider provider,
    ThemeData theme,
  ) {
    final label = _groupByLabel(provider.selectedGroupBy);
    return GroupByPill(label: label, theme: theme);
  }

  String _groupByLabel(String? key) {
    switch (key) {
      case 'state':
        return 'Status';
      case 'date':
        return 'Date';
      default:
        return 'None';
    }
  }

  Widget _buildActiveFiltersBadge(
    OperationPickingsProvider provider,
    ThemeData theme,
  ) {
    final hasGroupBy = provider.selectedGroupBy != null;
    return ActiveFiltersBadge(
      count: _activeFilterCount(provider),
      theme: theme,
      hasGroupBy: hasGroupBy,
    );
  }

  /// Filters picked in the filter sheet. The search text is deliberately not
  /// counted: typing in the search box is not an "active filter" and must not
  /// make the badge appear.
  int _activeFilterCount(OperationPickingsProvider provider) {
    int count = 0;
    if (provider.selectedStates.isNotEmpty) count++;
    if (provider.startDate != null) count++;
    if (provider.endDate != null) count++;
    return count;
  }

  /// Whether anything narrows the list — a sheet filter or a search term.
  bool _isNarrowed(OperationPickingsProvider provider) =>
      _activeFilterCount(provider) > 0 ||
      _searchController.text.trim().isNotEmpty;

  /// Runs the search the operator typed. Grouped, it is the group headers that
  /// have to be counted again — the flat list is not on screen, so reloading it
  /// would leave the sections showing the old term.
  Future<void> _search(OperationPickingsProvider state) => state.isGrouped
      ? state.fetchGroupSummary()
      : state.load(clearExisting: true, updateFilters: false);

  void _clearAllFilters(OperationPickingsProvider provider) {
    _searchController.clear();
    provider.clearFilters();
    provider.load(clearExisting: true, updateFilters: true);
  }
}
