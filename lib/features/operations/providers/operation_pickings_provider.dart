import 'package:flutter/material.dart';
import '../models/picking_model.dart';
import '../services/operations_service.dart';
import '../../../core/exceptions/readable_error.dart';

/// Manages a paginated, filterable list of [Picking] records (stock.picking or
/// mrp.production) for a specific [pickingTypeId], supporting infinite scroll,
/// page navigation, search queries, state filters, and group-by summaries.
class OperationPickingsProvider extends ChangeNotifier {
  /// The ID of the `stock.picking.type` whose records this provider manages.
  final int pickingTypeId;

  /// The service used for all Odoo RPC calls.
  final OperationsService service;

  OperationPickingsProvider({required this.pickingTypeId, required this.service});

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Notifies listeners unless this provider has already been disposed.
  ///
  /// Every fetch here awaits an RPC, and the widget owning this provider can be
  /// popped while that call is still in flight. Calling [notifyListeners] after
  /// dispose throws, so all notifications go through this guard.
  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  final List<Picking> _items = [];
  bool _isLoading = false;
  bool _isLoadingMore = false;
  String? _error;
  String _query = '';
  final int _limit = 40;
  int _offset = 0;
  bool _hasMore = true;
  int _totalCount = 0;
  int _currentPage = 0;
  bool _hasLoadedOnce = false;

  /// Whether [refreshManu] / [refresh] is running. The list stays on screen while
  /// it does: nothing is cleared and no loading state is shown.
  bool _isRefreshing = false;

  /// Bumped by every load that replaces the list or its filters, so a refresh
  /// still in flight for the old one knows its answer is no longer wanted.
  int _generation = 0;

  List<String> _selectedStates = ['assigned'];
  List<String> _selectedStatesManufature = ['draft', 'confirmed', 'progress', 'to_close'];
  List<String> _selectedStatesMO = ['assigned'];
  DateTime? _startDate;
  DateTime? _endDate;
  String? _selectedGroupBy;

  List<PickingGroup> _groups = [];
  final Map<String, List<Picking>> _loadedGroups = {};
  final Set<String> _loadingGroupKeys = {};
  final Map<String, String> _groupErrors = {};

  /// An unmodifiable view of the currently loaded picking records.
  List<Picking> get items => List.unmodifiable(_items);

  /// Whether an initial or page-navigation fetch is in progress.
  bool get isLoading => _isLoading;

  /// Whether an incremental [loadMore] fetch is in progress.
  bool get isLoadingMore => _isLoadingMore;

  /// Whether the list is being brought up to date behind the rows on screen — see
  /// [refreshManu].
  bool get isRefreshing => _isRefreshing;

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

  /// The group headers — key, label, count and domain — populated by
  /// [fetchGroupSummary]/[fetchGroupSummaryManu].
  List<PickingGroup> get groups => _groups;

  /// Groups whose individual picking records have been loaded.
  Map<String, List<Picking>> get loadedGroups => _loadedGroups;

  /// Groups currently fetching their records.
  Set<String> get loadingGroupKeys => _loadingGroupKeys;

