import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/services/barcode_access_service.dart';
import '../../../core/theme/app_surfaces.dart';

/// Displays a blocking "Access Denied" dialog for an account that cannot use
/// this app: a portal user, or an internal user without Inventory/Barcode
/// access.
///
/// [denial] picks the heading and the explanation, so the portal case names
/// itself rather than being reported as a generic missing right.
/// [onClose] runs after the dialog has been popped — callers reached
/// mid-flow use it to leave the screen the refused account was being entered
/// on: back to the account already signed in when adding a second one, or to
/// the configuration screen for a first sign-in (see [closeSignInScreens]).
/// [actionLabel] is "Back to Login" for the second, and "OK" where the button
/// goes somewhere other than the login.
Future<void> showAccessDeniedDialog(
  BuildContext context, {
  required AccessDenial denial,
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
              denial.title,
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
        denial.message,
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
