import 'package:flutter/material.dart';
import '../models/picking_type_model.dart';
import '../services/operations_service.dart';

/// Manages the list of warehouse operation types ([PickingType]) loaded from
/// Odoo, providing loading state and error information to the UI.
class OperationsProvider extends ChangeNotifier {
  List<PickingType> _pickingTypes = [];
  bool _isLoading = false;
  String? _error;

  /// The currently loaded list of operation types.
  List<PickingType> get pickingTypes => _pickingTypes;

  /// Whether an operation-type fetch is in progress.
  bool get isLoading => _isLoading;

  /// The last error message from a failed fetch, or null when clean.
  String? get error => _error;

  /// Fetches all picking types from Odoo and updates the provider state.
  ///
  /// Returns immediately when a fetch is already in progress.
  Future<void> loadPickingTypes({int? companyId}) async {
    if (_isLoading) return;

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      _pickingTypes = await OperationsService().fetchPickingTypes();

      _isLoading = false;
      _error = null;
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _error = e.toString();
      notifyListeners();
    }
  }

  /// Clears and reloads the picking-type list.
  Future<void> refresh({int? companyId}) async {
    await loadPickingTypes(companyId: companyId);
  }

  /// Clears any stored error message and notifies listeners.
  void clearError() {
    _error = null;
    notifyListeners();
  }
}
