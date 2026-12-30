import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../core/theme/app_surfaces.dart';
import '../../../../shared/widgets/bottom_action_bar.dart';

/// Odoo's "Insufficient Quantity To Scrap" question: there is less in stock than
/// is being scrapped — scrap it anyway, or leave it.
///
/// Answers true to continue and false to cancel. It cannot be dismissed without
/// answering: on every release the scrap already exists, waiting on this, and a
/// dismissal would leave it behind.
Future<bool> showScrapInsufficientDialog(
  BuildContext context, {
  String? productName,
}) async {
  final answer = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _InsufficientDialog(productName: productName),
  );
  return answer ?? false;
}

/// Asks whether to scrap more than is in stock.
class _InsufficientDialog extends StatelessWidget {
  final String? productName;

  const _InsufficientDialog({this.productName});

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return PopScope(
      canPop: false,
      child: Dialog(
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
                  color: surfaces.warning.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedAlert02,
                    size: 28,
                    color: surfaces.warning,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Insufficient Quantity',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: surfaces.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                productName == null
                    ? 'You are trying to scrap more than the quantity available. '
                          'Do you want to continue?'
                    : 'You are trying to scrap more $productName than is available. '
                          'Do you want to continue?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: surfaces.textSecondary,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: BottomActionBar.outlined(
                      key: const Key('scrap-insufficient-cancel'),
                      onPressed: () => Navigator.pop(context, false),
                      icon: const SizedBox.shrink(),
                      label: 'Cancel',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: BottomActionBar.filled(
                      context,
                      key: const Key('scrap-insufficient-continue'),
                      onPressed: () => Navigator.pop(context, true),
                      icon: const SizedBox.shrink(),
                      label: 'Continue',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
