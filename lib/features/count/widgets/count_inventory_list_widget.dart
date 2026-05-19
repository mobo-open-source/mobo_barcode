import 'package:flutter/material.dart';
import 'package:mobo_barcode/shared/helper/helper_method.dart';
import 'package:mobo_barcode/shared/widgets/snackbars/custom_snackbar.dart';
import 'package:provider/provider.dart';
import '../../../core/services/haptics_service.dart';
import '../model/inventory_item_model.dart';
import 'inventory_item_widget.dart';
import '../widgets/add_inventory_bottom_sheet.dart';
import '../providers/count_provider.dart';
import '../../company/providers/company_provider.dart';

/// Displays a scrollable list of [InventoryItem] records with an Add button at
/// the top and a Validate (and optional Put in Pack) button at the bottom.
class CountInventoryListWidget extends StatelessWidget {
  final List<InventoryItem> items;
  final Function(InventoryItem, double) onQuantityChanged;

  const CountInventoryListWidget({
    super.key,
    required this.items,
    required this.onQuantityChanged,
  });

  void _showAddProductBottomSheet(BuildContext context) {
    final isPickingMode = context.read<CountProvider>().isPickingMode;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) =>
          AddInventoryBottomSheet(isPickingMode: isPickingMode),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLoading = context.watch<CountProvider>().isLoading;
    final companyId =
        context.watch<CompanyProvider>().selectedCompanyId ?? 1;


    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: items.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                onPressed: () async {
                  await HapticsService.selection();
                  _showAddProductBottomSheet(context);
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
          );
        }


        
        if (index == items.length + 1) {
          return Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 32),
            child: Column(
              children: [
             if(context.read<CountProvider>().isPickingMode&&context.read<CountProvider>().isPackingEnabled)...[
               SizedBox(
                 width: double.infinity,
                 child: ElevatedButton.icon(
                   onPressed: ()async{

                     try {


                      final message =await context.read<CountProvider>().actionPutInPack( context.read<CountProvider>().currentPickingId!);

                      CustomSnackbar.showSuccess(context, message.toString());


                     }catch(e){

                       CustomSnackbar.showError(context, cleanedError(e.toString()));
                     }
                   },
                   label: Text("Put in Pack"),
                   style: ElevatedButton.styleFrom(
                     backgroundColor: Colors.black,
                     foregroundColor: Colors.white,
                     padding:
                     const EdgeInsets.symmetric(vertical: 16),
                     shape: RoundedRectangleBorder(
                       borderRadius: BorderRadius.circular(12),
                     ),
                     textStyle: const TextStyle(
                       fontWeight: FontWeight.bold,
                       fontSize: 16,
                     ),
                   ),),

               ),
               SizedBox(height: 15,),

             ] ,
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: (items.isEmpty || isLoading)
                        ? null
                        : () async {
                      final provider = context.read<CountProvider>();
                      final navigator = Navigator.of(context);
                      final safeContext =
                          ScaffoldMessenger.of(context).context;
                
                      try {
                        if (provider.isPickingMode &&
                            provider.currentPickingId != null) {
                          if (!provider.allItemsFulfilled) {
                            final shouldCreateBackorder =
                            await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                backgroundColor: Colors.white,
                                title: const Text('Unfulfilled Items'),
                                content: Text(
                                  'You have ${provider.unfulfilledItemsCount} unfulfilled item(s).\n\n'
                                      'Do you want to create a backorder for the remaining quantities?',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(ctx, false),
                                    child: const Text('Cancel'),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(ctx, true),
                                    child:
                                    const Text('Create Backorder'),
                                  ),
                                  ElevatedButton(
                                    onPressed: () =>
                                        Navigator.pop(ctx, null),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: theme.primaryColor,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(vertical: 10),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),

                                    child:
                                    Padding(
                                      padding: const EdgeInsets.all(8.0),
                                      child: const Text('Validate Anyway'),
                                    ),
                                  ),
                                ],
                              ),
                            );
                
                            if (shouldCreateBackorder == false) return;
                
                            await provider.validatePicking(
                              pickingId:
                              provider.currentPickingId!,
                              companyId: companyId,
                              skipBackorder:
                              shouldCreateBackorder != true,
                            );
                
                            await HapticsService.success();
                
                            CustomSnackbar.showSuccess(
                              safeContext,
                              shouldCreateBackorder == true
                                  ? 'Picking validated. Backorder created for remaining items.'
                                  : 'Picking validated successfully',
                            );
                
                            await Future.delayed(
                                const Duration(milliseconds: 300));
                
                            navigator.pop(true);
                          } else {
                
                            await provider.validatePicking(
                              pickingId:
                              provider.currentPickingId!,
                              companyId: companyId,
                            );
                
                            await HapticsService.success();
                
                            CustomSnackbar.showSuccess(
                              safeContext,
                              'Picking validated successfully',
                            );
                
                            await Future.delayed(
                                const Duration(milliseconds: 300));
                
                            navigator.pop(true);
                          }
                        } else {
                
                
                          await provider.validateAll(
                              companyId: companyId);
                
                          await HapticsService.success();
                          CustomSnackbar.showSuccess(
                            context,
                            'Inventory validated successfully',
                          );

                          if (provider.currentPickingId != null) navigator.pop(true);
                
                        }
                      } catch (e) {
                        await HapticsService.error();
                
                        CustomSnackbar.showError(
                          safeContext,
                          'Validation failed: $e',
                        );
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
                    label:
                    Text(isLoading ? 'Validating...' : 'Validate'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.primaryColor,
                      foregroundColor: Colors.white,
                      padding:
                      const EdgeInsets.symmetric(vertical: 16),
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
              ],
            ),
          );
        }

        final item = items[index - 1];
        return InventoryItemWidget(
          item: item,
          onEdit: () async {
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (ctx) => AddInventoryBottomSheet(
                editItem: item,
                isPickingMode:
                context.read<CountProvider>().isPickingMode,
              ),
            );
          },
          onQuantityChanged: (val) =>
              onQuantityChanged(item, val),
        );
      },
    );
  }
}