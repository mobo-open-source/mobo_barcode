import '../../../shared/widgets/navigation/app_back_button.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import '../../../main.dart';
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
import '../../../shared/widgets/search/mobo_search_filter_bar.dart';
import '../../../shared/widgets/pagination/pagination_controls.dart';
import '../models/picking_model.dart';
import '../models/picking_type_model.dart';
import '../providers/operation_pickings_provider.dart';
import '../services/operations_search_catalog.dart';
import '../widgets/operation_picking_list_tile.dart';
import 'manufacture_detailed.dart';

/// Lists manufacturing pickings for a given operation type and allows navigation to individual manufacturing details.
class ManufacturingOperation extends StatefulWidget {
  final PickingType pickingType;
  const ManufacturingOperation({super.key,required this.pickingType});

  @override
  State<ManufacturingOperation> createState() => _ManufacturingOperationState();
}

class _ManufacturingOperationState extends State<ManufacturingOperation>  with RouteAware{
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    routeObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void didPopNext() {
    super.didPopNext();
    context.read<OperationPickingsProvider>().refreshManu();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<OperationPickingsProvider>().loadManufacturing(clearExisting: true);
    });
  }


  @override
  void dispose() {
    _scrollController.dispose();
    routeObserver.unsubscribe(this);
    _searchController.dispose();
    super.dispose();
  }

  void _showFilterBottomSheet() {
    final provider = context.read<OperationPickingsProvider>();
    showMoboFilterSheet(
      context: context,
      filters: OperationsSearchCatalog.manufacturingFilters,
      groupBys: OperationsSearchCatalog.manufacturingGroupBys,
      selectedFilterIds: {
        ...provider.selectedManufactureState,
        ...provider.selectedMo,
      },
      groupBy: provider.selectedGroupBy,
      sectionLabels: OperationsSearchCatalog.manufacturingSectionLabels,
      dateSectionLabel: 'Scheduled Date',
      dateFrom: provider.startDate,
      dateTo: provider.endDate,
      onClearAll: () => _clearAllFilters(provider),
      onApply: (result) {
        provider.setGroupBy(result.groupBy);
        provider
            .loadManufacturing(
              clearExisting: true,
              states: result.filterIds
                  .where(
                    OperationsSearchCatalog.manuStateLabels.containsKey,
                  )
                  .toList(),
              orderStates: result.filterIds
                  .where(
                    OperationsSearchCatalog.moReservationStateLabels
                        .containsKey,
                  )
                  .toList(),
              startDate: result.dateFrom,
              endDate: result.dateTo,
              updateFilters: true,
            )
            .then((_) {
              if (result.groupBy != null) provider.fetchGroupSummaryManu();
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
                        onPreviousPage: () => state.goToPreviousPageManu(),
                        onNextPage: () => state.goToNextPageManu(),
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
      appBar: AppBar(
        leading: const AppBackButton(),
        title: Text(widget.pickingType.name, style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white : Colors.black87,
        ),),
        titleSpacing: 0,
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'createPickingFab',
        onPressed: () async {
          // Nothing is created yet: the order is, once its product is chosen.
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => ManufactureScreen(
                pickingTypeId: widget.pickingType.id,
                pickingState: "",
                moId: null,
              ),
            ),
          );
          if (!context.mounted) return;
          context.read<OperationPickingsProvider>().refreshManu();
        },
        backgroundColor: theme.primaryColor,
        tooltip: 'Create Transfer',
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedFileAdd,
          color: Colors.white,
        ),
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
      entityPlural: 'Manufacturing Orders',
      isFiltered: filtered,
      onClearFilters: () => _clearAllFilters(state),
      onRetry: state.isGrouped
          ? null
          : () => state.loadManufacturing(clearExisting: true, updateFilters: false),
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
      onRefresh: () => state.refreshManu(),
      child: ListView.builder(
        controller: _scrollController,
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
                  builder: (context) => ManufactureScreen(
                    moId: picking.id,
                    moName: picking.name,
                    pickingTypeId: widget.pickingType.id,
                    pickingState: picking.state,
                  ),
                ),
              );

              if (mounted) state.refreshManu();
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
      onExpand: (listGroup) => state.loadGroupTransfersManu(listGroup.key),
      itemBuilder: (context, picking) => OperationPickingListTile(
        picking: picking,
        isDark: isDark,
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => ManufactureScreen(
                moId: picking.id,
                moName: picking.name,
                pickingTypeId: widget.pickingType.id,
                pickingState: picking.state,
              ),
            ),
          );

          if (mounted) state.refreshManu();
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
      case 'reservation_state':
        return 'Readiness';
      case 'product_id':
        return 'Product';
      case 'date':
        return 'Scheduled date';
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
    if (provider.selectedManufactureState.isNotEmpty) count++;
    if (provider.selectedMo.isNotEmpty) count++;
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
      ? state.fetchGroupSummaryManu()
      : state.loadManufacturing(clearExisting: true, updateFilters: false);

  void _clearAllFilters(OperationPickingsProvider provider) {
    _searchController.clear();
    provider.clearFilters();
    provider.loadManufacturing(clearExisting: true, updateFilters: true);
  }
}

