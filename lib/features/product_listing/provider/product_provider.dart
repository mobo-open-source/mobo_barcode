
import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import 'package:mobo_barcode/features/product_listing/services/product_services.dart';

/// Manages paginated stock quant data, active filters, and loading state for the product listing page.
class ProductProvider extends ChangeNotifier {
  final  ProductServices  services;
  ProductProvider({required this.services});
  bool _isLoading = true;
  bool get isLoading => _isLoading;
  List<StockQuant> stockProduct = [];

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
    notifyListeners();
  }
  void clearFilter() {
    activeFilters = [];
    notifyListeners();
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

  void nextPage({required int id}) {
    if (!canGoNext) return;
    currentPage++;
    fetchProductDetails(productId: id);
  }

  void previousPage({required int id}) {
    if (!canGoPrevious) return;
    currentPage--;
    fetchProductDetails(productId: id);
  }


  Future fetchProductDetails({
    bool reset = false,
    String search = '',
    required int productId,
  }) async {
    _isLoading = true;
    if (reset) currentPage = 1;
    final offset = (currentPage - 1) * pageSize;
    notifyListeners();
    try {
      final result = await services.getProductDetails(
        id: productId,
        limit: pageSize,
        offset: offset,
        filter: activeFilters,
        search: search
      );
      stockProduct = result;
      totalRecords = await services.getProductDetailsCount(id: productId,filter: activeFilters,search: search);
      notifyListeners();
    } catch (e) {
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
