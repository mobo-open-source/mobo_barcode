


import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/product_listing/provider/product_provider.dart';
import 'package:mobo_barcode/features/product_detail/pages/product_detail_page.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/widget/product_card.dart';
import 'package:provider/provider.dart';

import '../../../shared/widgets/errors/universal_error_widget.dart';
import '../../../shared/widgets/filters/active_filters_badge.dart';
import '../../../shared/widgets/list_empty_state.dart';
import '../../../shared/widgets/mobo/mobo_filter_sheet.dart';
import '../../../shared/search/mobo_search_catalog.dart';
import '../../../shared/widgets/loaders/list_shimmer.dart';
import '../../../shared/widgets/loaders/smooth_switcher.dart';
import '../../../shared/widgets/pagination/pagination_controls.dart';
import '../../../shared/widgets/search/mobo_search_filter_bar.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';

/// Page that lists stock quants for a given location, with search, filter, and pagination support.
class ProductListingPage extends StatefulWidget {
  final int id;

  /// Set when the page was opened by scanning a lot: only that lot's stock
  /// lines are listed, and [lotName] heads the page.
  final int? lotId;
  final String? lotName;
  const ProductListingPage({
    super.key,
    required this.id,
    this.lotId,
    this.lotName,
  });

  @override
  State<ProductListingPage> createState() => _ProductListingPageState();
}

class _ProductListingPageState extends State<ProductListingPage> {


  final _searchController = TextEditingController();


  @override
  void initState() {
    super.initState();
    // Before the first build, not after it: the provider is shared by every
    // listing page, so until it is reset the first frame draws the previous
    // product's rows (and the new one opens on the old page number). Reset
    // here, the page's first frame is the loading state.
    context.read<ProductProvider>().prepareFor(
      filters: const ["Internal Location"],
      lotId: widget.lotId,
    );

    // The fetch notifies listeners, which is not allowed during a build, so it
    // waits for the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<ProductProvider>().fetchProductDetails(productId: widget.id);
    });
  }

  /// The same filter sheet Transfers and Manufacturing Orders open, with the
  /// Group By tab left out — stock lines have nothing to group by.
  ///
  /// A filter's id is its label: the provider keeps the chosen labels and
  /// `ProductServices` turns each into its domain, so the catalog carries no
  /// leaves of its own.
  void _showFilterSheet(ProductProvider provider) {
    List<List<dynamic>> noLeaves(MoboFilterContext _) => const [];

    showMoboFilterSheet(
      context: context,
      title: 'Filter',
      filters: [
        for (final name in provider.completeFiltersTotal)
          MoboSearchFilter(id: name, label: name, section: 1, leaves: noLeaves),
        for (final name in provider.state)
          MoboSearchFilter(id: name, label: name, section: 2, leaves: noLeaves),
      ],
      groupBys: const [],
      selectedFilterIds: provider.activeFilters.toSet(),
      groupBy: null,
      sectionLabels: const {1: 'Location Filters', 2: 'Product State'},
      onClearAll: () {
        provider.clearFilter();
        provider.fetchProductDetails(productId: widget.id, reset: true);
      },
      onApply: (result) {
        provider.setActiveFilters(result.filterIds.toList());
        provider.fetchProductDetails(productId: widget.id, reset: true);
      },
    );
  }

  /// Opens the details of the product [item] is a stock line of. The page lists
  /// one product's stock, so it is the page's own product unless the line
  /// carries another id.
  Future<void> _openProduct(StockQuant item) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProductDetailPage(
          productId: item.productId ?? widget.id,
          productName: item.productName?.replaceAll(RegExp(r'\[.*?\]\s*'), ''),
        ),
      ),
    );
  }

  Future<void> _onRefresh() async {
    try {
      final provider = Provider.of<ProductProvider>(context, listen: false);
      await provider.fetchProductDetails(reset: true, productId: widget.id);
    } catch (e) {
      if (mounted) CustomSnackbar.showError(context, "Refresh failed");
    }
  }


  @override
  Widget build(BuildContext context) {

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.lotName == null ? "Products" : "Lot ${widget.lotName}"),
      ),
      body: Consumer<ProductProvider>(
        builder: (context, provider, child) {
          final settled = !provider.isLoading && provider.stockProduct.isEmpty;
          // A failed fetch leaves the list empty too, so the two are told
          // apart here — "no stock" and "the server said no" need different
          // screens.
          final showErrorState = settled && provider.hasError;
          final showEmptyState = settled && !provider.hasError;

          return Stack(
            children: [
              // Sized to the full body (screen minus the app bar) so the
              // empty state's illustration centers on the whole screen
              // rather than just the space left under the search bar.
              if (showEmptyState)
                Positioned.fill(child: _buildEmptyState(provider)),
              if (showErrorState)
                Positioned.fill(child: _buildErrorState(provider)),
              Column(
                children: [
                  
                  MoboSearchFilterBar(
                    title: 'Products',
                    controller: _searchController,
                    // The same capsule Transfers and Manufacturing Orders use,
                    // so "N active" / "No filters applied" looks identical on
                    // every list and follows the dark theme.
                    leading: ActiveFiltersBadge(
                      count: provider.activeFilters.length,
                      theme: theme,
                    ),
                    onSubmitted: (val) {
                      // A new search starts at the first page of its results,
                      // not at whichever page the old list was on.
                      provider.fetchProductDetails(
                        productId: widget.id,
                        search: _searchController.text,
                        reset: true,
                      );
                    },
                    onFilterPressed: () => _showFilterSheet(provider),
                    trailing: PaginationControls(
                      canGoToPreviousPage: provider.canGoPrevious,
                      canGoToNextPage: provider.canGoNext,
                      onPreviousPage: () =>
                          provider.previousPage(id: widget.id),
                      onNextPage: () => provider.nextPage(id: widget.id),
                      paginationText: provider.paginationText,
                      isDark: isDark,
                      theme: Theme.of(context),
                    ),
                  ),
                  SizedBox(height: 10,),
                  if (!showEmptyState && !showErrorState)
                    Expanded(
                      // Fades from the shimmer to the list instead of snapping.
                      child: SmoothSwitcher(
                        stage: provider.isLoading ? 'loading' : 'content',
                        child: provider.isLoading
                            ? ListShimmer.buildListShimmer(
                                context,
                                itemCount: 6,
                                type: ShimmerType.product,
                              )
                            : RefreshIndicator(
                                onRefresh: _onRefresh,
                                child: ListView.builder(
                                  // Pullable even when the cards do not fill the screen.
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  itemCount: provider.stockProduct.length,
                                  itemBuilder: (context, index) => Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    child: ProductCard(
                                      item: provider.stockProduct[index],
                                      onTap: () => _openProduct(
                                        provider.stockProduct[index],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildErrorState(ProductProvider provider) {
    return UniversalErrorWidget(
      error: provider.loadError ?? provider.errorMessage!,
      onRetry: () => provider.fetchProductDetails(
        reset: true,
        search: _searchController.text,
        productId: widget.id,
      ),
    );
  }

  Widget _buildEmptyState(ProductProvider provider) {
    final filtered = provider.activeFilters.isNotEmpty ||
        _searchController.text.trim().isNotEmpty;
    return ListEmptyState(
      entityPlural: 'Products',
      isFiltered: filtered,
      onClearFilters: () async {
        provider.clearFilter();
        _searchController.clear();
        await provider.fetchProductDetails(
          productId: widget.id,
          reset: true,
          search: '',
        );
      },
      onRetry: () => provider.fetchProductDetails(
        reset: true,
        search: _searchController.text,
        productId: widget.id,
      ),
    );
  }
}
