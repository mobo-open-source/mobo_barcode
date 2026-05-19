import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../../shared/widgets/filters/filter_chip_widget.dart';
import '../../../core/const/app_colors.dart';
import '../providers/operation_pickings_provider.dart';

/// A modal bottom sheet that exposes filter and group-by options for a
/// manufacturing order list. Changes are staged locally and applied to
/// [provider] only when the user taps "Apply".
class ManufacturePickingFilterBottomSheet extends StatefulWidget {
  /// The provider whose filter state is read and written.
  final OperationPickingsProvider provider;

  /// Called when the user clears all active filters, allowing the host page to
  /// reset its search field.
  final VoidCallback? onClearSearch;

  const ManufacturePickingFilterBottomSheet({
    super.key,
    required this.provider,
    this.onClearSearch,
  });

  @override
  State<ManufacturePickingFilterBottomSheet> createState() =>
      _ManufacturePickingFilterBottomSheetState();
}

class _ManufacturePickingFilterBottomSheetState
    extends State<ManufacturePickingFilterBottomSheet>
    with SingleTickerProviderStateMixin {
  late List<String> _tempStates;
  late List<String> _tempMoState;
  late DateTime? _tempStartDate;
  late DateTime? _tempEndDate;
  late String? _tempGroupBy;
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tempStates = List.from(widget.provider.selectedManufactureState);
    _tempMoState = List.from(widget.provider.selectedMo);
    _tempStartDate = widget.provider.startDate;
    _tempEndDate = widget.provider.endDate;
    _tempGroupBy = widget.provider.selectedGroupBy;
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      height: MediaQuery.of(context).size.height * 0.6,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF232323) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Filter & Group By',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: isDark ? Colors.grey[800] : Colors.grey[100],
                borderRadius: BorderRadius.circular(12),
              ),
              child: TabBar(
                controller: _tabController,
                indicator: BoxDecoration(
                  color: theme.primaryColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                indicatorPadding: const EdgeInsets.all(4),
                indicatorSize: TabBarIndicatorSize.tab,
                dividerColor: Colors.transparent,
                labelColor: Colors.white,
                unselectedLabelColor: isDark
                    ? Colors.grey[400]
                    : Colors.grey[600],
                labelStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
                tabs: const [
                  Tab(height: 44, text: 'Filter'),
                  Tab(height: 44, text: 'Group By'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildFilterTab(isDark, theme),
                  _buildGroupByTab(isDark, theme),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: isDark ? Colors.grey[850] : Colors.white,
                border: const Border(),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        widget.onClearSearch?.call();
                        if (mounted) Navigator.pop(context);
                        Future.microtask(() async {
                          widget.provider.clearFilters();
                          await widget.provider.loadManufacturing(
                            clearExisting: true,
                            updateFilters: true,
                          );
                        });
                      },
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        side: const BorderSide(color: primaryColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        foregroundColor: isDark ? Colors.white : Colors.black87,
                      ),
                      child: const Text(
                        'Clear All',
                        style: TextStyle(color: primaryColor),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () async {
                        widget.provider.setGroupBy(_tempGroupBy);
                        await widget.provider.loadManufacturing(
                          clearExisting: true,
                          states: _tempStates,
                          MO: _tempMoState,
                          startDate: _tempStartDate,
                          endDate: _tempEndDate,
                          updateFilters: true,
                        );
                        if (_tempGroupBy != null) {
                          await widget.provider.fetchGroupSummaryManu();
                        }

                        if (mounted) {
                          Navigator.pop(context);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: theme.primaryColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Apply'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterTab(bool isDark, ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Transfer Status',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isDark ? Colors.grey[400] : Colors.grey[600],
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilterChipWidget(
                label: 'Draft',
                isSelected: _tempStates.contains('draft'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempStates.add('draft');
                    } else {
                      _tempStates.remove('draft');
                    }
                  });
                },
              ),
              FilterChipWidget(
                label: 'Progress',
                isSelected: _tempStates.contains('progress'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempStates.add('progress');
                    } else {
                      _tempStates.remove('progress');
                    }
                  });
                },
              ),
              FilterChipWidget(
                label: 'Confirmed',
                isSelected: _tempStates.contains('confirmed'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempStates.add('confirmed');
                    } else {
                      _tempStates.remove('confirmed');
                    }
                  });
                },
              ),
              FilterChipWidget(
                label: 'To close',
                isSelected: _tempStates.contains('to_close'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempStates.add('to_close');
                    } else {
                      _tempStates.remove('to_close');
                    }
                  });
                },
              ),
              FilterChipWidget(
                label: 'Done',
                isSelected: _tempStates.contains('done'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempStates.add('done');
                    } else {
                      _tempStates.remove('done');
                    }
                  });
                },
              ),
              FilterChipWidget(
                label: 'Cancelled',
                isSelected: _tempStates.contains('cancel'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempStates.add('cancel');
                    } else {
                      _tempStates.remove('cancel');
                    }
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'MO Status',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isDark ? Colors.grey[400] : Colors.grey[600],
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilterChipWidget(
                label: 'MO Pending',
                isSelected: _tempMoState.contains('waiting'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempMoState.add('waiting');
                    } else {
                      _tempMoState.remove('waiting');
                    }
                  });
                },
              ),
              FilterChipWidget(
                label: 'Ready',
                isSelected: _tempMoState.contains('assigned'),
                onSelected: (selected) {
                  setState(() {
                    if (selected) {
                      _tempMoState.add('assigned');
                    } else {
                      _tempMoState.remove('assigned');
                    }
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Date Range',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isDark ? Colors.grey[400] : Colors.grey[600],
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: _tempStartDate ?? DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      builder: (context, child) {
                        return Theme(
                          data: Theme.of(context).copyWith(
                            colorScheme: ColorScheme.light(
                              primary: primaryColor,
                              onPrimary: Colors.white,
                              surface: Colors.white,
                              onSurface: Colors.black87,
                            ),
                            datePickerTheme: DatePickerThemeData(
                              headerBackgroundColor: primaryColor,
                              headerForegroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                            ),
                          ),
                          child: child!,
                        );
                      },
                    );
                    if (date != null) {
                      setState(() => _tempStartDate = date);
                    }
                  },
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedCalendar03,
                    size: 16,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  label: Text(
                    _tempStartDate != null
                        ? '${_tempStartDate!.day}/${_tempStartDate!.month}/${_tempStartDate!.year}'
                        : 'Start Date',
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(color: Colors.grey[300]!),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    foregroundColor: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: _tempEndDate ?? DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      builder: (context, child) {
                        return Theme(
                          data: Theme.of(context).copyWith(
                            colorScheme: ColorScheme.light(
                              primary: primaryColor,
                              onPrimary: Colors.white,
                              surface: Colors.white,
                              onSurface: Colors.black87,
                            ),
                            datePickerTheme: DatePickerThemeData(
                              headerBackgroundColor: primaryColor,
                              headerForegroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                            ),
                          ),
                          child: child!,
                        );
                      },
                    );
                    if (date != null) {
                      setState(() => _tempEndDate = date);
                    }
                  },
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedCalendar03,
                    size: 16,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  label: Text(
                    _tempEndDate != null
                        ? '${_tempEndDate!.day}/${_tempEndDate!.month}/${_tempEndDate!.year}'
                        : 'End Date',
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(color: Colors.grey[300]!),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    foregroundColor: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
            ],
          ),
          if (_tempStartDate != null || _tempEndDate != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () {
                setState(() {
                  _tempStartDate = null;
                  _tempEndDate = null;
                });
              },
              icon: const Icon(Icons.clear, size: 16),
              label: const Text('Clear Dates'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGroupByTab(bool isDark, ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Group By',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Organize transfers by different attributes',
            style: theme.textTheme.bodySmall?.copyWith(
              color: isDark ? Colors.grey[400] : Colors.grey[600],
            ),
          ),
          const SizedBox(height: 16),
          _buildGroupOption(
            'None',
            'Show all transfers in a single list',
            null,
            Icons.list,
            isDark,
            theme,
          ),
          const SizedBox(height: 12),
          _buildGroupOption(
            'Status',
            'Group by transfer status',
            'state',
            Icons.flag_outlined,
            isDark,
            theme,
          ),
        ],
      ),
    );
  }

  Widget _buildGroupOption(
    String title,
    String description,
    String? value,
    dynamic icon,
    bool isDark,
    ThemeData theme,
  ) {
    final isSelected = _tempGroupBy == value;

    return InkWell(
      onTap: () => setState(() => _tempGroupBy = value),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.primaryColor.withOpacity(0.1)
              : (isDark ? Colors.grey[850] : Colors.grey[100]),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? theme.primaryColor
                : (isDark ? Colors.grey[800]! : Colors.grey[300]!),
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSelected
                    ? theme.primaryColor.withOpacity(0.2)
                    : (isDark ? Colors.grey[800] : Colors.grey[200]),
                borderRadius: BorderRadius.circular(8),
              ),
              child: icon is IconData
                  ? Icon(
                      icon,
                      color: isSelected
                          ? theme.primaryColor
                          : (isDark ? Colors.grey[400] : Colors.grey[600]),
                      size: 20,
                    )
                  : HugeIcon(
                      icon: icon,
                      color: isSelected
                          ? theme.primaryColor
                          : (isDark ? Colors.grey[400] : Colors.grey[600]),
                      size: 20,
                    ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w500,
                      color: isSelected
                          ? theme.primaryColor
                          : (isDark ? Colors.white : Colors.black87),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.grey[400] : Colors.grey[600],
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected)
              Icon(Icons.check_circle, color: theme.primaryColor, size: 24),
          ],
        ),
      ),
    );
  }
}
