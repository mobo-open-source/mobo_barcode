
import 'package:flutter/foundation.dart';
import 'package:mobo_barcode/core/exceptions/odoo_error_mapper.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/services/product_services.dart';

/// Manages paginated stock quant data, active filters, and loading state for the product listing page.
class ProductProvider extends ChangeNotifier {
  bool _disposed = false;

  /// Notifies listeners unless this object has already been disposed.
  ///
  /// Async work can outlive the widget that owns this notifier; calling
  /// [notifyListeners] after dispose throws, so notifications go through here.
  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  final  ProductServices  services;
  ProductProvider({required this.services});
  bool _isLoading = true;
  bool get isLoading => _isLoading;
  List<StockQuant> stockProduct = [];

  /// Message from the last failed fetch, or `null` when it succeeded. An empty
  /// [stockProduct] together with a non-null [errorMessage] means the server
  /// rejected the request — not that the product has no stock.
  String? errorMessage;
  bool get hasError => errorMessage != null;

  /// The exception behind [errorMessage]. [errorMessage] is already worded
  /// for a snackbar and has lost the failure's type; the error screen reads
  /// this instead so it can tell "offline" from "server fault".
  Object? loadError;

  /// The lot a scan narrowed the listing to, or null for the product's whole
  /// stock. Set through [prepareFor] when a page opens, null included.
  int? lotId;

  /// The search term the list is currently narrowed by.
  ///
  /// Held here, not only in the page's text field, so paging, refreshing and
  /// applying filters keep searching for it rather than silently dropping it.
  String searchTerm = '';

  /// Counts requests. Each fetch takes the next number and, when its answer
  /// arrives, only applies it if nothing newer has started since. Without
  /// this a slow, older answer landed after a newer one and put old rows back
  /// on screen, and its `finally` ended the loading state while the newer
  /// request was still out.
  int _generation = 0;

  /// Whether the latest request is still out.
  ///
  /// Not the same as [isLoading], which starts true so a fresh provider shows
  /// the shimmer before it has asked for anything.
  bool _fetching = false;

  /// Resets everything left over from the previous product so the page opens
  /// on the loading state instead of that product's rows, page number, search
  /// and filters.
  ///
  /// One provider serves the whole app and outlives every listing page, so
  /// without this the first frame of a new page showed the last one's data,
  /// and the new product could open on page 3 of the old one.
  ///
  /// Does not notify: call it from `initState`, before the page's first build.
  /// Bumping [_generation] also drops any request still out from the page that
  /// was open before.
  void prepareFor({List<String> filters = const [], int? lotId}) {
    _generation++;
    _fetching = false;
    _isLoading = true;
    errorMessage = null;
    loadError = null;
    stockProduct = [];
    totalRecords = 0;
    currentPage = 1;
    searchTerm = '';
    activeFilters = List.from(filters);
    this.lotId = lotId;
  }

  List<String> activeFilters = [];
  List<String> completeFiltersTotal = [
    'My count',
    'Internal Location',
    'Transit Location',
  ];

  List<String> state =[
    'To Count',
    "To Apply",
    'Conflict',
    "Negative Stock"

  ];


  void setActiveFilters(List<String> filters) {
    activeFilters = List.from(filters);
    _safeNotify();
  }
  void clearFilter() {
    activeFilters = [];
    _safeNotify();
  }


  int currentPage = 1;
  final int pageSize = 40;
  int totalRecords = 0;
  int get startCount =>
      totalRecords == 0 ? 0 : ((currentPage - 1) * pageSize) + 1;
  int get endCount {
    final end = currentPage * pageSize;
    return end > totalRecords ? totalRecords : end;
  }

  String get paginationText =>
      totalRecords == 0 ? '0/0' : '$startCount–$endCount / $totalRecords';
  int get totalPages =>
      totalRecords == 0 ? 1 : (totalRecords / pageSize).ceil();
  bool get canGoPrevious => currentPage > 1;
  bool get canGoNext => currentPage < totalPages;

  // A tap while a page is still on its way is ignored: the counter moved on
  // every tap, so a quick double tap skipped a page.
  void nextPage({required int id}) {
    if (!canGoNext || _fetching) return;
    currentPage++;
    fetchProductDetails(productId: id);
  }

  void previousPage({required int id}) {
    if (!canGoPrevious || _fetching) return;
    currentPage--;
    fetchProductDetails(productId: id);
  }


  /// Loads one page of the product's stock.
  ///
  /// [search] replaces the stored [searchTerm] when given; left out, the
  /// current term is kept, so paging and refreshing stay on the same results.
  Future fetchProductDetails({
    bool reset = false,
    String? search,
    required int productId,
  }) async {
    if (search != null) searchTerm = search;
    final generation = ++_generation;
    _fetching = true;
    _isLoading = true;
    errorMessage = null;
    loadError = null;
    if (reset) currentPage = 1;
    final offset = (currentPage - 1) * pageSize;
    _safeNotify();
    try {
      final result = await services.getProductDetails(
        id: productId,
        limit: pageSize,
        offset: offset,
        filter: activeFilters,
        search: searchTerm,
        lotId: lotId,
      );
      final count = await services.getProductDetailsCount(
        id: productId,
        filter: activeFilters,
        search: searchTerm,
        lotId: lotId,
      );
      // A newer request (or a new page opening) took over while this one was
      // out; its answer is for a list that is no longer the one on screen.
      if (generation != _generation) return;
      stockProduct = result;
      totalRecords = count;
    } catch (e) {
      if (generation != _generation) return;
      // Returning an empty list silently is indistinguishable from "no stock",
      // which is what hid the Odoo 16 field errors.
      errorMessage = OdooErrorMapper.toUserMessage(e);
      loadError = e;
      stockProduct = [];
      totalRecords = 0;
    } finally {
      if (generation == _generation) {
        _fetching = false;
        _isLoading = false;
        _safeNotify();
      }
    }
  }
}
