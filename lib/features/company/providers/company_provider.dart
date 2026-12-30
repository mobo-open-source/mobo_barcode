import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/odoo_session_manager.dart';
import '../../../core/exceptions/readable_error.dart';

/// Manages the list of available companies for the current user, the active
/// company selection, and the allowed-company context injected into all RPC
/// calls.
class CompanyProvider extends ChangeNotifier {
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

  List<Map<String, dynamic>> _companies = [];
  int? _selectedCompanyId;
  List<int> _selectedAllowedCompanyIds = [];
  bool _loading = false;
  bool _switching = false;
  String? _error;

  /// All companies the current user may access.
  List<Map<String, dynamic>> get companies => _companies;

  /// The ID of the currently active company.
  int? get selectedCompanyId => _selectedCompanyId;

  /// The list of company IDs injected as `allowed_company_ids` into RPC calls.
  List<int> get selectedAllowedCompanyIds => _selectedAllowedCompanyIds;

  /// True while the company list is being fetched.
  bool get isLoading => _loading;

  /// True while a company switch is in progress.
  bool get isSwitching => _switching;

  /// The last error message, if any.
  String? get error => _error;

  /// The full record map for the selected company, or null if none is selected.
  Map<String, dynamic>? get selectedCompany {
    if (_selectedCompanyId == null) return null;
    try {
      return _companies.firstWhere((c) => c['id'] == _selectedCompanyId);
    } catch (_) {
      return null;
    }
  }

  /// Updates [_selectedAllowedCompanyIds] to [allowedIds], filtered to
  /// companies the user actually has access to. The active company is always
  /// kept in the list.
  Future<void> setAllowedCompanies(List<int> allowedIds) async {
    final availableIds = _companies.map((c) => c['id'] as int).toSet();
    final filtered =
        allowedIds.where((id) => availableIds.contains(id)).toList();
    if (_selectedCompanyId != null &&
        !filtered.contains(_selectedCompanyId)) {
      filtered.add(_selectedCompanyId!);
    }
    _selectedAllowedCompanyIds = filtered;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'selected_allowed_company_ids',
      _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
    );

