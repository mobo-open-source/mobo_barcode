import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'package:provider/provider.dart';
import '../../../shared/widgets/toggles/mobo_checkbox.dart';
import '../../count/providers/count_provider.dart';
import '../../operations/providers/operations_provider.dart';
import '../providers/company_provider.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// Compact AppBar widget that shows the active company name and opens a
/// bottom-sheet or popover for switching the active and allowed companies.
class CompanySelectorWidget extends StatelessWidget {
  /// When true, the selector renders multi-select controls.
  final bool showMultiSelect;

  /// Called after the user confirms a company change.
  final VoidCallback? onCompanyChanged;

  const CompanySelectorWidget({
    super.key,
    this.showMultiSelect = false,
    this.onCompanyChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<CompanyProvider>(
      builder: (context, provider, _) {
        if (provider.isLoading && provider.companies.isEmpty) {
          return _buildLoadingState(context);
        }
        if (provider.companies.isEmpty) {
          return _buildEmptyState(context);
        }
        return _buildCompactDropdown(context, provider);
      },
    );
  }

  Widget _buildLoadingState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = context.surfaces;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: surfaces.card,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(
                surfaces.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'Loading...',
            style: TextStyle(
              fontSize: 12,
              color: surfaces.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = context.surfaces;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: surfaces.card,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.apartment_rounded,
            size: 14,
            color: surfaces.textSecondary,
          ),
          const SizedBox(width: 8),
          Text(
            'No companies',
            style: TextStyle(
              fontSize: 12,
              color: surfaces.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactDropdown(
      BuildContext context, CompanyProvider provider) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = context.surfaces;
    final textColor = surfaces.textSecondary;
    final rawName =
        provider.selectedCompany?['name']?.toString() ?? 'Select Company';
    final displayName = formatCompanyName(rawName);

    return InkWell(
      onTap: () => _showDropdownMenu(context, provider),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: surfaces.card,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.apartment_rounded, size: 16, color: textColor),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                displayName,
                style: TextStyle(
                  fontSize: 13,
                  color: textColor,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            if (provider.isLoading || provider.isSwitching) ...[
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    isDark ? Colors.white60 : Colors.black45,
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
            Icon(Icons.keyboard_arrow_down_rounded,
                color: textColor, size: 18),
          ],
        ),
      ),
    );
  }

  void _showDropdownMenu(
      BuildContext context, CompanyProvider provider) async {
    provider.initialize();
    final screenSize = MediaQuery.of(context).size;

    if (screenSize.width < 1000) {
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) {
          final surfaces = context.surfaces;
          return Container(
            decoration: BoxDecoration(
              color: surfaces.card,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(16)),
            ),
            padding: const EdgeInsets.only(top: 8, bottom: 16),
            child: _CompanyDropdownContent(
              provider: provider,
              onCompanyChanged: onCompanyChanged,
              width: screenSize.width,
            ),
          );
        },
      );
      return;
    }

    final RenderBox button = context.findRenderObject() as RenderBox;
    final RenderBox overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;

    final buttonPosition =
        button.localToGlobal(Offset.zero, ancestor: overlay);
    final buttonSize = button.size;

    final double popoverWidth = math.min(360, screenSize.width - 24);
    final double left = math.max(
      12,
      math.min(
          buttonPosition.dx, screenSize.width - popoverWidth - 12),
    );
    final double top = math.min(
      buttonPosition.dy + buttonSize.height + 4,
      screenSize.height - 16 - 300,
    );

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel:
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              child: Material(
                elevation: 10,
                borderRadius: BorderRadius.circular(12),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: popoverWidth),
                  child: _CompanyDropdownContent(
                    provider: provider,
                    onCompanyChanged: onCompanyChanged,
                    width: popoverWidth,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity:
              CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        );
      },
    );
  }

  /// Extracts a parenthesised abbreviation from [name], or returns [name]
  /// unchanged when no parentheses are found.
  String formatCompanyName(String name) {
    final match = RegExp(r'\(([^)]+)\)').firstMatch(name);
    return match != null ? match.group(1)! : name;
  }
}

/// The list of companies the selector opens.
class _CompanyDropdownContent extends StatefulWidget {
  final CompanyProvider provider;
  final VoidCallback? onCompanyChanged;
  final double? width;

  const _CompanyDropdownContent({
    required this.provider,
    this.onCompanyChanged,
    this.width,
  });

  @override
  State<_CompanyDropdownContent> createState() =>
      _CompanyDropdownContentState();
}

