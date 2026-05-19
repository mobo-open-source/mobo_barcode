import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_barcode/features/operations/widgets/manufacture_picking_filter_bottom_sheet.dart';
import 'package:provider/provider.dart';
import '../../../main.dart';
import '../../../shared/widgets/filters/active_filters_badge.dart';
import '../../../shared/widgets/filters/group_by_pill.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/pagination/pagination_controls.dart';
import '../../count/pages/count_inventory_page.dart';
import '../models/picking_type_model.dart';
import '../providers/operation_pickings_provider.dart';
import '../services/operations_service.dart';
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
    showModalBottomSheet(
      context: context,
      useRootNavigator: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ManufacturePickingFilterBottomSheet(
        provider: provider,
        onClearSearch: () => _searchController.clear(),
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    final state = context.watch<OperationPickingsProvider>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(

      backgroundColor: theme.scaffoldBackgroundColor,

      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.scaffoldBackgroundColor,
            ),
            child: Container(
              decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withOpacity(0.07),
                        blurRadius: 10,
                        offset: const Offset(4, 4),
                        spreadRadius: 2
                    )
                  ]
              ),
              child: TextField(
                onTapOutside: (val) {
                  FocusScope.of(context).unfocus();
                },
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'Search transfers...',
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white70 : const Color(0xff1E1E1E),
                    fontWeight: FontWeight.w400,
                    fontSize: 15,
                  ),
                  prefixIcon: IconButton(
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedFilterHorizontal,
                      color: isDark ? Colors.grey[400] : Colors.grey[600],
                      size: 18,
                    ),
                    tooltip: 'Filter & Group By',
                    onPressed: _showFilterBottomSheet,
                  ),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                    icon: Icon(
                      Icons.clear,
                      color: isDark ? Colors.grey[400] : Colors.grey,
                      size: 20,
                    ),
                    onPressed: () {
                      _searchController.clear();
                      state.setQuery('');
                      state.load(clearExisting: true);
                    },
                  )
                      : null,
                  filled: true,
                  fillColor: isDark ? Colors.grey[850] : Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: theme.primaryColor),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  isDense: true,
                ),
                onChanged: (val) => state.setQuery(val),
                onSubmitted: (val) => state.load(clearExisting: true),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            color: theme.scaffoldBackgroundColor,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: SingleChildScrollView(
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
                ),
                if (state.items.length > 0 && !state.isLoading)
                  PaginationControls(
                    canGoToPreviousPage: state.canGoToPreviousPage,
                    canGoToNextPage: state.canGoToNextPage,
                    onPreviousPage: () => state.goToPreviousPageManu(),
                    onNextPage: () => state.goToNextPageManu(),
                    paginationText: state.getPaginationText(),
                    isDark: isDark,
                    theme: theme,
                  ),
              ],
            ),
          ),
          SizedBox(height: 10,),

          Expanded(child: _buildBody(state, theme, isDark)),

        ],
      ),
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'createPickingFab',
        onPressed: () async {
          try {
            showDialog(
              context: context,
              barrierDismissible: false,
              builder: (ctx) => const Center(child: CircularProgressIndicator()),
            );
            if (mounted) {
              Navigator.pop(context);

              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => ManufactureScreen(
                    pickingTypeId: widget.pickingType.id,
                    pickingState: "",
                    moId:null ,
                  ),
                ),
              );
              context.read<OperationPickingsProvider>().refresh();
            }
          } catch (e) {
            if (mounted) {
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Failed to create transfer: $e')),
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

    if (state.error != null && state.items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 16),
            Text(
              'Failed to load transfers',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              state.error!,
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => state.load(clearExisting: true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (state.items.isEmpty && !state.isGrouped) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedPackage,
              size: 64,
              color: isDark ? Colors.grey[700] : Colors.grey[300],
            ),
            const SizedBox(height: 16),
            Text(
              'No transfers found',
              style: theme.textTheme.titleMedium?.copyWith(
                color: isDark ? Colors.grey[400] : Colors.grey[600],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Try adjusting your filters or search query',
              style: theme.textTheme.bodySmall?.copyWith(
                color: isDark ? Colors.grey[500] : Colors.grey[500],
              ),
            ),
          ],
        ),
      );
    }

    if (state.isGrouped) {
      return _buildGroupedView(state, isDark);
    }

    return RefreshIndicator(
      onRefresh: () => state.refreshManu(),
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: state.items.length,
        itemBuilder: (context, index) {
          final picking = state.items[index];
          return OperationPickingListTile(
            picking: picking,
            isDark: isDark,
            onTap: () async {
              final result = await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => ManufactureScreen(
                    moId: picking.id,
                    pickingTypeId: widget.pickingType.id,
                    pickingState: picking.state,


                  ),
                ),
              );

              if (result == true && mounted) {
                state.refresh();
              }
            },
          );
        },
      ),
    );
  }

  Widget _buildGroupedView(OperationPickingsProvider state, bool isDark) {
    if (state.groupSummary.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedPackage,
              size: 64,
              color: isDark ? Colors.grey[700] : Colors.grey[300],
            ),
            const SizedBox(height: 16),
            const Text('No groups found'),
          ],
        ),
      );
    }

    final groups = state.groupSummary.keys.toList();

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final groupKey = groups[index];
        final count = state.groupSummary[groupKey] ?? 0;
        final isExpanded = state.loadedGroups.containsKey(groupKey);

        return Column(
          children: [
            _buildGroupHeader(groupKey, count, isExpanded, state, isDark),
            if (isExpanded)
              ...state.loadedGroups[groupKey]!.map(
                    (picking) => Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: OperationPickingListTile(
                    picking: picking,
                    isDark: isDark,
                    onTap: () async {

                      final result = await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) => ManufactureScreen(
                        moId: picking.id,
                            pickingTypeId: widget.pickingType.id,
                            pickingState: picking.state,
                          ),
                        ),
                      );

                      if (result == true && mounted) {
                        state.refresh();
                      }
                    },
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }

  Widget _buildGroupHeader(
      String title,
      int count,
      bool isExpanded,
      OperationPickingsProvider state,
      bool isDark,
      ) {
    return InkWell(
      onTap: () => state.loadGroupTransfersManu(title),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Row(
          children: [
            Icon(
              isExpanded ? Icons.expand_more : Icons.chevron_right,
              color: isDark ? Colors.grey[400] : Colors.grey[600],
            ),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.blue.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count.toString(),
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.blue,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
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
    int count = 0;
    if (provider.selectedManufactureState.isNotEmpty) count++;
    if (provider.selectedMo.isNotEmpty) count++;
    if (provider.startDate != null) count++;
    if (provider.endDate != null) count++;
    if (_searchController.text.trim().isNotEmpty) count++;
    final hasGroupBy = provider.selectedGroupBy != null;
    return ActiveFiltersBadge(
      count: count,
      theme: theme,
      hasGroupBy: hasGroupBy,
    );
  }
}