  /// Error message per group whose record fetch failed, keyed by
  /// [PickingGroup.key].
  Map<String, String> get groupErrors => _groupErrors;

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
    _safeNotify();
  }

  /// Loads a page of manufacturing orders, optionally resetting the list and
  /// applying new filter values.
  Future<void> loadManufacturing({
    bool clearExisting = false,
    bool keepPage = false,
    String? searchQuery,
    List<String>? states,
    List<String>? orderStates,
    DateTime? startDate,
    DateTime? endDate,
    bool updateFilters = true,
  }) async {
    if (_isLoading) return;
    if (updateFilters) {
      if (searchQuery != null) _query = searchQuery;
      if (states != null) _selectedStatesManufature = states;
      if (orderStates != null) _selectedStatesMO = orderStates;
      _startDate = startDate;
      _endDate = endDate;
    }
    _isLoading = true;
    _error = null;
    _generation++;
    if (clearExisting) {
      _items.clear();
      // Turning a page replaces the rows but must stay on the page it turned to.
      if (!keepPage) {
        _currentPage = 0;
        _offset = 0;
      }
    }
    _safeNotify();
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

      _offset = _currentPage * _limit + _items.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      _hasLoadedOnce = true;
      _safeNotify();
    }
  }

  /// Loads a page of stock pickings, optionally resetting the list and
  /// applying new filter values.
  Future<void> load({
    bool clearExisting = false,
    bool keepPage = false,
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
    _generation++;
    if (clearExisting) {
      _items.clear();
      // Turning a page replaces the rows but must stay on the page it turned to.
      if (!keepPage) {
        _currentPage = 0;
        _offset = 0;
      }
    }
    _safeNotify();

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

      _offset = _currentPage * _limit + _items.length;
      _hasMore = result.length == _limit;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      _hasLoadedOnce = true;
      _safeNotify();
    }
  }

  /// Brings the manufacturing order list up to date without clearing it.
  ///
  /// The rows stay on screen while the new ones are fetched and are swapped in
  /// when they arrive — coming back from an order, or pulling down, never drops
  /// the list for the loading shimmer. A failure leaves what is on screen alone.
  Future<bool> refreshManu() => _refreshInPlace(
    count: () => service.fetchPickingsManuCount(
      pickingTypeId: pickingTypeId,
      searchQuery: _query.isEmpty ? null : _query,
      states: _selectedStatesManufature.isEmpty
          ? null
          : _selectedStatesManufature,
      moState: _selectedStatesMO.isEmpty ? null : _selectedStatesMO,
      startDate: _startDate,
      endDate: _endDate,
    ),
    page: (limit) => service.fetchPickingsManufact(
      pickingTypeId: pickingTypeId,
      limit: limit,
      offset: _currentPage * _limit,
      searchQuery: _query.isEmpty ? null : _query,
      states: _selectedStatesManufature.isEmpty
          ? null
          : _selectedStatesManufature,
      moState: _selectedStatesMO.isEmpty ? null : _selectedStatesMO,
      startDate: _startDate,
      endDate: _endDate,
    ),
    summary: () => service.fetchGroupSummaryManu(
      pickingTypeId: pickingTypeId,
      groupByField: _selectedGroupBy!,
      searchQuery: _query.isEmpty ? null : _query,
      states: _selectedStatesManufature.isEmpty
          ? null
          : _selectedStatesManufature,
      moState: _selectedStatesMO.isEmpty ? null : _selectedStatesMO,
      startDate: _startDate,
      endDate: _endDate,
    ),
    groupRecords: (group) => service.fetchPickingsManufact(
      pickingTypeId: pickingTypeId,
      limit: 100,
      offset: 0,
      searchQuery: _query.isEmpty ? null : _query,
      domainOverride: group.domain,
    ),
  );

  /// Brings the stock picking list up to date without clearing it — see
  /// [refreshManu].
  Future<bool> refresh() => _refreshInPlace(
    count: () => service.fetchPickingsCount(
      pickingTypeId: pickingTypeId,
      searchQuery: _query.isEmpty ? null : _query,
      states: _selectedStates.isEmpty ? null : _selectedStates,
      startDate: _startDate,
      endDate: _endDate,
    ),
    page: (limit) => service.fetchPickings(
      pickingTypeId: pickingTypeId,
      limit: limit,
      offset: _currentPage * _limit,
      searchQuery: _query.isEmpty ? null : _query,
      states: _selectedStates.isEmpty ? null : _selectedStates,
      startDate: _startDate,
      endDate: _endDate,
    ),
    summary: () => service.fetchGroupSummary(
      pickingTypeId: pickingTypeId,
      groupByField: _selectedGroupBy!,
      searchQuery: _query.isEmpty ? null : _query,
      states: _selectedStates.isEmpty ? null : _selectedStates,
      startDate: _startDate,
      endDate: _endDate,
    ),
    groupRecords: (group) => service.fetchPickings(
      pickingTypeId: pickingTypeId,
      limit: 100,
      offset: 0,
      searchQuery: _query.isEmpty ? null : _query,
      domainOverride: group.domain,
    ),
  );

  /// Re-reads what is on screen, in place.
  ///
  /// Flat: as many rows as are showing now (at least a page), from the top, swapped
  /// in whole. Grouped: the group headers, and the records of each group that has
  /// been opened. Either way the screen keeps its rows — and a grouped list its
  /// open sections — until the answer arrives; a failure keeps them too.
  ///
  /// Answers whether the list is up to date: false only when the fetch failed (the
  /// rows on screen are then what was loaded before). A refresh that was not
  /// needed — one is already running — or whose answer was no longer wanted
  /// reports true: there is nothing to tell the operator.
  Future<bool> _refreshInPlace({
    required Future<int> Function() count,
    required Future<List<Picking>> Function(int limit) page,
    required Future<List<PickingGroup>> Function() summary,
    required Future<List<Picking>> Function(PickingGroup group) groupRecords,
  }) async {
    if (_isLoading || _isRefreshing) return true;
    _isRefreshing = true;
    final generation = _generation;
    var upToDate = true;
    try {
      if (isGrouped) {
        final fresh = await summary();
        final opened = [
          for (final group in fresh)
            if (_loadedGroups.containsKey(group.key)) group,
        ];
        final records = await Future.wait(
          opened.map((group) async {
            try {
              return await groupRecords(group);
            } catch (_) {
              return _loadedGroups[group.key];
            }
          }),
        );
        if (generation != _generation) return true;
        _groups = fresh;
        _loadedGroups
          ..clear()
          ..addAll({
            for (var i = 0; i < opened.length; i++)
              if (records[i] != null) opened[i].key: records[i]!,
          });
        _groupErrors.clear();
      } else {
        final limit = _items.length > _limit ? _items.length : _limit;
        final total = await count();
        final result = await page(limit);
        if (generation != _generation) return true;
        _totalCount = total;
        _items
          ..clear()
          ..addAll(result);
        _offset = _currentPage * _limit + _items.length;
        _hasMore = result.length >= limit;
      }
      _error = null;
    } catch (_) {
      // The list on screen is still right as far as it goes.
      upToDate = false;
    } finally {
      _isRefreshing = false;
      _safeNotify();
    }
    return upToDate;
  }

  /// Appends the next batch of stock pickings when more pages are available.
  Future<void> loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    _isLoadingMore = true;
    _safeNotify();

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
      _safeNotify();
    }
  }

  /// Advances to the next page of manufacturing orders.
  Future<void> goToNextPageManu() async {
    if (!canGoToNextPage || _isLoading) return;
    _currentPage++;
    _offset = _currentPage * _limit;
    await loadManufacturing(
      clearExisting: true,
      keepPage: true,
      updateFilters: false,
    );
  }

  /// Advances to the next page of stock pickings.
  Future<void> goToNextPage() async {
    if (!canGoToNextPage || _isLoading) return;
    _currentPage++;
    _offset = _currentPage * _limit;
    await load(clearExisting: true, keepPage: true, updateFilters: false);
  }

  /// Returns to the previous page of manufacturing orders.
  Future<void> goToPreviousPageManu() async {
    if (!canGoToPreviousPage || _isLoading) return;
    _currentPage--;
    _offset = _currentPage * _limit;
    await loadManufacturing(
      clearExisting: true,
      keepPage: true,
      updateFilters: false,
    );
  }

  /// Returns to the previous page of stock pickings.
  Future<void> goToPreviousPage() async {
    if (!canGoToPreviousPage || _isLoading) return;
    _currentPage--;
    _offset = _currentPage * _limit;
    await load(clearExisting: true, keepPage: true, updateFilters: false);
  }

  /// Updates the search query and notifies listeners without triggering a fetch.
  void setQuery(String value) {
    _query = value;
    _safeNotify();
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
    _groups = [];
    _loadedGroups.clear();
    _loadingGroupKeys.clear();
    _groupErrors.clear();
    _safeNotify();
  }

  /// The group matching [key], or null when the summary hasn't loaded it.
  PickingGroup? _findGroup(String key) {
    for (final g in _groups) {
      if (g.key == key) return g;
    }
    return null;
  }

  /// Sets the group-by field and clears any previously loaded group data.
  void setGroupBy(String? groupBy) {
    _selectedGroupBy = groupBy;
    _generation++;
    if (groupBy == null) {
      _groups = [];
      _loadedGroups.clear();
      _loadingGroupKeys.clear();
      _groupErrors.clear();
    }
    _safeNotify();
  }

  /// Fetches a count-per-group summary for manufacturing orders using the
  /// current [selectedGroupBy] field.
  Future<void> fetchGroupSummaryManu() async {
    if (_selectedGroupBy == null) return;
    _generation++;
    try {
      _isLoading = true;
      _error = null;
      _safeNotify();
      final groups = await service.fetchGroupSummaryManu(
        pickingTypeId: pickingTypeId,
        groupByField: _selectedGroupBy!,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStatesManufature.isEmpty ? null : _selectedStatesManufature,
        moState: _selectedStatesMO.isEmpty ? null : _selectedStatesMO,
        startDate: _startDate,
        endDate: _endDate,
      );
      _groups = groups;
      _loadedGroups.clear();
      _loadingGroupKeys.clear();
      _groupErrors.clear();
    } catch (e) {
      // The groups of the previous search or field are not an answer to this one.
      _groups = [];
      _error = e.toString();
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  /// Fetches a count-per-group summary for stock pickings using the current
  /// [selectedGroupBy] field.
  Future<void> fetchGroupSummary() async {
    if (_selectedGroupBy == null) return;
    _generation++;
    try {
      _isLoading = true;
      _error = null;
      _safeNotify();
      final groups = await service.fetchGroupSummary(
        pickingTypeId: pickingTypeId,
        groupByField: _selectedGroupBy!,
        searchQuery: _query.isEmpty ? null : _query,
        states: _selectedStates.isEmpty ? null : _selectedStates,
        startDate: _startDate,
        endDate: _endDate,
      );
      _groups = groups;
      _loadedGroups.clear();
      _loadingGroupKeys.clear();
      _groupErrors.clear();
    } catch (e) {
      // The groups of the previous search or field are not an answer to this one.
      _groups = [];
      _error = e.toString();
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  /// Loads the individual stock pickings belonging to [groupKey], using that
  /// group's own `__domain` so a section always shows exactly what its
  /// header counted — not the current top-level state filter.
  Future<void> loadGroupTransfers(String groupKey) async {
    if (_loadingGroupKeys.contains(groupKey)) return;
    if (_loadedGroups.containsKey(groupKey) &&
        !_groupErrors.containsKey(groupKey)) {
      return;
    }

    final group = _findGroup(groupKey);
    if (group == null) return;

    _loadingGroupKeys.add(groupKey);
    _groupErrors.remove(groupKey);
    _safeNotify();

    try {
      final result = await service.fetchPickings(
        pickingTypeId: pickingTypeId,
        limit: 100,
        offset: 0,
        searchQuery: _query.isEmpty ? null : _query,
        domainOverride: group.domain,
      );
      _loadedGroups[groupKey] = result;
    } catch (e) {
      _groupErrors[groupKey] = readableOdooError(
        e,
        generic: "Couldn't load this group. Please try again.",
      );
    } finally {
      _loadingGroupKeys.remove(groupKey);
      _safeNotify();
    }
  }

  /// Loads the individual manufacturing orders belonging to [groupKey], using
  /// that group's own `__domain` — see [loadGroupTransfers].
  Future<void> loadGroupTransfersManu(String groupKey) async {
    if (_loadingGroupKeys.contains(groupKey)) return;
    if (_loadedGroups.containsKey(groupKey) &&
        !_groupErrors.containsKey(groupKey)) {
      return;
    }

    final group = _findGroup(groupKey);
    if (group == null) return;

    _loadingGroupKeys.add(groupKey);
    _groupErrors.remove(groupKey);
    _safeNotify();

    try {
      final result = await service.fetchPickingsManufact(
        pickingTypeId: pickingTypeId,
        limit: 100,
        offset: 0,
        searchQuery: _query.isEmpty ? null : _query,
        domainOverride: group.domain,
      );
      _loadedGroups[groupKey] = result;
    } catch (e) {
      _groupErrors[groupKey] = readableOdooError(
        e,
        generic: "Couldn't load this group. Please try again.",
      );
    } finally {
      _loadingGroupKeys.remove(groupKey);
      _safeNotify();
    }
  }
}