    if (_selectedCompanyId != null) {
      await OdooSessionManager.updateCompanySelection(
        companyId: _selectedCompanyId!,
        allowedCompanyIds: _selectedAllowedCompanyIds,
      );
    }
    _safeNotify();
  }

  /// Loads the company list from the server and restores the persisted
  /// company selection.
  Future<void> initialize() async {
    _loading = true;
    _error = null;
    _safeNotify();
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) {
        _companies = [];
        _selectedCompanyId = null;
        _loading = false;
        _safeNotify();
        return;
      }

      final userRes = await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [session.userId],
          ['company_id', 'company_ids'],
        ],
        'kwargs': {},
      });

      List<int> companyIds = [];
      int? currentCompanyId;
      if (userRes is List && userRes.isNotEmpty) {
        final row = userRes.first as Map<String, dynamic>;
        if (row['company_ids'] is List) {
          companyIds = (row['company_ids'] as List).whereType<int>().toList();
        }
        if (row['company_id'] is List &&
            (row['company_id'] as List).isNotEmpty) {
          currentCompanyId =
              (row['company_id'] as List).first as int?;
        }
      }

      if (companyIds.isEmpty) {
        _companies = [];
        _selectedCompanyId = currentCompanyId;
        _loading = false;
        _safeNotify();
        return;
      }

      final companiesRes = await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'res.company',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', companyIds],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name'],
          'order': 'name asc',
        },
      });

      final serverCompanies = (companiesRes is List)
          ? companiesRes.cast<Map<String, dynamic>>()
          : <Map<String, dynamic>>[];

      _companies = serverCompanies.isNotEmpty ? serverCompanies : [];

      final prefs = await SharedPreferences.getInstance();
      final restoredId = prefs.getInt('selected_company_id');
      var pendingId = prefs.getInt('pending_company_id');
      if (pendingId != null && !companyIds.contains(pendingId)) {
        // Left by another account, or access was taken away since.
        await prefs.remove('pending_company_id');
        pendingId = null;
      }
      final restoredAllowed = prefs
              .getStringList('selected_allowed_company_ids')
              ?.map((e) => int.tryParse(e) ?? -1)
              .where((e) => e > 0)
              .toList() ??
          [];

      final desiredId = pendingId ??
          restoredId ??
          currentCompanyId ??
          (companyIds.isNotEmpty ? companyIds.first : null);
      _selectedCompanyId = desiredId;

      final restoredValid =
          restoredAllowed.where((id) => companyIds.contains(id)).toList();
      _selectedAllowedCompanyIds =
          restoredValid.isNotEmpty ? restoredValid : companyIds;
      if (_selectedCompanyId != null &&
          !_selectedAllowedCompanyIds.contains(_selectedCompanyId)) {
        _selectedAllowedCompanyIds = [
          ..._selectedAllowedCompanyIds,
          _selectedCompanyId!
        ];
      }

      if (_selectedCompanyId == null ||
          !companyIds.contains(_selectedCompanyId)) {
        if (companyIds.isNotEmpty) _selectedCompanyId = companyIds.first;
      }

      if (_selectedCompanyId != null &&
          !_selectedAllowedCompanyIds.contains(_selectedCompanyId)) {
        _selectedAllowedCompanyIds = [
          ..._selectedAllowedCompanyIds,
          _selectedCompanyId!
        ];
      }

      final prefs2 = await SharedPreferences.getInstance();
      if (_selectedCompanyId != null) {
        await prefs2.setInt('selected_company_id', _selectedCompanyId!);
      }
      await prefs2.setStringList(
        'selected_allowed_company_ids',
        _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
      );

      if (_selectedCompanyId != null) {
        await OdooSessionManager.updateCompanySelection(
          companyId: _selectedCompanyId!,
          allowedCompanyIds: _selectedAllowedCompanyIds,
        );
      }

      if (pendingId != null && companyIds.contains(pendingId)) {
        try {
          await _applyCompanyOnServer(session.userId, pendingId);
          await OdooSessionManager.refreshSession();
          await OdooSessionManager.restoreSession(companyId: pendingId);
          await prefs.remove('pending_company_id');
        } catch (_) {
          // Offline: stays pending, and is tried again at the next load.
        }
      } else if (desiredId != null &&
          currentCompanyId != desiredId &&
          companyIds.contains(desiredId)) {
        try {
          await _applyCompanyOnServer(session.userId, desiredId);
          await OdooSessionManager.refreshSession();
          await OdooSessionManager.restoreSession(companyId: desiredId);
        } catch (_) {
          // The company the session is in stays the selected one.
        }
      }
    } catch (e) {
      try {
        if (_companies.isEmpty) {
          _error = readableOdooError(
            e,
            generic: "Couldn't load your companies. Please try again.",
          );
        }
      } catch (_) {
        _error = readableOdooError(
          e,
          generic: "Couldn't load your companies. Please try again.",
        );
      }
    } finally {
      _loading = false;
      _safeNotify();
    }
  }

  /// Refreshes the companies list from the server without altering the current
  /// selection or allowed-company list.
  Future<void> refreshCompaniesList() async {
    _loading = true;
    _safeNotify();

    try {
      final list = await OdooSessionManager.getAllowedCompaniesList();
      if (list.isNotEmpty) _companies = list;
    } catch (_) {
      // The list already shown stays.
    } finally {
      _loading = false;
      _safeNotify();
    }
  }

  /// Switches the active company to [companyId], applying the change on the
  /// server when online or queuing it as pending when offline.
  ///
  /// Returns true if the switch was applied immediately on the server.
  Future<bool> switchCompany(int companyId) async {
    if (_selectedCompanyId == companyId) return true;
    bool appliedImmediately = false;
    try {
      _switching = true;
      _error = null;
      _safeNotify();
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('selected_company_id', companyId);
        await prefs.setInt('pending_company_id', companyId);
        _selectedCompanyId = companyId;
        if (!_selectedAllowedCompanyIds.contains(companyId)) {
          _selectedAllowedCompanyIds = [
            ..._selectedAllowedCompanyIds,
            companyId
          ];
          await prefs.setStringList(
            'selected_allowed_company_ids',
            _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
          );
        }
        _safeNotify();
        return false;
      }

      try {
        await _applyCompanyOnServer(session.userId, companyId);
        await OdooSessionManager.refreshSession();
        if (!await OdooSessionManager.restoreSession(companyId: companyId)) {
          // The server has switched; the calls made from here have to follow, or
          // they keep reading and writing for the company just left.
          await OdooSessionManager.updateCompanySelection(
            companyId: companyId,
            allowedCompanyIds: {
              ..._selectedAllowedCompanyIds,
              companyId,
            }.toList(),
          );
        }
        appliedImmediately = true;
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('pending_company_id');
      } catch (_) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('pending_company_id', companyId);
        appliedImmediately = false;
        List<int> allowed = _selectedAllowedCompanyIds;
        if (!allowed.contains(companyId)) {
          allowed = [...allowed, companyId];
        }
        await OdooSessionManager.updateCompanySelection(
          companyId: companyId,
          allowedCompanyIds: allowed,
        );
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('selected_company_id', companyId);
      if (!_selectedAllowedCompanyIds.contains(companyId)) {
        _selectedAllowedCompanyIds = [
          ..._selectedAllowedCompanyIds,
          companyId
        ];
      }
      await prefs.setStringList(
        'selected_allowed_company_ids',
        _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
      );

      _selectedCompanyId = companyId;
      _safeNotify();

      await refreshCompaniesList();
      return appliedImmediately;
    } catch (e) {
      _error = readableOdooError(
        e,
        generic: "Couldn't switch company. Please try again.",
      );
      _safeNotify();
      return false;
    } finally {
      _switching = false;
      _safeNotify();
    }
  }

  Future<void> _applyCompanyOnServer(int userId, int companyId) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'res.users',
      'method': 'write',
      'args': [
        [userId],
        {'company_id': companyId},
      ],
      'kwargs': {},
    });
  }

  /// Toggles [companyId] in the allowed-company list. The active company
  /// cannot be removed.
  Future<void> toggleAllowedCompany(int companyId) async {
    if (_selectedAllowedCompanyIds.contains(companyId)) {
      if (companyId == _selectedCompanyId) return;
      _selectedAllowedCompanyIds =
          _selectedAllowedCompanyIds.where((id) => id != companyId).toList();
    } else {
      _selectedAllowedCompanyIds = [
        ..._selectedAllowedCompanyIds,
        companyId
      ];
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'selected_allowed_company_ids',
      _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
    );
    if (_selectedCompanyId != null) {
      await OdooSessionManager.updateCompanySelection(
        companyId: _selectedCompanyId!,
        allowedCompanyIds: _selectedAllowedCompanyIds,
      );
    }
    _safeNotify();
  }

  /// Adds all available companies to the allowed-company list.
  Future<void> selectAllCompanies() async {
    final allIds = _companies.map((c) => c['id'] as int).toList();
    await setAllowedCompanies(allIds);
  }

  /// Reduces the allowed-company list to only the active company.
  Future<void> deselectAllCompanies() async {
    if (_selectedCompanyId != null) {
      await setAllowedCompanies([_selectedCompanyId!]);
    }
  }

  /// Returns true if [companyId] is in the allowed-company list.
  bool isCompanyAllowed(int companyId) {
    return _selectedAllowedCompanyIds.contains(companyId);
  }
}
