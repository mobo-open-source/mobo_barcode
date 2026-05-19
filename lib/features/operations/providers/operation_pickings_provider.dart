import 'package:flutter/material.dart';
import '../models/picking_model.dart';
import '../services/operations_service.dart';

/// Manages a paginated, filterable list of [Picking] records (stock.picking or
/// mrp.production) for a specific [pickingTypeId], supporting infinite scroll,
/// page navigation, search queries, state filters, and group-by summaries.
class OperationPickingsProvider extends ChangeNotifier {
  /// The ID of the `stock.picking.type` whose records this provider manages.
  final int pickingTypeId;

  /// The service used for all Odoo RPC calls.
  final OperationsService service;

  OperationPickingsProvider({required this.pickingTypeId, required this.service});

  final List<Picking> _items = [];
  bool _isLoading = false;
  bool _isLoadingMore = false;
  String? _error;
  String _query = '';
  int _limit = 80;
  int _offset = 0;
  bool _hasMore = true;
  int _totalCount = 0;
  int _currentPage = 0;
  bool _hasLoadedOnce = false;

  List<String> _selectedStates = ['assigned'];
  List<String> _selectedStatesManufature = ['draft', 'confirmed', 'progress', 'to_close'];
  List<String> _selectedStatesMO = ['assigned'];
  DateTime? _startDate;
  DateTime? _endDate;
  String? _selectedGroupBy;

  Map<String, int> _groupSummary = {};
  final Map<String, List<Picking>> _loadedGroups = {};

  /// An unmodifiable view of the currently loaded picking records.
  List<Picking> get items => List.unmodifiable(_items);

  /// Whether an initial or page-navigation fetch is in progress.
  bool get isLoading => _isLoading;

  /// Whether an incremental [loadMore] fetch is in progress.
  bool get isLoadingMore => _isLoadingMore;

  /// The last error message from a failed fetch, or null when clean.
  String? get error => _error;

  /// Whether more records are available beyond the current [offset].
  bool get hasMore => _hasMore;

  /// The current record offset used for pagination.
  int get offset => _offset;

  /// The page size used for all fetches.
  int get limit => _limit;

  /// The current search query string.
  String get query => _query;

  /// The total number of records matching the current filters.
  int get totalCount => _totalCount;

  /// The zero-based index of the currently displayed page.
  int get currentPage => _currentPage;

  /// Whether at least one successful fetch has been completed.
  bool get hasLoadedOnce => _hasLoadedOnce;

  /// The currently selected picking states for stock operations.
  List<String> get selectedStates => _selectedStates;

  /// The currently selected states for manufacturing operations.
  List<String> get selectedManufactureState => _selectedStatesManufature;

  /// The currently selected reservation states for manufacturing orders.
  List<String> get selectedMo => _selectedStatesMO;

  /// The start of the date range filter, or null when not set.
  DateTime? get startDate => _startDate;

  /// The end of the date range filter, or null when not set.
  DateTime? get endDate => _endDate;

  /// The field name used to group results, or null when grouping is disabled.
  String? get selectedGroupBy => _selectedGroupBy;

  /// Whether results are currently grouped by a field.
  bool get isGrouped => _selectedGroupBy != null;

  /// The count of records per group key, populated by [fetchGroupSummary].
  Map<String, int> get groupSummary => _groupSummary;

  /// Groups whose individual picking records have been loaded.
  Map<String, List<Picking>> get loadedGroups => _loadedGroups;

  /// The 1-based start record index for the current page.
  int get currentStartIndex => (_currentPage * _limit) + 1;

  /// The 1-based end record index for the current page.
  int get currentEndIndex => (_currentPage + 1) * _limit > _totalCount
      ? _totalCount
      : (_currentPage + 1) * _limit;

  /// Whether a previous page exists.
  bool get canGoToPreviousPage => _currentPage > 0;

  /// Whether a next page exists.
  bool get canGoToNextPage => (_currentPage + 1) * _limit < _totalCount;

  /// Returns a human-readable pagination label such as '1-80/243'.
  String getPaginationText() {
    if (_totalCount == 0 && _items.isEmpty) return '0 items';
    if (_totalCount == 0) return '${_items.length} items';
    return '$currentStartIndex-$currentEndIndex/$_totalCount';
  }

