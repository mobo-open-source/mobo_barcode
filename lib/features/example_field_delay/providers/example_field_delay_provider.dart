import 'package:flutter/foundation.dart';
import '../services/example_field_delay_service.dart';
import '../model/product_model.dart';

/// Manages a paginated list of [Product] records loaded from Odoo, supporting
/// initial load, pull-to-refresh, infinite scroll, and explicit next/previous
/// page navigation.
class ExampleFieldDelayProvider extends ChangeNotifier {
  List<Product> _products = [];
  bool _isLoading = false;
  String? _error;

  final int _limit = 40;
  int _offset = 0;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  String? _loadMoreError;

  /// The currently loaded page of products.
  List<Product> get products => _products;

  /// Whether the initial or next-page load is in progress.
  bool get isLoading => _isLoading;

  /// The last error message from a failed load, or null.
  String? get error => _error;

  /// Whether an incremental [loadMore] fetch is in progress.
  bool get isLoadingMore => _isLoadingMore;

  /// Whether more pages are available to load.
  bool get hasMore => _hasMore;

  /// The last error message from a failed [loadMore] fetch, or null.
  String? get loadMoreError => _loadMoreError;

  /// The page size used for all fetches.
  int get limit => _limit;

  /// The current record offset (number of records already loaded).
  int get offset => _offset;

  /// Loads the first page of products, resetting all pagination state.
  Future<void> loadProducts() async {
    _isLoading = true;
    _error = null;
    _loadMoreError = null;
    _offset = 0;
    _hasMore = true;
    notifyListeners();

    try {
      final result = await ExampleFieldDelayService.fetchProducts(
        limit: _limit,
        offset: _offset,
      );
      _products = result;
      _offset = _products.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Clears the current list and reloads from the first page.
  Future<void> refresh() async {
    _products = [];
    _error = null;
    _loadMoreError = null;
    _offset = 0;
    _hasMore = true;
    notifyListeners();
    await loadProducts();
  }

  /// Appends the next page of products to the current list if [hasMore] is true.
  Future<void> loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;

    _isLoadingMore = true;
    _loadMoreError = null;
    notifyListeners();

    try {
      final result = await ExampleFieldDelayService.fetchProducts(
        limit: _limit,
        offset: _offset,
      );
      _products = [..._products, ...result];
      _offset += result.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _loadMoreError = e.toString();
    } finally {
      _isLoadingMore = false;
      notifyListeners();
    }
  }

  /// Replaces the current list with the next page of products.
  Future<void> nextPage() async {
    if (_isLoading || !_hasMore) return;

    _isLoading = true;
    _loadMoreError = null;
    notifyListeners();

    try {
      final result = await ExampleFieldDelayService.fetchProducts(
        limit: _limit,
        offset: _offset,
      );
      _products = result;
      _offset += result.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Replaces the current list with the previous page of products.
  Future<void> prevPage() async {
    if (_isLoading) return;
    final int newOffset = (_offset - _limit) < 0 ? 0 : (_offset - _limit);
    if (newOffset == _offset) return;

    _isLoading = true;
    _loadMoreError = null;
    notifyListeners();

    try {
      final result = await ExampleFieldDelayService.fetchProducts(
        limit: _limit,
        offset: newOffset,
      );
      _products = result;
      _offset = newOffset + result.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