class _CompanyDropdownContentState extends State<_CompanyDropdownContent> {
  late int _tempSelectedCompanyId;
  late Set<int> _tempAllowedCompanyIds;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _tempSelectedCompanyId =
        widget.provider.selectedCompanyId ?? -1;
    _tempAllowedCompanyIds =
        widget.provider.selectedAllowedCompanyIds.toSet();
  }

  void _onConfirm() async {
    final noActiveChange =
        _tempSelectedCompanyId == widget.provider.selectedCompanyId;
    final noAllowedChange = _setEquals(
      _tempAllowedCompanyIds,
      widget.provider.selectedAllowedCompanyIds.toSet(),
    );
    if (noActiveChange && noAllowedChange) {
      if (mounted) Navigator.pop(context);
      return;
    }

    // Read now: the selector can be gone by the time the switch is through, and
    // the lists still have to be read again for the new company.
    final companies = context.read<CompanyProvider>();
    final operations = context.read<OperationsProvider>();
    final counts = context.read<CountProvider>();

    setState(() => _applying = true);
    bool changed = false;

    try {
      if (!noActiveChange) {
        await widget.provider.switchCompany(_tempSelectedCompanyId);
        changed = true;
      }

      if (!noAllowedChange) {
        await widget.provider
            .setAllowedCompanies(_tempAllowedCompanyIds.toList());
        changed = true;
      }

      if (changed) {
        widget.onCompanyChanged?.call();
      }
    } finally {
      await operations.loadPickingTypes(
            companyId: companies.selectedCompanyId,
            // The operator changed what is switched on; a load already running
            // was asked under the old choice.
            force: true,
          );
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await counts.fetchItems(companyId: companies.selectedCompanyId ?? 1);
      });
      if (mounted) {
        setState(() => _applying = false);
        Navigator.pop(context);
      }
    }
  }

  bool _setEquals(Set<int> a, Set<int> b) {
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = context.surfaces;
    final primaryColor = Theme.of(context).primaryColor;

    return Container(
      width: widget.width ?? 280,
      constraints: const BoxConstraints(maxHeight: 480),
      decoration: BoxDecoration(
        color: surfaces.card,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.provider.error != null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.red.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline,
                      color: Colors.red, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.provider.error!,
                      style: TextStyle(
                        fontSize: 12,
                        color: surfaces.textSecondary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          Flexible(
            child: ListView.builder(
              key: const Key('listview'),
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: widget.provider.companies.length,
              itemBuilder: (context, index) {
                final company = widget.provider.companies[index];
                final companyId = company['id'] as int;
                final companyName =
                    company['name']?.toString() ?? '-';
                final isActive =
                    companyId == _tempSelectedCompanyId;
                final isAllowed =
                    _tempAllowedCompanyIds.contains(companyId);
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Material(
                    color: isActive
                        ? primaryColor.withValues(alpha: 0.1)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _applying
                          ? null
                          : () {
                              setState(() {
                                _tempSelectedCompanyId = companyId;
                                _tempAllowedCompanyIds.add(companyId);
                              });
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                companyName,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isActive
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.black87,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 28,
                              height: 28,
                              child: MoboCheckbox(
                                value: isAllowed,
                                onChanged: _applying
                                    ? null
                                    : (companyId ==
                                            _tempSelectedCompanyId)
                                        ? null
                                        : (val) {
                                            setState(() {
                                              if (val == true) {
                                                _tempAllowedCompanyIds
                                                    .add(companyId);
                                              } else {
                                                _tempAllowedCompanyIds
                                                    .remove(companyId);
                                              }
                                            });
                                          },
                                size: 26,
                                borderWidth: 1.8,
                                disabledBorderColor: primaryColor,
                                disabledFillColor: primaryColor,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _applying
                        ? null
                        : () {
                            setState(() {
                              _tempSelectedCompanyId =
                                  widget.provider.selectedCompanyId ??
                                      -1;
                              _tempAllowedCompanyIds = widget.provider
                                  .selectedAllowedCompanyIds
                                  .toSet();
                            });
                          },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 48),
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      side: BorderSide(color: primaryColor, width: 1.5),
                    ),
                    child: Text(
                      'Reset',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: primaryColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      final noActiveChange =
                          _tempSelectedCompanyId ==
                              widget.provider.selectedCompanyId;
                      final noAllowedChange = _setEquals(
                        _tempAllowedCompanyIds,
                        widget.provider.selectedAllowedCompanyIds
                            .toSet(),
                      );
                      final disabled = _applying ||
                          widget.provider.isSwitching ||
                          (noActiveChange && noAllowedChange);
                      if (!disabled) _onConfirm();
                    },
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 48),
                      backgroundColor: primaryColor,
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: _applying
                        ? const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor:
                                      AlwaysStoppedAnimation<Color>(
                                          Colors.white),
                                ),
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Applying...',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          )
                        : const Text(
                            'Confirm',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
