import 'package:flutter/material.dart';

/// What a filter's domain is built against.
///
/// [now] is passed in rather than read inside each filter so that every leaf in
/// one build shares a single instant — "To Do Today" and "Late" straddling
/// midnight between two `DateTime.now()` calls would produce a domain that
/// matches nothing.
class MoboFilterContext {
  const MoboFilterContext({required this.uid, required this.now});

  final int uid;
  final DateTime now;

  /// Odoo stores datetimes in UTC and compares them as naive strings, so a
  /// local wall-clock boundary has to be converted before it is sent.
  String odooDateTime(DateTime value) {
    final utc = value.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
        '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}';
  }

  /// Dates — as opposed to datetimes — are stored without a timezone, so these
  /// stay on the local calendar day.
  String odooDate(DateTime value) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)}';
  }
}

/// Builds the domain conditions of a filter for the current user and Odoo
/// version.
typedef MoboFilterLeaves = List<List<dynamic>> Function(MoboFilterContext ctx);

/// One of Odoo's own search-view filters.
///
/// [section] mirrors the `<separator/>` groups in the search view, because that
/// is what decides how Odoo combines them: filters inside one section are OR-ed
/// together, and the sections are AND-ed with each other. Ticking "Pickup" and
/// "Return" widens the list; ticking "My Orders" as well narrows it.
class MoboSearchFilter {
  const MoboSearchFilter({
    required this.id,
    required this.label,
    required this.section,
    required this.leaves,
  });

  /// Odoo's own `name` for the filter, kept so the two can be compared.
  final String id;

  /// Odoo's own `string`.
  final String label;

  final int section;

  /// The filter's domain leaves, which are AND-ed with each other.
  final MoboFilterLeaves leaves;
}

/// A field the list can be grouped by, as offered by the search view's
/// "Group By" menu.
class MoboGroupByOption {
  const MoboGroupByOption({
    required this.field,
    required this.label,
    required this.description,
    required this.icon,
  });

  /// The `group_by` field name handed to `read_group`.
  final String field;
  final String label;
  final String description;
  final IconData icon;
}

/// Turns a set of ticked filters into an Odoo domain.
///
/// Shared by every list in the app so the OR/AND semantics are written once —
/// getting them wrong silently returns the wrong records rather than failing.
abstract final class MoboDomainBuilder {
  /// Sections are AND-ed and the filters inside one are OR-ed, which is what
  /// the search view means by its separators. [extra] is AND-ed on top, for
  /// conditions that are not user-ticked — a date range, or the `is_rental_order`
  /// restriction that defines the list in the first place.
  static List<dynamic> build({
    required List<MoboSearchFilter> available,
    required Iterable<String> selectedIds,
    required MoboFilterContext ctx,
    List<List<dynamic>> extra = const [],
  }) {
    final domain = <dynamic>[];
    final selected = selectedIds.toSet();

    final bySection = <int, List<MoboSearchFilter>>{};
    // Only filters this catalog actually offers can contribute, so a selection
    // left over from another server version cannot leak into the domain.
    for (final filter in available.where((f) => selected.contains(f.id))) {
      bySection.putIfAbsent(filter.section, () => []).add(filter);
    }

    final sections = bySection.keys.toList()..sort();
    for (final section in sections) {
      final chosen = bySection[section]!;
      if (chosen.length == 1) {
        // On its own a filter needs no bracketing: leaves sitting next to each
        // other are already AND-ed, which is how Odoo writes these domains.
        domain.addAll(chosen.first.leaves(ctx));
        continue;
      }
      // As one operand of an OR it does, hence the explicit '&'.
      final operands = chosen.map((f) => _and(f.leaves(ctx))).toList();
      domain.addAll(_or(operands));
    }

    domain.addAll(extra);
    return domain;
  }

  /// `[A, B]` → `['&', A, B]`, which makes a multi-leaf condition usable as a
  /// single operand.
  static List<dynamic> _and(List<List<dynamic>> leaves) {
    if (leaves.length == 1) return [leaves.first];
    return [for (var i = 0; i < leaves.length - 1; i++) '&', ...leaves];
  }

  /// `[A, B, C]` → `['|', '|', A, B, C]`. `|` is binary, so N operands need
  /// N-1 of them in front.
  static List<dynamic> _or(List<List<dynamic>> operands) {
    if (operands.isEmpty) return const [];
    if (operands.length == 1) return operands.first;
    return [
      for (var i = 0; i < operands.length - 1; i++) '|',
      ...operands.expand((operand) => operand),
    ];
  }
}