  /// Removes the item with [id] from the local list and notifies listeners.
  void removeItemfromthilist(int id) {
    items.removeWhere((item) => item.id == id);
    notifyListeners();
  }

  /// Loads a page of manufacturing orders, optionally resetting the list and
  /// applying new filter values.
  Future<void> loadManufacturing({
    bool clearExisting = false,
    String? searchQuery,
    List<String>? states,
    List<String>? MO,
    DateTime? startDate,
    DateTime? endDate,
    bool updateFilters = true,
  }) async {
    if (_isLoading) return;
    if (updateFilters) {
      if (searchQuery != null) _query = searchQuery;
      if (states != null) _selectedStatesManufature = states;
      if (MO != null) _selectedStatesMO = MO;
      _startDate = startDate;
      _endDate = endDate;
    }
    _isLoading = true;
    _error = null;
    if (clearExisting) {
      _items.clear();
      _currentPage = 0;
      _offset = 0;
    }
    notifyListeners();
    try {
      _totalCount = await service.fetchPickingsManuCount(
        pickingTypeId: pickingTypeId,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStatesManufature.isEmpty ? null : _selectedStatesManufature,
        moState: _selectedStatesMO.isEmpty ? null : _selectedStatesMO,
        startDate: _startDate,
        endDate: _endDate,
      );

      final result = await service.fetchPickingsManufact(
        pickingTypeId: pickingTypeId,
        limit: _limit,
        offset: _offset,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStatesManufature.isEmpty ? null : _selectedStatesManufature,
        moState: _selectedStatesMO.isEmpty ? null : _selectedStatesMO,
        startDate: _startDate,
        endDate: _endDate,
      );

      if (clearExisting) {
        _items.clear();
        _items.addAll(result);
      } else {
        _items.addAll(result);
      }

      _offset = _items.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      _hasLoadedOnce = true;
      notifyListeners();
    }
  }

  /// Loads a page of stock pickings, optionally resetting the list and
  /// applying new filter values.
  Future<void> load({
    bool clearExisting = false,
    String? searchQuery,
    List<String>? states,
    DateTime? startDate,
    DateTime? endDate,
    bool updateFilters = true,
  }) async {
    if (_isLoading) return;

    if (updateFilters) {
      if (searchQuery != null) _query = searchQuery;
      if (states != null) _selectedStates = states;
      _startDate = startDate;
      _endDate = endDate;
    }

    _isLoading = true;
    _error = null;
    if (clearExisting) {
      _items.clear();
      _currentPage = 0;
      _offset = 0;
    }
    notifyListeners();

    try {
      _totalCount = await service.fetchPickingsCount(
        pickingTypeId: pickingTypeId,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStates.isEmpty ? null : _selectedStates,
        startDate: _startDate,
        endDate: _endDate,
      );

      final result = await service.fetchPickings(
        pickingTypeId: pickingTypeId,
        limit: _limit,
        offset: _offset,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStates.isEmpty ? null : _selectedStates,
        startDate: _startDate,
        endDate: _endDate,
      );

      if (clearExisting) {
        _items.clear();
        _items.addAll(result);
      } else {
        _items.addAll(result);
      }

      _offset = _items.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      _hasLoadedOnce = true;
      notifyListeners();
    }
  }

  /// Clears and reloads the manufacturing order list.
  Future<void> refreshManu() async {
    await loadManufacturing(clearExisting: true);
  }

  /// Clears and reloads the stock picking list.
  Future<void> refresh() async {
    await load(clearExisting: true);
  }

  /// Appends the next batch of stock pickings when more pages are available.
  Future<void> loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    _isLoadingMore = true;
    notifyListeners();

