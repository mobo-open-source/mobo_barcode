import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';

/// Mixin for [StatefulWidget] states that need to respond to company-selection
/// changes. Override [onCompanyChanged] to reload data when the active company
/// switches.
mixin CompanyAwareMixin<T extends StatefulWidget> on State<T> {
  int? _lastCompanyId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _checkCompanyChange();
  }

  void _checkCompanyChange() {
    try {
      final companyProvider = context.read<CompanyProvider>();
      final currentCompanyId = companyProvider.selectedCompanyId;

      if (_lastCompanyId != null && _lastCompanyId != currentCompanyId) {
        onCompanyChanged(currentCompanyId);
      }

      _lastCompanyId = currentCompanyId;
    } catch (_) {}
  }

  /// Called whenever the selected company changes. Override to trigger a data
  /// reload.
  void onCompanyChanged(int? newCompanyId) {}

  /// Returns the currently selected company ID, or null if unavailable.
  int? getCurrentCompanyId() {
    try {
      return context.read<CompanyProvider>().selectedCompanyId;
    } catch (_) {
      return null;
    }
  }

  /// Returns true if [companyId] is the currently selected company.
  bool isCompanySelected(int companyId) {
    return getCurrentCompanyId() == companyId;
  }
}
