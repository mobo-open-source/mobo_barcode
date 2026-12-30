import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/services/barcode_access_service.dart';
import '../../../core/theme/app_surfaces.dart';

/// Displays a blocking dialog for a server that doesn't have the module this app
/// needs: [module] — Barcode on Enterprise, Inventory on Community.
///
/// [onClose] runs after the dialog has been popped — callers reached
/// mid-flow (adding a second account) use it to pop back to where that flow
/// started, instead of leaving the user on a form for a server they can't
/// use. Matches [showAccessDeniedDialog]'s shape so both blocking dialogs in
/// the login flow behave and close the same way.
Future<void> showModuleMissingDialog(
  BuildContext context, {
  RequiredModule module = RequiredModule.inventory,
  String actionLabel = 'Back to Login',
  VoidCallback? onClose,
}) {
  final surfaces = context.surfaces;
  final primary = Theme.of(context).primaryColor;

  return showDialog(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: surfaces.dialog,
      surfaceTintColor: surfaces.dialog,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titlePadding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
      title: Row(
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedAlertCircle,
            color: primary,
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${module.label} Module Not Installed',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 20,
                color: surfaces.textPrimary,
              ),
            ),
          ),
        ],
      ),
      content: Text(
        module.message,
        style: TextStyle(
          fontSize: 15,
          height: 1.5,
          color: surfaces.textSecondary,
        ),
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.symmetric(vertical: 14),
              elevation: 0,
            ),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              onClose?.call();
            },
            child: Text(
              actionLabel,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
          ),
        ),
      ],
    ),
  );
}
