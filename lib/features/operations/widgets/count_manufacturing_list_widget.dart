import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/operations/services/operations_service.dart';
import 'package:mobo_barcode/shared/helper/helper_method.dart';
import 'package:mobo_barcode/shared/widgets/snackbars/custom_snackbar.dart';
import 'package:provider/provider.dart';
import '../../../core/services/haptics_service.dart';

import '../../count/model/inventory_item_model.dart';
import '../../count/providers/count_provider.dart';
import '../../count/widgets/add_inventory_bottom_sheet.dart';
import '../../count/widgets/inventory_item_widget.dart';
import 'manufacture_bottom_sheet.dart';

/// A scrollable list of [InventoryItem] move-line components for a manufacturing
/// order, with an "Add Components" button and a "Produce" action button appended
/// below the list. The action buttons are hidden when the order is done or draft.
class CountManufacturingListWidget extends StatefulWidget {
  /// The component move lines to display.
  final List<InventoryItem> items;

  /// The ID of the manufacturing order (mrp.production) these lines belong to.
  final int moid;

  /// The picking-type ID used to scope the add-product bottom sheet.
  final int pickingTypeId;

  /// The current state of the manufacturing order (e.g. 'draft', 'done').
  final String pickingState;

  /// Called when the user edits the quantity of [item].
  final Function(InventoryItem, double) onQuantityChanged;

  const CountManufacturingListWidget({
    super.key,
    required this.items,
    required this.moid,
    required this.pickingTypeId,
    required this.onQuantityChanged,
    this.pickingState = '',
  });

  @override
  State<CountManufacturingListWidget> createState() =>
      _CountManufacturingListWidgetState();
}

class _CountManufacturingListWidgetState
    extends State<CountManufacturingListWidget> {
  void _showAddProductBottomSheet(BuildContext context) {
    final provider = context.read<CountProvider>();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ManufactureBottomSheet(
        isPickingMode: provider.producingProd != null,
        pickingId: widget.moid,
        pickingTypeid: widget.pickingTypeId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLoading = context.watch<CountProvider>().isLoading;

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: widget.items.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return const SizedBox.shrink();
        }

        if (index == widget.items.length + 1) {
          return widget.pickingState == 'done' || widget.pickingState == 'draft'
              ? const SizedBox.shrink()
              : Column(
                  children: [
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 60,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            await HapticsService.selection();
                            _showAddProductBottomSheet(context);
                          },
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Components'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.black,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.all(10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: isLoading
                            ? null
                            : () async {
                                try {
                                  final result = await OperationsService()
                                      .produceAction(widget.moid);
                                  if (result) {
                                    CustomSnackbar.showSuccess(
                                        context, 'Successfully validated');
                                    Navigator.pop(context);
                                  }
                                } catch (e) {
                                  CustomSnackbar.showError(
                                      context, cleanedError(e.toString()));
                                }
                              },
                        icon: isLoading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor:
                                      AlwaysStoppedAnimation(Colors.white),
                                ),
                              )
                            : const Icon(Icons.check, color: Colors.white),
                        label: Text(isLoading ? 'Producing...' : 'Produce'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: theme.primaryColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 40),
                  ],
                );
        }

        final item = widget.items[index - 1];
        return InventoryItemWidget(
          item: item,
          onEdit: () async {
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (ctx) => AddInventoryBottomSheet(
                editItem: item,
                isPickingMode: context.read<CountProvider>().isPickingMode,
              ),
            );
          },
          onQuantityChanged: (val) => widget.onQuantityChanged(item, val),
        );
      },
    );
  }
}
