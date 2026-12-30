import 'package:flutter/material.dart';

import '../../../shared/search/mobo_search_catalog.dart';

/// Filter and group-by catalogs for the stock-transfer and manufacturing-order
/// list screens, feeding the shared [showMoboFilterSheet].
///
/// [MoboSearchFilter.leaves] is never evaluated here. Unlike the Odoo
/// search-view filters [MoboSearchFilter] was designed for, `OperationPickingsProvider`
/// already builds its OR-domain straight from a plain list of selected state
/// values (see `OperationsService.fetchPickings`), so these entries exist only
/// to drive the sheet's chips — the ticked ids are read back directly as the
/// states list rather than run through [MoboDomainBuilder].
abstract final class OperationsSearchCatalog {
  static const Map<String, String> transferStateLabels = {
    'draft': 'Draft',
    'waiting': 'Waiting Another Operation',
    'confirmed': 'Waiting',
    'assigned': 'Ready',
    'done': 'Done',
    'cancel': 'Cancelled',
  };

  /// `mrp.production.state`, worded as the field's own selection is.
  static const Map<String, String> manuStateLabels = {
    'draft': 'Draft',
    'confirmed': 'Confirmed',
    'progress': 'In Progress',
    'to_close': 'To Close',
    'done': 'Done',
    'cancel': 'Cancelled',
  };

  /// `mrp.production.reservation_state` — "MO Readiness". The same three values
  /// in 16 to 20; an order that is draft, done or cancelled has none, which is
  /// why choosing Ready (the default) leaves draft orders out of the list, as
  /// Odoo's own barcode list does.
  static const Map<String, String> moReservationStateLabels = {
    'assigned': 'Ready',
    'confirmed': 'Waiting',
    'waiting': 'Waiting Another Operation',
  };

  static List<MoboSearchFilter> _filtersFrom(
    Map<String, String> labels,
    int section,
  ) => [
    for (final entry in labels.entries)
      MoboSearchFilter(
        id: entry.key,
        label: entry.value,
        section: section,
        leaves: (_) => const [],
      ),
  ];

  /// Stock-transfer list: one section, transfer status.
  static List<MoboSearchFilter> get pickingFilters =>
      _filtersFrom(transferStateLabels, 1);

  static const Map<int, String> pickingSectionLabels = {1: 'Transfer Status'};

  static const List<MoboGroupByOption> pickingGroupBys = [
    MoboGroupByOption(
      field: 'state',
      label: 'Status',
      description: 'Group by transfer status',
      icon: Icons.flag_outlined,
    ),
    MoboGroupByOption(
      field: 'date',
      label: 'Date',
      description: 'Group by scheduled date',
      icon: Icons.calendar_today_outlined,
    ),
  ];

  /// Manufacturing-order list: two independent sections — the transfer's own
  /// status, and its reservation status.
  static List<MoboSearchFilter> get manufacturingFilters => [
    ..._filtersFrom(manuStateLabels, 1),
    ..._filtersFrom(moReservationStateLabels, 2),
  ];

  static const Map<int, String> manufacturingSectionLabels = {
    1: 'Status',
    2: 'Readiness',
  };

  /// The groupings Odoo's manufacturing-order search view offers that the app
  /// can show: status, readiness, product and scheduled date.
  static const List<MoboGroupByOption> manufacturingGroupBys = [
    MoboGroupByOption(
      field: 'state',
      label: 'Status',
      description: 'Group by order status',
      icon: Icons.flag_outlined,
    ),
    MoboGroupByOption(
      field: 'reservation_state',
      label: 'Readiness',
      description: 'Group by whether the components are available',
      icon: Icons.inventory_outlined,
    ),
    MoboGroupByOption(
      field: 'product_id',
      label: 'Product',
      description: 'Group by the product being made',
      icon: Icons.category_outlined,
    ),
    MoboGroupByOption(
      field: 'date',
      label: 'Scheduled date',
      description: 'Group by the day the order is scheduled to start',
      icon: Icons.calendar_today_outlined,
    ),
  ];
}
