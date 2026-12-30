import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/services/haptics_service.dart';
import '../../../shared/widgets/bottom_action_bar.dart';
import '../../count/providers/count_provider.dart';
import '../../count/model/line_form_spec.dart';
import '../../count/widgets/line_form/operation_line_sheet.dart';

/// The fixed bar at the foot of a manufacturing order's screen: Add Component
/// and Produce, side by side — the footer of Odoo's own Manufacturing screen.
///
/// Produce is disabled while the order is a draft, as in Odoo
/// (`canBeValidate`): a draft order has nothing reserved to produce from. The
/// first thing saved to it — a scan, the "+N" on the Producing card, a
/// component added here — confirms it.
class ManufacturingActionBar extends StatelessWidget {
  /// The manufacturing order (`mrp.production`) the buttons act on.
  final int moId;

  /// The picking type the add-component sheet is scoped to.
  final int pickingTypeId;

  /// Whether Produce can be pressed; false for a draft order.
  final bool canProduce;

  /// Whether the order is being loaded or saved; both buttons wait.
  final bool isBusy;

  /// Whether Produce itself is running — the order is being checked and
  /// validated. Produce shows a spinner and "Producing...", and neither button
  /// can be pressed again until it is done.
  final bool isProducing;

  /// Runs the screen's own validation — backorder question included.
  final VoidCallback onProduce;

  const ManufacturingActionBar({
    super.key,
    required this.moId,
    required this.pickingTypeId,
    required this.canProduce,
    required this.isBusy,
    required this.onProduce,
    this.isProducing = false,
  });

  Future<void> _addComponent(BuildContext context) async {
    final provider = context.read<CountProvider>();
    await HapticsService.selection();
    if (!context.mounted) return;
    await OperationLineSheet.show(
      context,
      operation: LineOperation.manufacturing,
      documentId: moId,
      pickingTypeId: pickingTypeId,
      // An order's own product is not one of its components.
      excludeProductId: provider.producingProd?.productId,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BottomActionBar(
      children: [
        BottomActionBar.outlined(
          key: const Key('add-component'),
          onPressed: (isBusy || isProducing)
              ? null
              : () => _addComponent(context),
          icon: const Icon(Icons.add, size: 18),
          label: 'Add Component',
        ),
        BottomActionBar.filled(
          context,
          key: const Key('produce'),
          onPressed: (isBusy || isProducing || !canProduce) ? null : onProduce,
          icon: isProducing
              ? BottomActionBar.spinner(Colors.white)
              : const Icon(Icons.check, size: 18),
          label: isProducing ? 'Producing...' : 'Produce',
          working: isProducing,
        ),
      ],
    );
  }
}
