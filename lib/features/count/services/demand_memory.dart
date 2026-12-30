import '../model/inventory_item_model.dart';

/// What each row of a transfer was *asked for*, kept for as long as the
/// transfer stays open.
///
/// From Odoo 17 a move line has one `quantity` that is both the reservation and
/// what has been processed: scanning a product reserved for 5 writes
/// `quantity = 1` and `picked = true`. Reading the demand off the line after a
/// scan therefore gives 1 — the screen showed "1 of 1" where it had shown "0 of
/// 5", and the 5 was gone.
///
/// Odoo's own client never had that problem because it does not re-derive the
/// demand: `reserved_uom_qty` is set from `quantity` once, when the operation
/// is first opened, and kept for the lines it already knows when the lines are
/// reloaded after a save (`barcode_picking_model.js`, "First loading" /
/// "The reservation of this line is already known"). This is the same, and like
/// Odoo's it is forgotten when the operation is closed.
///
/// A second case has the same symptom. A move with demand and no line yet — a
/// draft receipt, a delivery waiting for stock — is listed as a row carrying
/// the move's demand; the first scan creates its line, the move stops being
/// line-less, and the row was replaced by a line whose demand was its own
/// quantity. The line now takes over the demand the row showed.
class DemandMemory {
  /// Reservation of each move line, as first seen.
  final Map<int, double> _byLine = {};

  /// Demand of each move that had no line when last seen.
  final Map<int, double> _byMove = {};

  /// The lines with no reservation behind them: those the operator added, which
  /// Odoo lets be deleted. A line that was reserved for the transfer is a demand,
  /// and cannot be (`lineCanBeDeleted`: `!getQtyDemand(line)`).
  final Set<int> _deletable = {};

  /// Whether the move line [id] can be deleted: nothing was reserved for it.
  bool isDeletable(int id) => _deletable.contains(id);

  /// Forgets everything. For a transfer opened afresh.
  void clear() {
    _byLine.clear();
    _byMove.clear();
    _deletable.clear();
  }

  /// The row to show for a move line just read from the server.
  ///
  /// [moveId] is the line's `stock.move`, [isOdoo16Line] whether the row came
  /// with `reserved_uom_qty` (16's server keeps the reservation itself, so
  /// nothing is kept here), and [reloading] whether this is a re-read of a
  /// transfer already on screen rather than its first opening.
  InventoryItem line(
    InventoryItem item, {
    required int? moveId,
    required bool isOdoo16Line,
    required bool reloading,
  }) {
    final id = item.moveLineId;
    if (id == null) return item;

    if (isOdoo16Line) {
      // 16 keeps the reservation on the line itself (`reserved_uom_qty`): a line
      // with none is one the operator added.
      _setDeletable(id, item.theoreticalQuantity <= 0);
      return item;
    }

    if (!reloading) {
      // First opening: what the line says is the reservation.
      _byLine[id] = item.theoreticalQuantity;
      _setDeletable(id, item.theoreticalQuantity <= 0);
      return item;
    }

    final known = _byLine[id];
    if (known != null) {
      if (item.quantity == 0) {
        // Not processed: its quantity *is* the reservation, which may have
        // changed on the server since — Odoo takes it afresh.
        _byLine[id] = item.theoreticalQuantity;
        _setDeletable(id, item.theoreticalQuantity <= 0);
        return item;
      }
      _setDeletable(id, known <= 0);
      return item.copyWith(theoreticalQuantity: known);
    }

    // A line this visit created: nothing was reserved for it, so it can be
    // deleted again. If it was made for a move that was only a demand until now,
    // it carries that demand — once, to the first line.
    _deletable.add(id);
    final demand = moveId == null ? null : _byMove.remove(moveId);
    if (demand != null) {
      _byLine[id] = demand;
      return item.copyWith(theoreticalQuantity: demand);
    }
    return item;
  }

  void _setDeletable(int id, bool deletable) {
    if (deletable) {
      _deletable.add(id);
    } else {
      _deletable.remove(id);
    }
  }

  /// Notes the demand of the moves that have no line yet, so the line the next
  /// scan creates for one of them can carry it.
  void rememberDemands(Iterable<InventoryItem> demandRows) {
    for (final row in demandRows) {
      final moveId = row.moveId;
      if (moveId != null) _byMove[moveId] = row.theoreticalQuantity;
    }
  }
}
