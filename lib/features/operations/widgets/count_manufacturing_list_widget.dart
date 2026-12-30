import 'package:flutter/material.dart';
import '../../../shared/widgets/loaders/pending_cards.dart';
import 'package:provider/provider.dart';
import 'package:mobo_barcode/features/count/widgets/line_form/operation_line_sheet.dart';
import 'package:mobo_barcode/features/count/model/line_form_spec.dart';
import 'package:mobo_barcode/features/count/widgets/delete_item_flow.dart';
import '../../../core/theme/app_surfaces.dart';

import '../../count/model/inventory_item_model.dart';
import '../../count/providers/count_provider.dart';
import '../../count/widgets/inventory_item_widget.dart';

/// The rows of a manufacturing order: its components, then its by-products
/// under their own heading.
///
/// The Add Component and Produce buttons are not here: they are fixed to the
/// foot of the screen (`ManufacturingActionBar`), not scrolled with the list. The
/// rows of a done or cancelled order are shown without the controls to change
/// them.
class CountManufacturingListWidget extends StatefulWidget {
  /// The component rows: move lines, and the demand of moves that have none.
  final List<InventoryItem> items;

  /// The by-product rows. Kept apart from [items], as Odoo's screen keeps them
  /// on their own tab: they are produced, not consumed.
  final List<InventoryItem> byProducts;

  /// The current state of the manufacturing order (e.g. 'draft', 'done').
  final String pickingState;

  /// How many shimmering placeholder cards to show at the head of the list while
  /// a scan, an added component or a refresh is on its way.
  final int pendingCards;

  /// Called when the user edits the quantity of [item].
  final Function(InventoryItem, double) onQuantityChanged;

  const CountManufacturingListWidget({
    super.key,
    required this.items,
    this.byProducts = const [],
    required this.onQuantityChanged,
    this.pickingState = '',
    this.pendingCards = 0,
  });

  @override
  State<CountManufacturingListWidget> createState() =>
      _CountManufacturingListWidgetState();
}

class _CountManufacturingListWidgetState
    extends State<CountManufacturingListWidget> {
  Widget _sectionHeading(BuildContext context, String label) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Text(
        label,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: context.surfaces.textSecondary,
        ),
      ),
    );
  }

  Widget _row(BuildContext context, InventoryItem item) {
    // A finished or cancelled order's rows are what was consumed, and are not
    // editable from Odoo's barcode screen either.
    final closed =
        widget.pickingState == 'done' || widget.pickingState == 'cancel';
    return InventoryItemWidget(
      item: item,
      readOnly: closed,
      onEdit: () async {
        final provider = context.read<CountProvider>();
        OperationLineSheet.show(
          context,
          operation: LineOperation.manufacturing,
          editItem: item,
          documentId: provider.manufacturingId,
          excludeProductId: provider.producingProd?.productId,
        );
      },
      // Delete, where Odoo allows it: a component added by hand, not one the
      // order reserved.
      onDelete: context.read<CountProvider>().canDeleteItem(item)
          ? () => deleteItemFlow(context, item)
          : null,
      onQuantityChanged: (val) => widget.onQuantityChanged(item, val),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nothingToShow = widget.items.isEmpty && widget.byProducts.isEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        // Shimmers at the head of the list while a scan, an added component or a
        // refresh is on its way; the rows below it stay where they are.
        PendingCards(count: widget.pendingCards),
        for (final item in widget.items) _row(context, item),
        if (nothingToShow && widget.pendingCards == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Text(
              'This order has no components.',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.surfaces.textSecondary),
            ),
          ),
        if (widget.byProducts.isNotEmpty) ...[
          _sectionHeading(context, 'By-products'),
          for (final item in widget.byProducts) _row(context, item),
        ],
      ],
    );
  }
}
