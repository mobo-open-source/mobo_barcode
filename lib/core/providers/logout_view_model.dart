import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/session_service.dart';
import '../../features/operations/providers/operations_provider.dart';
import '../../features/settings/providers/settings_provider.dart';
import '../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../shared/widgets/loaders/loading_widget.dart';
import '../../app/app_entry.dart';
import '../routing/page_transition.dart';
import '../theme/app_surfaces.dart';
import '../../shared/widgets/dialogs/common_dialog.dart';

/// View-model that orchestrates the logout confirmation flow and session
/// teardown.
class LogoutViewModel extends ChangeNotifier {
  /// Shows a confirmation dialog and, on acceptance, performs the full logout
  /// sequence including session cleanup and navigation reset.
  Future<void> confirmLogout(BuildContext context) async {
    final confirmed = await CommonDialog.confirm(
      context,
      title: 'Confirm Logout',
      message: 'Are you sure you want to log out? Your session will be ended.',
      confirmText: 'Log Out',
      cancelText: 'Cancel',
    );

    if (confirmed == true && context.mounted) {
      await _performLogout(context);
    }
  }

  Future<void> _performLogout(BuildContext context) async {
    final session = context.read<SessionService>();
    BuildContext? dialogContext;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogContext = ctx;
        final surfaces = context.surfaces;
        final color = surfaces.accent;
        return PopScope(
          canPop: false,
          child: Dialog(
            backgroundColor: surfaces.dialog,
            surfaceTintColor: Colors.transparent,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            elevation: 8,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(
                            alpha: Theme.of(context).brightness == Brightness.dark
                                ? 0.22
                                : 0.08,
                          ),
                      shape: BoxShape.circle,
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Builder(
                      builder: (_) {
                        final reduceMotion =
                            context.read<SettingsProvider>().reduceMotion;
                        if (reduceMotion) {
                          return Icon(Icons.hourglass_empty_rounded,
                              color: color, size: 50);
                        }
                        return LoadingWidget(
                          size: 50,
                          color: color,
                          variant: LoadingVariant.staggeredDots,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Logging out...',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: surfaces.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Please wait while we process your request.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: surfaces.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    await Future.delayed(const Duration(milliseconds: 900));

    await session.logout();
    // Nothing the signed-out account saw is the next one's to start from.
    if (context.mounted) context.read<OperationsProvider>().reset();

    if (dialogContext != null && dialogContext!.mounted) {
      Navigator.of(dialogContext!).pop();
    }

    if (context.mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        dynamicRoute(context, const AppEntry()),
        (route) => false,
      );
      CustomSnackbar.showSuccess(context, 'Logged out successfully');
    }
  }
}
