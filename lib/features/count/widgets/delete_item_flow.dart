import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_surfaces.dart';
import '../../../shared/widgets/bottom_action_bar.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../company/providers/company_provider.dart';
import '../model/inventory_item_model.dart';
import '../providers/count_provider.dart';
import '../../../core/exceptions/readable_error.dart';

/// Deleting a product line: asks, deletes, and says what happened — the one way
/// every operation does it, from the card's menu and from the edit sheet's Delete.
///
/// Returns whether the line was deleted.
Future<bool> deleteItemFlow(BuildContext context, InventoryItem item) async {
  final provider = context.read<CountProvider>();
  final companyId = context.read<CompanyProvider>().selectedCompanyId ?? 1;
  final fromCount = !provider.isPickingMode;

  final confirmed = await showDeleteLineDialog(
    context,
    productName: item.name,
    fromCount: fromCount,
  );
  if (!confirmed || !context.mounted) return false;

  try {
    await provider.deleteItem(item: item, companyId: companyId);
    if (context.mounted) {
      CustomSnackbar.showSuccess(
        context,
        fromCount ? '${item.name} removed from the count' : '${item.name} deleted',
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      CustomSnackbar.showError(
        context,
        readableOdooError(
          e,
          generic: "Couldn't delete this item. Please try again.",
        ),
      );
    }
    return false;
  }
}

/// "Delete this product?" — true to delete. [fromCount] words it for an inventory
/// count, where deleting takes the line out of the count; elsewhere the line is
/// removed from the operation.
Future<bool> showDeleteLineDialog(
  BuildContext context, {
  required String productName,
  required bool fromCount,
}) async {
  final answer = await showDialog<bool>(
    context: context,
    builder: (_) => _DeleteLineDialog(productName: productName, fromCount: fromCount),
  );
  return answer ?? false;
}

/// Asks before a counted line is deleted.
class _DeleteLineDialog extends StatelessWidget {
  final String productName;
  final bool fromCount;

  const _DeleteLineDialog({required this.productName, required this.fromCount});

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return Dialog(
      backgroundColor: surfaces.dialog,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: surfaces.danger.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedDelete02,
                  size: 26,
                  color: surfaces.danger,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Delete this product?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: surfaces.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              fromCount
                  ? '"$productName" will be taken out of the count.'
                  : '"$productName" will be removed from this operation.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, height: 1.4, color: surfaces.textSecondary),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: BottomActionBar.outlined(
                    key: const Key('delete-cancel'),
                    onPressed: () => Navigator.pop(context, false),
                    icon: const SizedBox.shrink(),
                    label: 'Cancel',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: BottomActionBar.filled(
                    context,
                    key: const Key('delete-confirm'),
                    onPressed: () => Navigator.pop(context, true),
                    icon: const SizedBox.shrink(),
                    label: 'Delete',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
