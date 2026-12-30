import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../model/inventory_item_model.dart';
import 'inventory_item_widget.dart';
import '../../../shared/widgets/loaders/pending_cards.dart';
import '../model/line_form_spec.dart';
import 'line_form/operation_line_sheet.dart';
import '../providers/count_provider.dart';
import 'delete_item_flow.dart';

/// Displays a scrollable list of [InventoryItem] records.
///
/// A transfer's Add, Validate and Put in Pack are not part of the list: Add is in
/// the app bar and the other two are fixed to the foot of the screen
/// (`CountActionBar`). The inventory count has no app bar, so its Add and Validate
/// come as the list's [footer], scrolling with the rows.
class CountInventoryListWidget extends StatelessWidget {
  final List<InventoryItem> items;
  final FutureOr<void> Function(InventoryItem, double) onQuantityChanged;

  /// How many shimmering placeholder cards to show at the head of the list while
  /// a scan, an added product or a refresh is on its way.
  final int pendingCards;

  /// Shown before the first row, scrolling with the list.
  final Widget? header;

  /// Shown after the last row, scrolling with the list.
  final Widget? footer;

  const CountInventoryListWidget({
    super.key,
    required this.items,
    required this.onQuantityChanged,
    this.pendingCards = 0,
    this.header,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      itemCount: items.length + (header == null ? 1 : 2) + (footer == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (header != null) {
          if (index == 0) return header!;
          index -= 1;
        }
        // Shimmers at the head of the list while a scan, an added product or a
        // refresh is on its way; the rows below it stay where they are.
        if (index == 0) return PendingCards(count: pendingCards);
        if (index > items.length) return footer!;

        final item = items[index - 1];
        return InventoryItemWidget(
          item: item,
          onEdit: () async {
            final provider = context.read<CountProvider>();
            OperationLineSheet.show(
              context,
              operation: provider.isPickingMode
                  ? LineOperation.picking
                  : LineOperation.count,
              editItem: item,
              documentId: provider.currentPickingId,
              isBatch: provider.isBatch,
            );
          },
          // Delete, where Odoo allows it for this line.
          onDelete: context.read<CountProvider>().canDeleteItem(item)
              ? () => deleteItemFlow(context, item)
              : null,
          onQuantityChanged: (val) =>
              onQuantityChanged(item, val),
        );
      },
    );
  }
}