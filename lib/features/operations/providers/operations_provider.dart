import 'package:flutter/material.dart';
import '../../../core/services/session_service.dart';
import '../models/picking_type_model.dart';
import '../services/operations_service.dart';

/// Manages the list of warehouse operation types ([PickingType]) loaded from
/// Odoo, providing loading state and error information to the UI.
class OperationsProvider extends ChangeNotifier {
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

  List<PickingType> _pickingTypes = [];
  bool _isLoading = false;
  bool _isRefreshing = false;
  bool _hasLoadedOnce = false;
  String? _error;

  /// Bumped by every load that replaces the list, so a refresh still in flight
  /// for the old one knows its answer is no longer wanted.
  int _generation = 0;

  /// The currently loaded list of operation types.
  List<PickingType> get pickingTypes => _pickingTypes;

  /// Whether an operation-type fetch is in progress — one the screen shows as a
  /// loading state, with nothing yet to show in its place.
  bool get isLoading => _isLoading;

  /// Whether the list is being brought up to date behind the rows on screen — see
  /// [refresh].
  bool get isRefreshing => _isRefreshing;

  /// Whether a first answer — the types, or the error — has come back. Until it
  /// has, the screen has nothing to say yet: it is loading, not empty.
  bool get hasLoadedOnce => _hasLoadedOnce;

  /// The last error message from a failed fetch, or null when clean.
  String? get error => _error;

  /// The company the rows on screen — or, while [_isLoading], the load under
  /// way — were asked for; null when the caller did not say.
  int? _loadedCompanyId;
  int? _loadingCompanyId;

  /// Who the same rows were asked for: the account and the companies it had
  /// switched on. The list is per account, so another one's rows must never be
  /// shown while this one's come in.
  String? _loadedScope;
  String? _loadingScope;

  /// Whether [value] names something other than [known] — an unknown one on
  /// either side is no evidence of a switch.
  static bool _differs<T>(T? value, T? known) =>
      value != null && known != null && value != known;

  /// The account and companies the session points at right now, or null when
  /// there is no session to ask.
  static String? _scopeNow() {
    final session = SessionService.instance.currentSession;
    if (session == null) return null;
    final allowed = [...session.allowedCompanyIds]..sort();
    return '${session.serverUrl}|${session.database}|${session.userId}|'
        '${session.companyId}|${allowed.join(',')}';
  }

  /// Forgets everything held, as if the app had just started: for an account
  /// switch or a sign-out, where nothing on screen is the next account's.
  void reset() {
    _generation++;
    _pickingTypes = [];
    _isLoading = false;
    _isRefreshing = false;
    _hasLoadedOnce = false;
    _error = null;
    _loadedCompanyId = null;
    _loadingCompanyId = null;
    _loadedScope = null;
    _loadingScope = null;
    _safeNotify();
  }

  /// Fetches all picking types from Odoo and updates the provider state.
  ///
  /// A load already running for the same company is not run again. One for
  /// another company is superseded: the operator switched, so its answer is
  /// dropped and the rows of the old company are cleared, never shown while the
  /// new ones come in.
  Future<void> loadPickingTypes({int? companyId, bool force = false}) async {
    final scope = _scopeNow();
    final switched =
        _differs(companyId, _loadingCompanyId) ||
        _differs(scope, _loadingScope);
    if (_isLoading && !force && !switched) return;

    if (_differs(companyId, _loadedCompanyId) ||
        _differs(scope, _loadedScope) ||
        switched ||
        force) {
      _pickingTypes = [];
    }

    final generation = ++_generation;
    _isLoading = true;
    _error = null;
    _loadingCompanyId = companyId;
    _loadingScope = scope;
    _safeNotify();

    try {
      final fresh = await OperationsService().fetchPickingTypes();
      // Another load took over while this one was in flight; it owns the state.
      if (generation != _generation) return;

      _pickingTypes = fresh;
      _loadedCompanyId = companyId ?? _loadedCompanyId;
      _loadedScope = scope ?? _loadedScope;
      _isLoading = false;
      _hasLoadedOnce = true;
      _error = null;
      _safeNotify();
    } catch (e) {
      if (generation != _generation) return;

      _isLoading = false;
      _hasLoadedOnce = true;
      _error = e.toString();
      _safeNotify();
    }
  }

  /// Brings the list up to date without clearing it.
  ///
  /// The rows stay on screen while the new ones are fetched and are swapped in
  /// when they arrive — coming back to the tab, or pulling down, never drops the
  /// list for the loading shimmer. A failure leaves what is on screen alone. With
  /// nothing on screen to keep — not loaded yet, or the last load failed — this is
  /// a normal load.
  ///
  /// Answers whether the list is up to date: false only when the fetch failed.
  Future<bool> refresh({int? companyId}) async {
    // Rows of another company or account are not "on screen to keep": the switch is a load.
    if (!_hasLoadedOnce ||
        (_error != null && _pickingTypes.isEmpty) ||
        _differs(companyId, _loadedCompanyId) ||
        _differs(_scopeNow(), _loadedScope)) {
      await loadPickingTypes(companyId: companyId);
      return _error == null;
    }
    if (_isLoading || _isRefreshing) return true;

    _isRefreshing = true;
    final generation = _generation;
    final scope = _scopeNow();
    var upToDate = true;
    try {
      final fresh = await OperationsService().fetchPickingTypes();
      if (generation != _generation) return true;
      _pickingTypes = fresh;
      _loadedCompanyId = companyId ?? _loadedCompanyId;
      _loadedScope = scope ?? _loadedScope;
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

  /// Clears any stored error message and notifies listeners.
  void clearError() {
    _error = null;
    _safeNotify();
  }
}