    try {
      final result = await service.fetchPickings(
        pickingTypeId: pickingTypeId,
        limit: _limit,
        offset: _offset,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStates.isEmpty ? null : _selectedStates,
        startDate: _startDate,
        endDate: _endDate,
      );
      _items.addAll(result);
      _offset += result.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoadingMore = false;
      notifyListeners();
    }
  }

  /// Advances to the next page of manufacturing orders.
  Future<void> goToNextPageManu() async {
    if (!canGoToNextPage || _isLoading) return;
    _currentPage++;
    _offset = _currentPage * _limit;
    await loadManufacturing(updateFilters: false);
  }

  /// Advances to the next page of stock pickings.
  Future<void> goToNextPage() async {
    if (!canGoToNextPage || _isLoading) return;
    _currentPage++;
    _offset = _currentPage * _limit;
    await load(updateFilters: false);
  }

  /// Returns to the previous page of manufacturing orders.
  Future<void> goToPreviousPageManu() async {
    if (!canGoToPreviousPage || _isLoading) return;
    _currentPage--;
    _offset = _currentPage * _limit;
    await loadManufacturing(updateFilters: false);
  }

  /// Returns to the previous page of stock pickings.
  Future<void> goToPreviousPage() async {
    if (!canGoToPreviousPage || _isLoading) return;
    _currentPage--;
    _offset = _currentPage * _limit;
    await load(updateFilters: false);
  }

  /// Updates the search query and notifies listeners without triggering a fetch.
  void setQuery(String value) {
    _query = value;
    notifyListeners();
  }

  /// Resets all filter and group-by state to their defaults.
  void clearFilters() {
    _query = '';
    _selectedStates.clear();
    _startDate = null;
    _endDate = null;
    _selectedGroupBy = null;
    _selectedStatesManufature.clear();
    _selectedStatesMO.clear();
    _groupSummary.clear();
    _loadedGroups.clear();
    notifyListeners();
  }

  /// Sets the group-by field and clears any previously loaded group data.
  void setGroupBy(String? groupBy) {
    _selectedGroupBy = groupBy;
    if (groupBy == null) {
      _groupSummary.clear();
      _loadedGroups.clear();
    }
    notifyListeners();
  }

  /// Fetches a count-per-group summary for manufacturing orders using the
  /// current [selectedGroupBy] field.
  Future<void> fetchGroupSummaryManu() async {
    if (_selectedGroupBy == null) return;
    try {
      _isLoading = true;
      notifyListeners();
      final summary = await service.fetchGroupSummaryManu(
        pickingTypeId: pickingTypeId,
        groupByField: _selectedGroupBy!,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStatesManufature.isEmpty ? null : _selectedStatesManufature,
        moState: _selectedStatesMO.isEmpty ? null : _selectedStatesMO,
        startDate: _startDate,
        endDate: _endDate,
      );
      _groupSummary = summary;
      _loadedGroups.clear();
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Fetches a count-per-group summary for stock pickings using the current
  /// [selectedGroupBy] field.
  Future<void> fetchGroupSummary() async {
    if (_selectedGroupBy == null) return;
    try {
      _isLoading = true;
      notifyListeners();
      final summary = await service.fetchGroupSummary(
        pickingTypeId: pickingTypeId,
        groupByField: _selectedGroupBy!,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStates.isEmpty ? null : _selectedStates,
        startDate: _startDate,
        endDate: _endDate,
      );
      _groupSummary = summary;
      _loadedGroups.clear();
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Loads the individual stock pickings belonging to [groupKey] if they have
  /// not already been fetched.
  Future<void> loadGroupTransfers(String groupKey) async {
    if (_loadedGroups.containsKey(groupKey)) return;
    try {
      List<String>? groupStates;
      if (_selectedGroupBy == 'state') {
        groupStates = [groupKey];
      }

      final result = await service.fetchPickings(
        pickingTypeId: pickingTypeId,
        limit: 100,
        offset: 0,
        searchQuery: _query.isEmpty ? null : _query,
        states:
            groupStates ?? (_selectedStates.isEmpty ? null : _selectedStates),
        startDate: _startDate,
        endDate: _endDate,
      );
      _loadedGroups[groupKey] = result;
      notifyListeners();
    } catch (e) {
    }
  }

  /// Loads the individual manufacturing orders belonging to [groupKey] if they
  /// have not already been fetched.
  Future<void> loadGroupTransfersManu(String groupKey) async {
    if (_loadedGroups.containsKey(groupKey)) return;
    try {
      List<String>? groupStates;
      if (_selectedGroupBy == 'state') {
        groupStates = [groupKey];
      }

      final result = await service.fetchPickingsManufact(
        pickingTypeId: pickingTypeId,
        limit: 100,
        offset: 0,
        searchQuery: _query.isEmpty ? null : _query,
        states:
        groupStates ?? (_selectedStatesManufature.isEmpty ? null : _selectedStatesManufature),
        startDate: _startDate,
        endDate: _endDate,
      );
      _loadedGroups[groupKey] = result;
      notifyListeners();
    } catch (e) {
    }
  }
}
